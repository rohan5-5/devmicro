# Architecture Documentation

## Overview

This document describes the architecture of the Microservices Platform, a production-grade cloud-native application built with modern DevOps practices.

## High-Level Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│                          Internet/Users                              │
└────────────────────────────┬────────────────────────────────────────┘
                             │
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│                     Application Load Balancer (ALB)                  │
│                         + AWS WAF + SSL/TLS                          │
└────────────────────────────┬────────────────────────────────────────┘
                             │
┌────────────────────────────┴────────────────────────────────────────┐
│                    Amazon EKS Cluster (Kubernetes)                   │
│                                                                       │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐              │
│  │ API Gateway  │  │ User Service │  │Product Service│              │
│  │   (Node.js)  │  │  (Python)    │  │    (Go)       │              │
│  └──────┬───────┘  └──────┬───────┘  └──────┬────────┘              │
│         │                 │                  │                        │
│         │  ┌──────────────┴──────────────┐  │                        │
│         │  │    Payment Service          │  │                        │
│         │  │      (Node.js)              │  │                        │
│         │  └──────────────┬──────────────┘  │                        │
│         │                 │                  │                        │
└─────────┼─────────────────┼──────────────────┼────────────────────────┘
          │                 │                  │
          │                 │                  │
┌─────────┼─────────────────┼──────────────────┼────────────────────────┐
│         │                 │                  │                         │
│  ┌──────▼─────┐   ┌───────▼────┐    ┌───────▼────┐                  │
│  │ Redis      │   │  RDS       │    │  RDS       │                   │
│  │ (Cache)    │   │  Users DB  │    │  Products  │                   │
│  │            │   │ (Postgres) │    │  DB        │                   │
│  └────────────┘   └────────────┘    └────────────┘                   │
│                                                                        │
│                     Data Layer                                        │
└────────────────────────────────────────────────────────────────────────┘

┌────────────────────────────────────────────────────────────────────────┐
│                    Observability & Monitoring                          │
│                                                                         │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐                │
│  │  Prometheus  │  │   Grafana    │  │  ELK Stack   │                │
│  │   (Metrics)  │  │ (Dashboards) │  │   (Logs)     │                │
│  └──────────────┘  └──────────────┘  └──────────────┘                │
└────────────────────────────────────────────────────────────────────────┘
```

## Network Architecture

### VPC Layout

```
VPC: 10.0.0.0/16

├── Availability Zone A (us-east-1a)
│   ├── Public Subnet: 10.0.0.0/24
│   ├── Private Subnet: 10.0.10.0/24
│   └── Database Subnet: 10.0.20.0/24
│
├── Availability Zone B (us-east-1b)
│   ├── Public Subnet: 10.0.1.0/24
│   ├── Private Subnet: 10.0.11.0/24
│   └── Database Subnet: 10.0.21.0/24
│
└── Availability Zone C (us-east-1c)
    ├── Public Subnet: 10.0.2.0/24
    ├── Private Subnet: 10.0.12.0/24
    └── Database Subnet: 10.0.22.0/24
```

### Subnet Types

**Public Subnets:**
- Contains NAT Gateways
- Contains Load Balancers
- Routes to Internet Gateway
- Used for ingress traffic

**Private Subnets:**
- Contains EKS worker nodes
- Contains application pods
- Routes through NAT Gateway for egress
- No direct internet access

**Database Subnets:**
- Contains RDS instances
- Contains ElastiCache clusters
- No internet access
- Only accessible from private subnets

## Microservices Architecture

### Service Communication

```
┌─────────────┐
│   Client    │
└──────┬──────┘
       │ HTTPS
       ▼
┌─────────────┐
│     ALB     │
└──────┬──────┘
       │
       ▼
┌─────────────┐      REST API      ┌──────────────┐
│ API Gateway ├──────────────────►  │ User Service │
│  (Port 8080)│                     │  (Port 8000) │
└──────┬──────┘                     └──────┬───────┘
       │                                   │
       │ REST API                          │ SQL
       │                                   ▼
       │                            ┌──────────────┐
       │                            │  Users DB    │
       │                            │ (PostgreSQL) │
       │                            └──────────────┘
       │
       │ REST API      ┌──────────────┐
       ├───────────────► Product      │
       │               │ Service      │
       │               │ (Port 8001)  │
       │               └──────┬───────┘
       │                      │ SQL
       │                      ▼
       │               ┌──────────────┐
       │               │  Products DB │
       │               │ (PostgreSQL) │
       │               └──────────────┘
       │
       │ REST API      ┌──────────────┐
       └───────────────► Payment      │
                       │ Service      │
                       │ (Port 8002)  │
                       └──────────────┘

