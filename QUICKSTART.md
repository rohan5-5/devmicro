# Quick Start Guide

Get your microservices platform up and running in under 30 minutes!

## Prerequisites Checklist

- [ ] AWS Account with admin access
- [ ] AWS CLI installed and configured
- [ ] Terraform >= 1.5.0 installed
- [ ] kubectl >= 1.27.0 installed
- [ ] Docker installed
- [ ] Helm >= 3.12.0 installed
- [ ] Git installed

## 5-Minute Setup

### 1. Clone and Configure (2 minutes)

```bash
# Clone repository
git clone <your-repo-url>
cd devops-microservices-platform

# Configure AWS CLI
aws configure
# Enter your AWS credentials

# Set environment variables
export AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
export AWS_REGION=us-east-1
```

### 2. Deploy Infrastructure (20 minutes)

```bash
# Run automated deployment
chmod +x scripts/deploy-infrastructure.sh
./scripts/deploy-infrastructure.sh dev
```

This script will automatically:
- ✅ Create S3 bucket for Terraform state
- ✅ Create DynamoDB table for state locking
- ✅ Deploy VPC with subnets across 3 AZs
- ✅ Create EKS cluster with worker nodes
- ✅ Deploy RDS PostgreSQL databases
- ✅ Deploy ElastiCache Redis cluster
- ✅ Set up monitoring (Prometheus + Grafana)
- ✅ Configure kubectl
- ✅ Create Kubernetes secrets

**☕ Grab a coffee! This takes ~20-25 minutes.**

### 3. Deploy Your First Application (5 minutes)

```bash
# Build and push user-service
cd microservices/user-service

# Login to ECR
aws ecr get-login-password --region $AWS_REGION | \
  docker login --username AWS --password-stdin \
  ${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com

# Build image
docker build -t ${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/microservices-platform/user-service:latest .

# Push to ECR
docker push ${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/microservices-platform/user-service:latest

# Deploy to Kubernetes
cd ../../kubernetes/base
sed -i "s/ACCOUNT_ID/${AWS_ACCOUNT_ID}/g" user-service-deployment.yaml
kubectl apply -f user-service-deployment.yaml

# Check status
kubectl get pods -n microservices
```

### 4. Verify Everything Works (2 minutes)

```bash
# Check deployments
kubectl get deployments -n microservices

# Port forward to test
kubectl port-forward -n microservices svc/user-service 8000:80 &

# Test health endpoint
curl http://localhost:8000/health

# Create a test user
curl -X POST http://localhost:8000/users \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com","name":"Test User"}'

# Get all users
curl http://localhost:8000/users

# Access Grafana
kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80 &
# Open http://localhost:3000 (admin/admin123)
```

## What You Just Deployed

✅ **Infrastructure:**
- Production-ready VPC with 3 availability zones
- EKS Kubernetes cluster with auto-scaling
- 2 PostgreSQL databases (Multi-AZ capable)
- Redis cache cluster
- S3 bucket for assets
- Complete monitoring stack

✅ **Application:**
- User microservice with REST API
- Horizontal pod auto-scaling (2-10 pods)
- Database connection with caching
- Health checks and readiness probes

✅ **Observability:**
- Prometheus for metrics
- Grafana for dashboards
- Automated alerts
- Resource monitoring

## Quick Commands Reference

```bash
# View all resources
kubectl get all -n microservices

# View logs
kubectl logs -f <pod-name> -n microservices

# Describe a pod
kubectl describe pod <pod-name> -n microservices

# Execute commands in pod
kubectl exec -it <pod-name> -n microservices -- /bin/sh

# Scale deployment
kubectl scale deployment user-service --replicas=5 -n microservices

# Update image
kubectl set image deployment/user-service \
  user-service=new-image:tag -n microservices

# Rollback deployment
kubectl rollout undo deployment/user-service -n microservices

# View Terraform state
cd terraform/environments/dev
terraform show
```

## Access Your Services

| Service | Local Access | Description |
|---------|-------------|-------------|
| User Service | `kubectl port-forward -n microservices svc/user-service 8000:80` | REST API on localhost:8000 |
| Grafana | `kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80` | Dashboards on localhost:3000 |
| Prometheus | `kubectl port-forward -n monitoring svc/prometheus-kube-prometheus-prometheus 9090:9090` | Metrics on localhost:9090 |

## Common Tasks

### Add a New Microservice

1. Create service directory: `microservices/new-service/`
2. Add Dockerfile
3. Create Kubernetes manifests
4. Add to CI/CD pipeline
5. Deploy!

### Scale Your Application

