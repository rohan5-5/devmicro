#!/bin/bash

# Deployment Script for Microservices Platform
# Usage: ./deploy-infrastructure.sh <environment>
# Example: ./deploy-infrastructure.sh dev

set -e

ENVIRONMENT=$1
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Functions
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_prerequisites() {
    log_info "Checking prerequisites..."
    
    # Check if required tools are installed
    command -v aws >/dev/null 2>&1 || { log_error "AWS CLI is required but not installed. Aborting."; exit 1; }
    command -v terraform >/dev/null 2>&1 || { log_error "Terraform is required but not installed. Aborting."; exit 1; }
    command -v kubectl >/dev/null 2>&1 || { log_error "kubectl is required but not installed. Aborting."; exit 1; }
    command -v helm >/dev/null 2>&1 || { log_error "Helm is required but not installed. Aborting."; exit 1; }
    
    # Check AWS credentials
    aws sts get-caller-identity >/dev/null 2>&1 || { log_error "AWS credentials not configured. Run 'aws configure'. Aborting."; exit 1; }
    
    log_info "All prerequisites met!"
}

validate_environment() {
    if [[ ! "$ENVIRONMENT" =~ ^(dev|staging|prod)$ ]]; then
        log_error "Invalid environment. Must be one of: dev, staging, prod"
        exit 1
    fi
    log_info "Deploying to environment: $ENVIRONMENT"
}

setup_terraform_backend() {
    log_info "Setting up Terraform backend..."
    
    ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
    BUCKET_NAME="microservices-terraform-state-${ACCOUNT_ID}"
    TABLE_NAME="terraform-state-lock"
    
    # Create S3 bucket if it doesn't exist
    if ! aws s3 ls "s3://${BUCKET_NAME}" 2>&1 | grep -q 'NoSuchBucket'; then
        log_info "S3 bucket ${BUCKET_NAME} already exists"
    else
        log_info "Creating S3 bucket ${BUCKET_NAME}..."
        aws s3 mb "s3://${BUCKET_NAME}" --region us-east-1
        aws s3api put-bucket-versioning --bucket "${BUCKET_NAME}" --versioning-configuration Status=Enabled
        aws s3api put-bucket-encryption --bucket "${BUCKET_NAME}" --server-side-encryption-configuration '{
            "Rules": [{
                "ApplyServerSideEncryptionByDefault": {
                    "SSEAlgorithm": "AES256"
                }
            }]
        }'
    fi
    
    # Create DynamoDB table if it doesn't exist
    if aws dynamodb describe-table --table-name "${TABLE_NAME}" --region us-east-1 >/dev/null 2>&1; then
        log_info "DynamoDB table ${TABLE_NAME} already exists"
    else
        log_info "Creating DynamoDB table ${TABLE_NAME}..."
        aws dynamodb create-table \
            --table-name "${TABLE_NAME}" \
            --attribute-definitions AttributeName=LockID,AttributeType=S \
            --key-schema AttributeName=LockID,KeyType=HASH \
            --provisioned-throughput ReadCapacityUnits=5,WriteCapacityUnits=5 \
            --region us-east-1
        
        # Wait for table to be active
        aws dynamodb wait table-exists --table-name "${TABLE_NAME}" --region us-east-1
    fi
    
    log_info "Terraform backend setup complete!"
}

deploy_terraform() {
    log_info "Deploying infrastructure with Terraform..."
    
    TERRAFORM_DIR="${PROJECT_ROOT}/terraform/environments/${ENVIRONMENT}"
    
    cd "$TERRAFORM_DIR"
    
    # Initialize Terraform
    log_info "Initializing Terraform..."
    terraform init
    
    # Plan
    log_info "Running Terraform plan..."
    terraform plan -out=tfplan
    
    # Ask for confirmation
    read -p "Do you want to apply this plan? (yes/no): " confirm
    if [[ "$confirm" != "yes" ]]; then
        log_warn "Deployment cancelled by user"
        exit 0
    fi
    
    # Apply
    log_info "Applying Terraform changes..."
    terraform apply tfplan
    
    # Save outputs
    log_info "Saving Terraform outputs..."
    terraform output -json > "${PROJECT_ROOT}/terraform-outputs-${ENVIRONMENT}.json"
    
    log_info "Infrastructure deployment complete!"
}

configure_kubectl() {
    log_info "Configuring kubectl..."
    
    CLUSTER_NAME="microservices-platform-${ENVIRONMENT}"
    aws eks update-kubeconfig --name "${CLUSTER_NAME}" --region us-east-1
    
    # Verify connection
    kubectl cluster-info
    kubectl get nodes
    
    log_info "kubectl configured successfully!"
}

