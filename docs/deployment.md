# Deployment Guide

This guide provides step-by-step instructions for deploying the Microservices Platform to AWS.

## Table of Contents

1. [Prerequisites](#prerequisites)
2. [Initial Setup](#initial-setup)
3. [Infrastructure Deployment](#infrastructure-deployment)
4. [Application Deployment](#application-deployment)
5. [Monitoring Setup](#monitoring-setup)
6. [Verification](#verification)
7. [Troubleshooting](#troubleshooting)

## Prerequisites

### Required Tools

Install the following tools on your local machine:

```bash
# AWS CLI
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip awscliv2.zip
sudo ./aws/install

# Terraform
wget https://releases.hashicorp.com/terraform/1.6.4/terraform_1.6.4_linux_amd64.zip
unzip terraform_1.6.4_linux_amd64.zip
sudo mv terraform /usr/local/bin/

# kubectl
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl

# Helm
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# jq (for JSON processing)
sudo apt-get install jq -y
```

### AWS Account Setup

1. **Create AWS Account** (if you don't have one)
   - Go to https://aws.amazon.com/
   - Click "Create an AWS Account"
   - Follow the registration process

2. **Create IAM User for Deployment**

```bash
# Create IAM user with required permissions
aws iam create-user --user-name terraform-deploy

# Attach policies
aws iam attach-user-policy --user-name terraform-deploy --policy-arn arn:aws:iam::aws:policy/AdministratorAccess

# Create access keys
aws iam create-access-key --user-name terraform-deploy
```

3. **Configure AWS CLI**

```bash
aws configure
# AWS Access Key ID: <your-access-key>
# AWS Secret Access Key: <your-secret-key>
# Default region name: us-east-1
# Default output format: json
```

### Verify Installation

```bash
# Verify all tools are installed
terraform version
aws --version
kubectl version --client
helm version
```

## Initial Setup

### 1. Clone Repository

```bash
git clone <your-repo-url>
cd devops-microservices-platform
```

### 2. Set Environment Variables

Create a `.env` file in the project root:

```bash
export AWS_REGION=us-east-1
export ENVIRONMENT=dev
export PROJECT_NAME=microservices-platform
export AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
```

Load environment variables:

```bash
source .env
```

### 3. Configure Backend

Update the S3 bucket name in `terraform/backend.tf`:

```hcl
backend "s3" {
  bucket         = "microservices-terraform-state-${AWS_ACCOUNT_ID}"
  key            = "terraform.tfstate"
  region         = "us-east-1"
  encrypt        = true
  dynamodb_table = "terraform-state-lock"
}
```

## Infrastructure Deployment

### Option 1: Automated Deployment (Recommended)

Use the provided deployment script:

```bash
cd scripts
./deploy-infrastructure.sh dev
```

This script will:
1. Check prerequisites
2. Set up Terraform backend (S3 + DynamoDB)
3. Deploy all infrastructure with Terraform
4. Configure kubectl
5. Install cluster components (metrics-server, cluster-autoscaler, etc.)
6. Deploy monitoring stack
7. Create necessary Kubernetes secrets

### Option 2: Manual Deployment

#### Step 1: Create Terraform Backend

```bash
# Create S3 bucket
aws s3 mb s3://microservices-terraform-state-${AWS_ACCOUNT_ID} --region us-east-1

# Enable versioning
aws s3api put-bucket-versioning \
  --bucket microservices-terraform-state-${AWS_ACCOUNT_ID} \
  --versioning-configuration Status=Enabled

# Enable encryption
aws s3api put-bucket-encryption \
  --bucket microservices-terraform-state-${AWS_ACCOUNT_ID} \
  --server-side-encryption-configuration '{
    "Rules": [{
      "ApplyServerSideEncryptionByDefault": {
        "SSEAlgorithm": "AES256"
      }
    }]
  }'

# Create DynamoDB table for state locking
aws dynamodb create-table \
  --table-name terraform-state-lock \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --provisioned-throughput ReadCapacityUnits=5,WriteCapacityUnits=5 \
  --region us-east-1
```

#### Step 2: Deploy Infrastructure

```bash
cd terraform/environments/dev

# Initialize Terraform
terraform init

# Review the plan
terraform plan

# Apply changes
terraform apply -auto-approve

# Save outputs
terraform output -json > ../../../terraform-outputs-dev.json
```

**Expected Resources Created:**
- VPC with 3 public, 3 private, and 3 database subnets
- EKS Cluster with managed node group
- 2 RDS PostgreSQL instances (users and products)
- ElastiCache Redis cluster
- S3 bucket for assets
- 4 ECR repositories
- IAM roles and security groups
- CloudWatch log groups

**Deployment Time:** ~20-25 minutes

#### Step 3: Configure kubectl

```bash
aws eks update-kubeconfig --name microservices-platform-dev --region us-east-1

# Verify connection
kubectl get nodes
kubectl cluster-info
```

#### Step 4: Install Cluster Components

**Metrics Server:**
```bash
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
```

**Cluster Autoscaler:**
```bash
helm repo add autoscaler https://kubernetes.github.io/autoscaler
helm repo update

# Get the role ARN from Terraform outputs
AUTOSCALER_ROLE=$(cat ../../../terraform-outputs-dev.json | jq -r '.cluster_autoscaler_role_arn.value')

helm install cluster-autoscaler autoscaler/cluster-autoscaler \
  --namespace kube-system \
  --set autoDiscovery.clusterName=microservices-platform-dev \
  --set awsRegion=us-east-1 \
  --set rbac.serviceAccount.annotations."eks\.amazonaws\.com/role-arn"=$AUTOSCALER_ROLE
```

**AWS Load Balancer Controller:**
```bash
helm repo add eks https://aws.github.io/eks-charts
helm repo update

kubectl apply -k "github.com/aws/eks-charts/stable/aws-load-balancer-controller//crds?ref=master"

helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --set clusterName=microservices-platform-dev \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller
```

## Application Deployment

### 1. Create Kubernetes Secrets

```bash
# Create namespace
kubectl create namespace microservices

# Get database credentials from AWS Secrets Manager
DB_SECRET=$(aws secretsmanager get-secret-value \
  --secret-id microservices-platform-dev-usersdb-credentials \
  --query SecretString --output text)

# Extract values
DB_USER=$(echo $DB_SECRET | jq -r '.username')
DB_PASS=$(echo $DB_SECRET | jq -r '.password')
DB_HOST=$(echo $DB_SECRET | jq -r '.host')
DB_PORT=$(echo $DB_SECRET | jq -r '.port')
DB_NAME=$(echo $DB_SECRET | jq -r '.dbname')

# Create Kubernetes secret
kubectl create secret generic user-service-db-credentials \
  --from-literal=connection_string="postgresql://$DB_USER:$DB_PASS@$DB_HOST:$DB_PORT/$DB_NAME" \
  --namespace microservices

# Get Redis credentials
REDIS_SECRET=$(aws secretsmanager get-secret-value \
  --secret-id microservices-platform-dev-redis-credentials \
  --query SecretString --output text)

kubectl create secret generic redis-credentials \
  --from-literal=endpoint="$(echo $REDIS_SECRET | jq -r '.endpoint')" \
  --from-literal=port="$(echo $REDIS_SECRET | jq -r '.port')" \
  --from-literal=auth_token="$(echo $REDIS_SECRET | jq -r '.auth_token')" \
  --namespace microservices
```

### 2. Build and Push Docker Images

```bash
# Login to ECR
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin ${AWS_ACCOUNT_ID}.dkr.ecr.us-east-1.amazonaws.com

# Build and push user-service
cd microservices/user-service
docker build -t microservices-platform/user-service:latest .
docker tag microservices-platform/user-service:latest ${AWS_ACCOUNT_ID}.dkr.ecr.us-east-1.amazonaws.com/microservices-platform/user-service:latest
docker push ${AWS_ACCOUNT_ID}.dkr.ecr.us-east-1.amazonaws.com/microservices-platform/user-service:latest
```

### 3. Deploy to Kubernetes

```bash
# Update image in deployment manifest
cd ../../kubernetes/base
sed -i "s/ACCOUNT_ID/${AWS_ACCOUNT_ID}/g" user-service-deployment.yaml

# Deploy
kubectl apply -f user-service-deployment.yaml

# Check deployment status
kubectl get deployments -n microservices
kubectl get pods -n microservices
kubectl get svc -n microservices
```

### 4. Verify Application

```bash
# Port forward to test locally
kubectl port-forward -n microservices svc/user-service 8000:80

# Test health endpoint
curl http://localhost:8000/health

# Test API
curl -X POST http://localhost:8000/users \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","name":"Test User"}'
```

## Monitoring Setup

### Deploy Prometheus and Grafana

```bash
# Create monitoring namespace
kubectl create namespace monitoring

# Add Helm repos
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

# Install Prometheus stack
helm install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --set prometheus.prometheusSpec.retention=7d \
  --set prometheus.prometheusSpec.storageSpec.volumeClaimTemplate.spec.resources.requests.storage=50Gi \
  --set grafana.adminPassword=admin123 \
  --set grafana.persistence.enabled=true \
  --set grafana.persistence.size=10Gi
```

### Access Monitoring Tools

**Grafana:**
```bash
kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80

# Access at: http://localhost:3000
# Username: admin
# Password: admin123
```

**Prometheus:**
```bash
kubectl port-forward -n monitoring svc/prometheus-kube-prometheus-prometheus 9090:9090

# Access at: http://localhost:9090
```

### Import Dashboards

1. Log into Grafana
2. Go to Dashboards → Import
3. Import these dashboard IDs:
   - 315 (Kubernetes cluster monitoring)
   - 3119 (Kubernetes pod monitoring)
   - 1860 (Node Exporter Full)
   - 6417 (Kubernetes Deployment)

## Verification

### Check Infrastructure

```bash
# Verify VPC
aws ec2 describe-vpcs --filters "Name=tag:Name,Values=microservices-platform-dev-vpc"

# Verify EKS cluster
aws eks describe-cluster --name microservices-platform-dev

# Verify RDS instances
aws rds describe-db-instances --query 'DBInstances[?contains(DBInstanceIdentifier, `microservices`)].DBInstanceIdentifier'

# Verify ElastiCache
aws elasticache describe-replication-groups --query 'ReplicationGroups[?contains(ReplicationGroupId, `microservices`)].ReplicationGroupId'
```

### Check Kubernetes Resources

```bash
# Check nodes
kubectl get nodes

# Check all resources in microservices namespace
kubectl get all -n microservices

# Check monitoring namespace
kubectl get all -n monitoring

# Check pod logs
kubectl logs -f <pod-name> -n microservices
```

### Run Smoke Tests

```bash
# Test user service health
kubectl run curl-test --image=curlimages/curl:latest --rm -it --restart=Never -- \
  curl http://user-service.microservices.svc.cluster.local/health

# Create a test user
kubectl run curl-test --image=curlimages/curl:latest --rm -it --restart=Never -- \
  curl -X POST http://user-service.microservices.svc.cluster.local/users \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","name":"Test User"}'
```

## Troubleshooting

### Common Issues

**1. Terraform State Lock**
```bash
# If deployment fails due to state lock
aws dynamodb delete-item \
  --table-name terraform-state-lock \
  --key '{"LockID":{"S":"microservices-terraform-state/<environment>/terraform.tfstate"}}'
```

**2. Pod Not Starting**
```bash
# Check pod events
kubectl describe pod <pod-name> -n microservices

# Check logs
kubectl logs <pod-name> -n microservices

# Check previous logs if pod is crash looping
kubectl logs <pod-name> -n microservices --previous
```

**3. Database Connection Issues**
```bash
# Verify secret exists
kubectl get secret user-service-db-credentials -n microservices -o yaml

# Test database connectivity from a pod
kubectl run psql-test --image=postgres:15 --rm -it --restart=Never -- \
  psql -h <rds-endpoint> -U dbadmin -d usersdb
```

**4. Image Pull Errors**
```bash
# Verify ECR repository
aws ecr describe-repositories --repository-names microservices-platform/user-service

# Check if image exists
aws ecr list-images --repository-name microservices-platform/user-service

# Recreate ECR login token
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin ${AWS_ACCOUNT_ID}.dkr.ecr.us-east-1.amazonaws.com
```

**5. Node Scaling Issues**
```bash
# Check cluster autoscaler logs
kubectl logs -f -n kube-system -l app.kubernetes.io/name=aws-cluster-autoscaler

# Check node status
kubectl describe nodes
```

### Debug Commands

```bash
# Get all resources
kubectl get all --all-namespaces

# Describe resource
kubectl describe <resource-type> <resource-name> -n <namespace>

# Get events
kubectl get events -n <namespace> --sort-by='.lastTimestamp'

# Execute commands in pod
kubectl exec -it <pod-name> -n <namespace> -- /bin/sh

# Port forward for debugging
kubectl port-forward <pod-name> <local-port>:<pod-port> -n <namespace>

# View resource YAML
kubectl get <resource-type> <resource-name> -n <namespace> -o yaml
```

## Cost Optimization

### Development Environment

For cost savings in dev:
1. Use smaller instance types (t3.micro for RDS, cache.t3.micro for Redis)
2. Single AZ deployments
3. Shorter backup retention (7 days)
4. Stop EKS cluster overnight if not needed

### Production Environment

For prod deployments:
1. Use reserved instances for steady-state workload
2. Multi-AZ for high availability
3. Longer backup retention (30 days)
4. Enable deletion protection
5. Use AWS Cost Explorer and set up budgets

## Next Steps

After successful deployment:

1. **Set up CI/CD**: Configure GitHub Actions for automated deployments
2. **Configure AlertManager**: Set up Slack/PagerDuty integrations
3. **Implement SSL/TLS**: Add certificates and configure HTTPS
4. **Set up backup automation**: Configure automated RDS and data backups
5. **Add more microservices**: Deploy product-service, payment-service, api-gateway
6. **Implement service mesh**: Consider Istio for advanced traffic management
7. **Set up centralized logging**: Deploy ELK stack or use CloudWatch Logs Insights

## Support

For issues:
1. Check logs: `kubectl logs`
2. Check events: `kubectl get events`
3. Review CloudWatch logs
4. Check Terraform state: `terraform show`
5. Consult AWS documentation

## Cleanup

To destroy all resources:

```bash
# Destroy Kubernetes resources first
kubectl delete namespace microservices
kubectl delete namespace monitoring

# Destroy Terraform infrastructure
cd terraform/environments/dev
terraform destroy -auto-approve

# Delete S3 bucket (must be empty)
aws s3 rb s3://microservices-terraform-state-${AWS_ACCOUNT_ID} --force

# Delete DynamoDB table
aws dynamodb delete-table --table-name terraform-state-lock
```

**Warning**: This will permanently delete all data. Make sure you have backups if needed!