All services connect to Redis (Port 6379) for caching
```

### Service Details

#### API Gateway (Node.js)
- **Port:** 8080
- **Purpose:** Entry point for all client requests
- **Responsibilities:**
  - Request routing
  - Authentication/Authorization
  - Rate limiting
  - Request/response transformation
  - API versioning

#### User Service (Python/FastAPI)
- **Port:** 8000
- **Database:** PostgreSQL (users)
- **Responsibilities:**
  - User registration
  - User authentication
  - Profile management
  - User data CRUD operations

#### Product Service (Go)
- **Port:** 8001
- **Database:** PostgreSQL (products)
- **Responsibilities:**
  - Product catalog management
  - Inventory tracking
  - Product search
  - Product recommendations

#### Payment Service (Node.js)
- **Port:** 8002
- **Responsibilities:**
  - Payment processing
  - Transaction management
  - Payment gateway integration
  - Refund handling

## Data Layer

### Database Architecture

**RDS PostgreSQL Instances:**
- Multi-AZ deployment for high availability
- Automated backups with 7-day retention (dev) / 30 days (prod)
- Encryption at rest using KMS
- Enhanced monitoring enabled
- Performance Insights enabled

**Database per Service Pattern:**
- Each microservice has its own database
- Ensures loose coupling
- Enables independent scaling
- Prevents shared database bottlenecks

### Caching Strategy

**ElastiCache Redis:**
- Used for:
  - Session management
  - API response caching
  - Database query result caching
  - Rate limiting counters
- Cache invalidation strategy: TTL + manual invalidation
- Cluster mode for high availability

## Security Architecture

### Network Security

```
┌─────────────────────────────────────────────────────────────┐
│                    Internet                                  │
└────────────────────┬────────────────────────────────────────┘
                     │ HTTPS only (443)
                     ▼
              ┌──────────────┐
              │   AWS WAF    │  ◄─ DDoS Protection
              └──────┬───────┘     Rate Limiting
                     │              SQL Injection Protection
                     ▼
              ┌──────────────┐
              │     ALB      │
              │  (SSL/TLS)   │
              └──────┬───────┘
                     │
         ┌───────────┴──────────┐
         │    Security Group    │
         │  Allow: 80, 443      │
         └───────────┬──────────┘
                     │
              ┌──────▼───────┐
              │ EKS Worker   │
              │   Nodes      │
              └──────┬───────┘
                     │
         ┌───────────┴──────────┐
         │    Security Group    │
         │  Allow: Pod traffic  │
         └───────────┬──────────┘
                     │
         ┌───────────┴──────────┐
         │    Network Policies  │
         │  Pod-to-Pod rules    │
         └──────────────────────┘
```

### Security Controls

1. **Network Segmentation:**
   - Public/Private/Database subnet isolation
   - Security groups with least privilege
   - Network ACLs for additional layer

2. **Encryption:**
   - TLS/SSL for data in transit
   - KMS encryption for data at rest
   - Secrets Manager for credentials

3. **Access Control:**
   - IAM roles with least privilege
   - IRSA (IAM Roles for Service Accounts)
   - Pod Security Policies

4. **Compliance:**
   - VPC Flow Logs enabled
   - CloudTrail for API auditing
   - CloudWatch Logs for application logs

## High Availability & Resilience

### Multi-AZ Architecture

- **EKS Control Plane:** Automatically distributed across AZs
- **Worker Nodes:** Distributed across 3 AZs
- **RDS:** Multi-AZ with automatic failover
- **ElastiCache:** Multi-AZ with automatic failover
- **Load Balancers:** Distributed across AZs

### Failure Scenarios

| Failure Type | Impact | Recovery |
|-------------|--------|----------|
| Single Pod Failure | None (HPA maintains replicas) | Automatic restart |
| Node Failure | Temporary degradation | Pods rescheduled to healthy nodes |
| AZ Failure | Reduced capacity | Traffic routed to healthy AZs |
| Database Primary Failure | Brief interruption | Automatic failover to standby |
| Service Deployment Issue | Automatic rollback | Rolling update with health checks |

### Auto-Scaling

**Horizontal Pod Autoscaler (HPA):**
- Scales pods based on CPU/Memory
- Min replicas: 2
- Max replicas: 10
- Target CPU: 70%
- Target Memory: 80%

**Cluster Autoscaler:**
- Scales worker nodes based on pod demand
- Considers pod resource requests
- Respects node affinity rules

**Database Scaling:**
- Vertical scaling for RDS (change instance type)
- Read replicas for read-heavy workloads
- Storage auto-scaling enabled

## Observability

### Three Pillars

```
┌─────────────────────────────────────────────────────────┐
│                     Metrics (Prometheus)                 │
│  - Request rate, latency, error rate                    │
│  - CPU, memory, disk usage                              │
│  - Custom business metrics                              │
└───────────────────────┬─────────────────────────────────┘
                        │
                        │ Correlated in Grafana
                        │
┌───────────────────────┴─────────────────────────────────┐
│                     Logs (ELK Stack)                     │
│  - Application logs (JSON formatted)                    │
│  - Access logs                                          │
│  - Error logs                                           │
└───────────────────────┬─────────────────────────────────┘
                        │
                        │ Distributed traces
                        │