install_cluster_components() {
    log_info "Installing cluster components..."
    
    # Install metrics-server
    log_info "Installing metrics-server..."
    kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
    
    # Install Cluster Autoscaler
    log_info "Installing Cluster Autoscaler..."
    helm repo add autoscaler https://kubernetes.github.io/autoscaler
    helm repo update
    
    helm upgrade --install cluster-autoscaler autoscaler/cluster-autoscaler \
        --namespace kube-system \
        --set autoDiscovery.clusterName="microservices-platform-${ENVIRONMENT}" \
        --set awsRegion=us-east-1 \
        --set rbac.serviceAccount.annotations."eks\.amazonaws\.com/role-arn"="$(terraform output -raw cluster_autoscaler_role_arn)"
    
    # Install AWS Load Balancer Controller
    log_info "Installing AWS Load Balancer Controller..."
    helm repo add eks https://aws.github.io/eks-charts
    helm repo update
    
    kubectl apply -k "github.com/aws/eks-charts/stable/aws-load-balancer-controller//crds?ref=master"
    
    helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
        --namespace kube-system \
        --set clusterName="microservices-platform-${ENVIRONMENT}" \
        --set serviceAccount.create=true \
        --set serviceAccount.name=aws-load-balancer-controller
    
    log_info "Cluster components installed!"
}

deploy_monitoring() {
    log_info "Deploying monitoring stack..."
    
    # Create monitoring namespace
    kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
    
    # Install Prometheus
    log_info "Installing Prometheus..."
    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
    helm repo update
    
    helm upgrade --install prometheus prometheus-community/kube-prometheus-stack \
        --namespace monitoring \
        --set prometheus.prometheusSpec.retention=7d \
        --set prometheus.prometheusSpec.storageSpec.volumeClaimTemplate.spec.resources.requests.storage=50Gi \
        --set grafana.adminPassword=admin
    
    log_info "Monitoring stack deployed!"
}

create_secrets() {
    log_info "Creating Kubernetes secrets..."
    
    # Read Terraform outputs
    OUTPUTS_FILE="${PROJECT_ROOT}/terraform-outputs-${ENVIRONMENT}.json"
    
    if [ ! -f "$OUTPUTS_FILE" ]; then
        log_error "Terraform outputs file not found. Run terraform apply first."
        exit 1
    fi
    
    # Create namespace
    kubectl create namespace microservices --dry-run=client -o yaml | kubectl apply -f -
    
    # Database credentials for user service
    DB_SECRET=$(aws secretsmanager get-secret-value --secret-id "microservices-platform-${ENVIRONMENT}-usersdb-credentials" --query SecretString --output text)
    
    kubectl create secret generic user-service-db-credentials \
        --from-literal=connection_string="$(echo $DB_SECRET | jq -r '.username + ":" + .password + "@" + .host + ":" + (.port|tostring) + "/" + .dbname')" \
        --namespace microservices \
        --dry-run=client -o yaml | kubectl apply -f -
    
    # Redis credentials
    REDIS_SECRET=$(aws secretsmanager get-secret-value --secret-id "microservices-platform-${ENVIRONMENT}-redis-credentials" --query SecretString --output text)
    
    kubectl create secret generic redis-credentials \
        --from-literal=endpoint="$(echo $REDIS_SECRET | jq -r '.endpoint')" \
        --from-literal=port="$(echo $REDIS_SECRET | jq -r '.port')" \
        --from-literal=auth_token="$(echo $REDIS_SECRET | jq -r '.auth_token')" \
        --namespace microservices \
        --dry-run=client -o yaml | kubectl apply -f -
    
    log_info "Secrets created successfully!"
}

print_summary() {
    log_info "═══════════════════════════════════════════════════════════"
    log_info "Deployment Summary for ${ENVIRONMENT}"
    log_info "═══════════════════════════════════════════════════════════"
    
    echo ""
    log_info "EKS Cluster: microservices-platform-${ENVIRONMENT}"
    log_info "Region: us-east-1"
    echo ""
    log_info "Next steps:"
    echo "  1. Deploy applications: ./deploy-applications.sh ${ENVIRONMENT}"
    echo "  2. Access Grafana: kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80"
    echo "  3. Access Prometheus: kubectl port-forward -n monitoring svc/prometheus-kube-prometheus-prometheus 9090:9090"
    echo ""
    log_info "Useful commands:"
    echo "  - View pods: kubectl get pods -n microservices"
    echo "  - View services: kubectl get svc -n microservices"
    echo "  - View logs: kubectl logs -f <pod-name> -n microservices"
    echo ""
    log_info "═══════════════════════════════════════════════════════════"
}

# Main execution
main() {
    log_info "Starting deployment for environment: ${ENVIRONMENT}"
    echo ""
    
    validate_environment
    check_prerequisites
    setup_terraform_backend
    deploy_terraform
    configure_kubectl
    install_cluster_components
    deploy_monitoring
    create_secrets
    
    echo ""
    print_summary
    
    log_info "Deployment completed successfully! 🎉"
}

# Run main function
main