```bash
# Manual scaling
kubectl scale deployment user-service --replicas=10 -n microservices

# Edit HPA
kubectl edit hpa user-service-hpa -n microservices
```

### Update Configuration

```bash
# Update environment variables
kubectl set env deployment/user-service NEW_VAR=value -n microservices

# Update secrets
kubectl create secret generic my-secret --from-literal=key=value -n microservices --dry-run=client -o yaml | kubectl apply -f -
```

### View Metrics in Grafana

1. Access Grafana: http://localhost:3000
2. Login: admin / admin123
3. Import dashboards:
   - ID 315: Kubernetes cluster monitoring
   - ID 3119: Kubernetes pod monitoring
   - ID 6417: Kubernetes deployment monitoring

## Next Steps

Now that you have a working platform:

1. **Add More Services:**
   - Deploy product-service
   - Deploy payment-service
   - Deploy api-gateway

2. **Set Up CI/CD:**
   ```bash
   # Copy GitHub Actions workflows
   cp ci-cd/github-actions/*.yml .github/workflows/
   
   # Add secrets to GitHub:
   # - AWS_ACCESS_KEY_ID
   # - AWS_SECRET_ACCESS_KEY
   ```

3. **Configure Monitoring:**
   - Set up Slack/PagerDuty notifications
   - Customize Grafana dashboards
   - Define SLOs

4. **Add SSL/TLS:**
   - Request ACM certificate
   - Configure ALB with HTTPS
   - Update DNS records

5. **Production Deployment:**
   ```bash
   # Deploy to staging
   ./scripts/deploy-infrastructure.sh staging
   
   # Deploy to production
   ./scripts/deploy-infrastructure.sh prod
   ```

## Troubleshooting

### Pods Not Starting?

```bash
# Check pod status
kubectl get pods -n microservices

# View pod details
kubectl describe pod <pod-name> -n microservices

# Check logs
kubectl logs <pod-name> -n microservices
```

### Can't Connect to Database?

```bash
# Verify secret exists
kubectl get secret user-service-db-credentials -n microservices

# Test from within cluster
kubectl run psql-test --image=postgres:15 --rm -it --restart=Never -- \
  psql -h <rds-endpoint> -U dbadmin -d usersdb
```

### Deployment Failed?

```bash
# Check rollout status
kubectl rollout status deployment/user-service -n microservices

# View rollout history
kubectl rollout history deployment/user-service -n microservices

# Rollback
kubectl rollout undo deployment/user-service -n microservices
```

### Need to Start Over?

```bash
# Delete Kubernetes resources
kubectl delete namespace microservices
kubectl delete namespace monitoring

# Destroy infrastructure
cd terraform/environments/dev
terraform destroy -auto-approve
```

## Cost Estimate

**Development Environment:**
- EKS Cluster: ~$75/month
- EC2 (t3.medium × 2): ~$60/month
- RDS (db.t3.micro × 2): ~$30/month
- ElastiCache (cache.t3.micro): ~$15/month
- NAT Gateway × 3: ~$100/month
- Data Transfer: ~$10/month
- **Total: ~$290/month**

**Cost Optimization Tips:**
- Use t3.micro for development
- Single NAT Gateway instead of 3
- Stop cluster when not in use
- Use Spot instances

## Getting Help

- 📖 [Full Documentation](docs/)
- 🏗️ [Architecture Guide](docs/architecture.md)
- 🚀 [Deployment Guide](docs/deployment.md)
- 🐛 [Troubleshooting](docs/troubleshooting.md)
- 💬 [Open an Issue](https://github.com/your-repo/issues)

## Success Criteria

You're successful when you can:

- ✅ Create a user via API: `curl -X POST http://localhost:8000/users ...`
- ✅ View users: `curl http://localhost:8000/users`
- ✅ See metrics in Grafana
- ✅ View logs in Kubernetes
- ✅ Scale your application
- ✅ Deploy updates

**Congratulations! 🎉 You now have a production-grade microservices platform!**

## What Makes This Production-Ready?

1. **High Availability:** Multi-AZ deployment, auto-scaling, health checks
2. **Security:** Network isolation, encryption, secrets management
3. **Observability:** Comprehensive monitoring, logging, alerting
4. **Automation:** Infrastructure as Code, CI/CD, GitOps
5. **Resilience:** Auto-healing, automatic rollbacks, disaster recovery
6. **Scalability:** Horizontal and vertical scaling, caching layer
7. **Best Practices:** 12-factor app, microservices patterns, cloud-native

---

**Ready to build something amazing? Let's go! 🚀**