┌───────────────────────┴─────────────────────────────────┐
│                  Traces (Jaeger/X-Ray)                   │
│  - Request flows across services                        │
│  - Performance bottlenecks                              │
│  - Dependency mapping                                   │
└─────────────────────────────────────────────────────────┘
```

### Key Metrics

**RED Metrics (for each service):**
- Rate: Requests per second
- Errors: Error rate (%)
- Duration: Response time (P50, P95, P99)

**USE Metrics (for infrastructure):**
- Utilization: CPU, memory usage
- Saturation: Queue length, wait time
- Errors: Error count, failure rate

### Alerting Strategy

**Severity Levels:**
- **Critical:** Immediate action required (page on-call)
- **Warning:** Investigation needed (Slack notification)
- **Info:** Awareness only (no immediate action)

**Alert Examples:**
- Critical: Service down, high error rate, database unavailable
- Warning: High CPU usage, approaching rate limits, slow response time
- Info: Deployment started, scaling event

## CI/CD Pipeline

```
┌─────────────┐
│  Developer  │
│ Push Code   │
└──────┬──────┘
       │
       ▼
┌──────────────────────────────────────────────────────────┐
│                    GitHub                                 │
│  ┌────────────────────────────────────────────────┐     │
│  │  Pull Request Triggers                         │     │
│  │  - Run unit tests                              │     │
│  │  - Run integration tests                       │     │
│  │  - Security scan (Trivy)                       │     │
│  │  - Code quality check                          │     │
│  └────────────────────────────────────────────────┘     │
└──────┬───────────────────────────────────────────────────┘
       │ Merge to develop/main
       ▼
┌──────────────────────────────────────────────────────────┐
│              GitHub Actions (CI)                          │
│  1. Build Docker image (multi-stage)                     │
│  2. Scan image (Trivy)                                   │
│  3. Push to ECR                                          │
│  4. Update Kubernetes manifests                          │
└──────┬───────────────────────────────────────────────────┘
       │
       ▼
┌──────────────────────────────────────────────────────────┐
│              ArgoCD (GitOps CD)                          │
│  1. Detect manifest changes                              │
│  2. Sync with cluster                                    │
│  3. Rolling update                                       │
│  4. Health check                                         │
│  5. Automatic rollback on failure                        │
└──────┬───────────────────────────────────────────────────┘
       │
       ▼
┌──────────────────────────────────────────────────────────┐
│         Kubernetes Cluster                               │
│  Dev → Staging → Production                              │
└──────────────────────────────────────────────────────────┘
```

### Deployment Strategies

**Blue-Green Deployment:**
- Maintain two identical environments
- Switch traffic instantly
- Quick rollback capability

**Canary Deployment:**
- Gradual traffic shift (10% → 50% → 100%)
- Monitor metrics at each stage
- Automatic rollback on anomalies

## Cost Optimization

### Development Environment
- Use t3.micro instances for RDS
- Single AZ deployment
- Shorter backup retention (7 days)
- Smaller cache instances
- **Estimated Cost:** ~$150-200/month

### Production Environment
- Use r6g instances for RDS
- Multi-AZ deployment
- 30-day backup retention
- Larger cache instances
- **Estimated Cost:** ~$500-800/month

### Cost Optimization Strategies
1. Use Spot instances for non-critical workloads
2. Implement auto-scaling to right-size resources
3. Use S3 lifecycle policies
4. Reserved instances for steady-state workload
5. Regular cost reviews and optimization

## Disaster Recovery

### Backup Strategy

**RDS Backups:**
- Automated daily backups
- Point-in-time recovery up to 35 days
- Cross-region backup replication (prod)

**Application Data:**
- S3 versioning enabled
- Cross-region replication (prod)
- Lifecycle policies for old versions

**Kubernetes State:**
- etcd snapshots
- Cluster configuration in Git
- Infrastructure as Code (Terraform)

### Recovery Objectives

**Development:**
- RTO (Recovery Time Objective): 4 hours
- RPO (Recovery Point Objective): 24 hours

**Production:**
- RTO: 1 hour
- RPO: 5 minutes

## Future Enhancements

1. **Service Mesh (Istio):**
   - Advanced traffic management
   - mTLS between services
   - Circuit breaking
   - Observability enhancement

2. **Multi-Region Deployment:**
   - Active-active setup
   - Global load balancing
   - Data replication

3. **Advanced Security:**
   - Runtime security (Falco)
   - Image signing (Notary)
   - Policy enforcement (OPA)

4. **ML/AI Integration:**
   - Anomaly detection
   - Predictive scaling
   - Intelligent alerting

5. **Chaos Engineering:**
   - Automated failure injection
   - Resilience testing
   - Game days

## References

- [AWS Well-Architected Framework](https://aws.amazon.com/architecture/well-architected/)
- [Kubernetes Best Practices](https://kubernetes.io/docs/concepts/)
- [12-Factor App Methodology](https://12factor.net/)
- [Microservices Patterns](https://microservices.io/patterns/)
- [Site Reliability Engineering](https://sre.google/)
