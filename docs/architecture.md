# Workhelix Multi-Tenant EKS Architecture Design

**Author**: Jonathan Thomas
**Status**: Design Proposal

## Executive Summary

This document outlines the migration from single-tenant ECS Fargate to a multi-tenant EKS architecture supporting 10-20 enterprise customers with strict isolation requirements. The design prioritizes rapid time-to-market (4-week initial deployment), security through defense-in-depth, and operational pragmatism for a solo DevOps engineer.

**Key Decisions**:
- Separate AWS accounts per enterprise tenant (strongest isolation)
- Shared EKS cluster per tenant account (balance cost/complexity)
- Infrastructure-as-Code driven provisioning via Terraform
- Phased migration with traffic shifting capability

---

## 1. Multi-Tenant Architecture

### 1.1 Tenant Isolation Strategy

**Decision: AWS Account-per-Tenant Model**

Each enterprise customer receives a dedicated AWS account within our AWS Organization. This provides:

- **Strongest Compliance Posture**: Complete billing, IAM, and resource isolation for SOC 2/HIPAA
- **Blast Radius Containment**: Security incidents/misconfigurations cannot cross tenant boundaries
- **Customer Confidence**: Enterprise security teams can audit "their" account
- **Cost Transparency**: Native AWS cost allocation per customer

**Architecture**:
```
AWS Organization (Workhelix)
├── Management Account
│   ├── Billing consolidation
│   ├── Organization SCPs
│   └── Cross-account IAM roles
├── Shared Services Account
│   ├── CI/CD (GitHub Actions runners, artifact storage)
│   ├── Centralized logging (CloudWatch → S3 → Athena)
│   ├── Monitoring aggregation (Prometheus/Grafana)
│   ├── Container registry (ECR)
│   └── Terraform state backend (S3 + DynamoDB)
├── Tenant Account: Customer-A
│   ├── VPC (isolated network)
│   ├── EKS Cluster
│   ├── RDS PostgreSQL (encrypted, private subnets)
│   └── Tenant-specific resources
└── Tenant Account: Customer-B
    └── (same structure)
```

**Trade-offs Considered**:
- ❌ **Namespace-per-tenant in shared cluster**: Rejected - difficult to achieve HIPAA-grade isolation, shared control plane risk
- ❌ **Cluster-per-tenant in single account**: Better than namespaces, but IAM boundaries less clear for compliance audits
- ✅ **Account-per-tenant**: Higher AWS API complexity, but strongest isolation and clearest compliance story

### 1.2 Tenant Provisioning Workflow

**Automated Provisioning Pipeline**:

```
Trigger: Sales closes deal → Salesforce webhook
    ↓
1. GitHub Actions Workflow triggers
    ↓
2. Create AWS Account via Organizations API
    ↓
3. Terraform applies baseline infrastructure:
   - VPC (3 AZ, public/private subnets)
   - EKS cluster (1.31)
   - Node groups (on-demand + spot)
   - RDS PostgreSQL
   - Security groups, NACLs
   - IAM roles (EKS cluster, node, application)
    ↓
4. Deploy platform services via Helm:
   - Ingress controller (AWS Load Balancer Controller)
   - cert-manager (TLS certificate automation)
   - external-dns (Route53 integration)
   - Prometheus/Grafana stack
    ↓
5. Deploy application microservices via ArgoCD
    ↓
6. Run smoke tests
    ↓
7. Notify operations: Tenant Ready
```

**Manual Steps** (initial 4-week scope):
- DNS delegation (customer provides subdomain, we configure Route53 hosted zone)
- Customer VPN/PrivateLink setup (if required)
- Initial admin user creation in application

**Automation Maturity Path**:
- **Week 4**: Manual DNS, semi-automated Terraform apply
- **Month 3**: Fully automated provisioning, self-service portal for sales
- **Month 6**: Customer self-service onboarding portal

### 1.3 Shared Services Architecture

**Centralized Components** (Shared Services Account):

| Service | Purpose | Access Pattern |
|---------|---------|----------------|
| **ECR** | Container images | Cross-account IAM role allows tenant EKS clusters to pull |
| **CI/CD** | GitHub Actions self-hosted runners | Push images to ECR, trigger ArgoCD in tenant accounts |
| **Logs** | CloudWatch Logs → S3 (30-day retention) | Cross-account log delivery, Athena for querying |
| **Metrics** | Prometheus federation | Tenant Prometheus → Central Prometheus via VPC peering |
| **Secrets** | AWS Secrets Manager (rotation) | Cross-account access for shared secrets (API keys) |

**Security Model**:
- Cross-account access via IAM roles (no API keys)
- VPC peering between Shared Services ↔ Tenant accounts (private communication)
- AWS PrivateLink for ECR (no internet egress for image pulls)

---

## 2. EKS Cluster Design

### 2.1 Node Group Strategy

**Configuration per Tenant Cluster**:

```
Node Groups (Managed):
├── system-on-demand (t3.large, 2-4 nodes)
│   ├── Purpose: Cluster add-ons, monitoring, ingress
│   ├── Taints: workload=system:NoSchedule
│   └── Labels: workload=system
└── application-mixed (m5.xlarge, 3-10 nodes)
    ├── Purpose: Microservices workload
    ├── Mix: 50% on-demand (baseline) + 50% spot (cost optimization)
    └── Auto-scaling: Cluster Autoscaler (min=3, max=10)
```

**Instance Type Rationale**:
- **t3.large** for system: Burstable, sufficient for low-volume add-ons
- **m5.xlarge** for apps: Balanced compute/memory (4 vCPU, 16 GB), good for backend services
- **Spot instances**: 50% cost savings acceptable for stateless microservices with graceful shutdown

**Future Optimization** (Month 6+):
- Karpenter for more intelligent bin-packing and instance type diversification
- Graviton (ARM) instances for cost savings on compatible workloads

### 2.2 Networking Design

**VPC Architecture** (per tenant):

```
VPC: 10.0.0.0/16
├── Public Subnets (10.0.0.0/20) - 3 AZs
│   ├── NAT Gateways
│   └── ALB for ingress
├── Private Subnets - Application (10.0.16.0/20) - 3 AZs
│   ├── EKS worker nodes
│   └── Application pods
└── Private Subnets - Database (10.0.32.0/20) - 3 AZs
    └── RDS PostgreSQL Multi-AZ
```

**CNI Configuration**:
- **AWS VPC CNI** (native mode, not custom CNI)
- Pod IP addresses from VPC CIDR (secondary CIDR if needed for IP exhaustion)
- Security groups for pods (SG per microservice for fine-grained control)

**Ingress/Load Balancing**:
- **AWS Load Balancer Controller**: Provisions ALB automatically from Ingress resources
- **TLS Termination**: ALB → ACM certificates (automated by cert-manager)
- **Routing**: Path-based routing to microservices

```
customer-a.workhelix.com
    ↓
  [ALB]
    ↓
Ingress Controller
    ├── /api → api-gateway service
    ├── /auth → auth service
    └── /app → frontend service
```

### 2.3 Security Model

**RBAC Strategy**:

```
Cluster Roles (ClusterRole):
├── platform-admin (Workhelix DevOps)
│   └── Full cluster access (node management, CRDs)
├── namespace-admin (per microservice team)
│   └── Full access within namespace (deploy, scale, logs)
└── developer-readonly (developers)
    └── Read-only (view pods, logs, no exec)

Service Accounts:
├── argocd-deployer (CI/CD)
│   └── Create/update deployments, services
├── prometheus (monitoring)
│   └── Read metrics from all namespaces
└── app-service-accounts (per microservice)
    └── Minimal permissions (IRSA for AWS API access)
```

**Network Policies**:
- Default deny all ingress/egress in application namespaces
- Explicit allow rules per microservice communication pattern
- Example: `api-gateway` → `auth-service`, `user-service` but not `billing-service`

**Pod Security Standards**:
- Enforce `restricted` policy (no privileged containers, no host namespace access)
- Exception: Monitoring agents run in `privileged` system namespace

**Secrets Management**:
- AWS Secrets Manager + External Secrets Operator (syncs to K8s secrets)
- Secrets rotation automated via Lambda functions
- IRSA (IAM Roles for Service Accounts) for AWS API access (no hardcoded credentials)

### 2.4 Cluster Operations

**Upgrades**:
- **Frequency**: Every 6 months (EKS releases quarterly, we skip one release)
- **Process**:
  1. Upgrade control plane (in-place, minimal downtime)
  2. Create new node group with updated AMI
  3. Cordon old nodes, drain gracefully
  4. Terminate old node group
- **Testing**: Automated in a staging tenant account first

**Patching**:
- Node AMI updates monthly via managed node groups (auto-update enabled)
- Application deployments: Rolling updates with pod disruption budgets

**Backup/Restore**:
- **Cluster state**: Velero (backup to S3, daily snapshots)
- **Databases**: RDS automated backups (35-day retention, point-in-time recovery)
- **GitOps**: All Kubernetes manifests in Git (cluster reproducible from code)

**Disaster Recovery**:
- **RPO**: 24 hours (daily Velero backups)
- **RTO**: 4 hours (Terraform re-provision cluster + restore from backup)

---

## 3. Migration Strategy

### 3.1 Migration Approach

**Goal**: Zero downtime migration from ECS to EKS over 6-8 weeks

**Phases**:

```
Phase 1: Parallel Infrastructure (Week 1-2)
- Build first EKS tenant cluster
- Deploy all 8 microservices to EKS (no traffic)
- Run integration tests

Phase 2: Dark Launch (Week 3)
- Route 1% traffic to EKS via weighted DNS (Route53)
- Monitor error rates, latency
- Rollback capability: Flip DNS back to ECS

Phase 3: Gradual Cutover (Week 4-5)
- Increase EKS traffic: 10% → 50% → 100%
- Blue/green deployment at DNS level
- Pause if metrics degrade

Phase 4: Decommission ECS (Week 6)
- Terminate ECS tasks
- Remove ECS infrastructure
```

### 3.2 Service Migration Order

**Order** (least risky → most risky):

1. **Frontend service** (stateless, easiest rollback)
2. **Auth service** (critical but well-tested)
3. **API gateway** (traffic routing, monitor closely)
4. **Read-heavy services** (user-service, product-catalog)
5. **Write-heavy services** (order-service, billing-service)
6. **Background workers** (async jobs, can run dual for safety)
7. **Shared database migration** (PostgreSQL, already on RDS - no migration)

**Rationale**:
- Start with services that have low write risk
- Delay critical payment/billing services until confidence is high
- Workers can run in both ECS + EKS simultaneously during transition

### 3.3 Transition Period Management

**Handling Hybrid ECS + EKS**:

```
Load Balancer (ALB)
    ↓
  [Target Groups]
    ├── ECS Tasks (weight: 90%)
    └── EKS Pods (weight: 10%)
```

**Shared Resources**:
- **Database**: RDS PostgreSQL accessible from both ECS + EKS VPCs (VPC peering)
- **Secrets**: Both environments read from same Secrets Manager
- **Service Discovery**: Consul or AWS Cloud Map for cross-environment service communication

**Monitoring**:
- Unified dashboards showing ECS + EKS metrics side-by-side
- Alerts on error rate divergence between environments
- Distributed tracing (X-Ray) to follow requests across ECS → EKS boundaries

### 3.4 Rollback Plan

**Trigger Conditions**:
- Error rate >1% in EKS vs ECS baseline
- P99 latency >500ms increase
- Any customer-reported data inconsistency

**Rollback Steps** (< 5 minutes):
1. Update Route53 weighted record → 100% to ECS
2. DNS propagation (60-second TTL configured)
3. Keep EKS running for investigation
4. Postmortem required before retry

**Prevention**:
- Automated canary analysis (Flagger or manual scripts)
- Feature flags for incremental rollout per customer
- Database migrations backward-compatible (additive columns, no deletions)

---

## 4. Prioritization for 4-Week Launch

### 4.1 Must-Have (Weeks 1-4)

**Infrastructure** (70% of time):
- ✅ Single tenant AWS account + VPC + EKS cluster
- ✅ Basic Terraform modules (VPC, EKS, RDS, IAM)
- ✅ Manual provisioning process (documented runbook)
- ✅ Deploy all 8 microservices to EKS
- ✅ Ingress with TLS (cert-manager + Let's Encrypt)
- ✅ Basic RBAC (admin access for DevOps)

**Operations** (20% of time):
- ✅ CloudWatch Logs aggregation
- ✅ Basic Prometheus + Grafana (CPU, memory, request rate)
- ✅ On-call runbook (how to scale, restart pods)

**Migration** (10% of time):
- ✅ ECS → EKS migration plan documented
- ✅ Rollback procedure tested

### 4.2 Defer to Month 2-3

**Automation**:
- ⏳ Fully automated tenant provisioning (GitHub Actions pipeline)
- ⏳ Self-service portal for sales

**Advanced Security**:
- ⏳ Network policies (start with default allow, tighten later)
- ⏳ Pod Security Standards enforcement (audit mode first)
- ⏳ IRSA for all services (initially use IAM instance profile)

**GitOps**:
- ⏳ ArgoCD for continuous deployment (initially kubectl apply from CI/CD)

**Multi-Region**:
- ⏳ Second region (DR capability) - start with single us-east-1

### 4.3 Technical Debt We're Accepting

**Decision Log**:

| Debt Item | Why Acceptable | Paydown Timeline |
|-----------|----------------|------------------|
| Manual tenant provisioning | First customer tolerates 1-hour setup | Month 2 |
| Loose network policies | Low external attack surface with VPC isolation | Month 3 |
| Single region | Customer SLA allows 4-hour RTO | Month 4 |
| No GitOps (ArgoCD) | kubectl apply is fast enough for 8 services | Month 2 |
| Spot instances at 50% only | Need confidence before aggressive cost optimization | Month 6 |

**What We're NOT Deferring** (Non-negotiable):
- ✅ Strong tenant isolation (AWS accounts)
- ✅ Encryption at rest (RDS, EBS volumes)
- ✅ TLS in transit
- ✅ RBAC fundamentals
- ✅ Logging and basic monitoring

---

## 5. Day 2 Operations (Bonus)

### 5.1 Monitoring & Alerting

**Metrics Stack**:
```
Tenant Prometheus (per cluster)
    ↓
Remote Write
    ↓
Central Prometheus (Shared Services)
    ↓
Grafana Dashboards
```

**Key Alerts**:
- Pod crash loop (5 restarts in 10 minutes)
- Node disk usage >80%
- High error rate (5xx >1% of requests)
- Certificate expiration <7 days

**On-Call Runbooks**:
- Stored in Git repository (Markdown)
- Linked from alert notifications (PagerDuty/Opsgenie)
- Example: "Pod OOMKilled" → Check memory limits → Scale vertically

### 5.2 Developer Experience

**Deployment Workflow**:
```
Developer pushes code to GitHub
    ↓
GitHub Actions builds Docker image
    ↓
Push to ECR with tag (commit SHA + semver)
    ↓
Update Kubernetes manifest in Git (GitOps repo)
    ↓
ArgoCD detects change → deploys to EKS
    ↓
Slack notification: "service-X v1.2.3 deployed to production"
```

**Developer Tools**:
- **kubectl access**: Developers get read-only access via AWS IAM + Kubernetes RBAC
- **Logs**: `kubectl logs` or Grafana Loki for aggregated logs
- **Local development**: Docker Compose for local microservices testing (not K8s)

**Quality of Life**:
- Staging tenant account (mirrors production)
- Automated smoke tests in CI/CD
- Cost visibility dashboard per tenant (AWS Cost Explorer)

---

## Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────┐
│                     AWS Organization                            │
│                                                                 │
│  ┌─────────────────────┐       ┌──────────────────────────────┐ │
│  │ Management Account  │       │   Shared Services Account    │ │
│  │                     │       │                              │ │
│  │  • Organizations    │◄────► │  • ECR (container registry)  │ │
│  │  • Billing          │       │  • CI/CD (GitHub Actions)    │ │
│  │  • IAM policies     │       │  • Central Prometheus        │ │
│  └─────────────────────┘       │  • S3 (logs, Terraform)      │ │
│                                │  • Secrets Manager           │ │
│                                └──────────────▲───────────────┘ │
│                                               │                 │
│                                          VPC Peering            │
│                                               │                 │
│  ┌────────────────────────────────────────────┼────────────────┐│
│  │ Tenant Account: Customer-A                 │                ││
│  │                                            │                ││
│  │  VPC (10.0.0.0/16)                         │                ││
│  │  ┌──────────────────────────────────────────────────────┐   ││
│  │  │                  EKS Cluster                         │   ││
│  │  │                                                      │   ││
│  │  │  ┌─────────────┐  ┌─────────────┐  ┌────────────┐    │   ││
│  │  │  │  Node Group │  │  Node Group │  │   Add-ons  │    │   ││
│  │  │  │   (system)  │  │    (apps)   │  │            │    │   ││
│  │  │  │             │  │             │  │ • Ingress  │    │   ││
│  │  │  │  [Pods]     │  │  [Pods]     │  │ • Metrics  │    │   ││
│  │  │  │  - ingress  │  │  - api-gw   │  │ • Logs     │    │   ││
│  │  │  │  - monitor  │  │  - auth     │  │            │    │   ││
│  │  │  │             │  │  - services │  │            │    │   ││
│  │  │  └─────────────┘  └─────────────┘  └────────────┘    │   ││
│  │  │                                                      │   ││
│  │  └──────────────────────────────────────────────────────┘   ││
│  │                          │                                  ││
│  │                          ▼                                  ││
│  │  ┌──────────────────────────────────────────────────────┐   ││
│  │  │  RDS PostgreSQL (Multi-AZ, encrypted)                │   ││
│  │  │  Private Subnets                                     │   ││
│  │  └──────────────────────────────────────────────────────┘   ││
│  │                          │                                  ││
│  │  ┌───────────────────────▼──────────────────────────────┐   ││
│  │  │  ALB (public) → customer-a.workhelix.com             │   ││
│  │  │  TLS termination (ACM)                               │   ││
│  │  └──────────────────────────────────────────────────────┘   ││
│  └─────────────────────────────────────────────────────────────┘│
│                                                                 │
│  ┌─────────────────────────────────────────────────────────────┐│
│  │ Tenant Account: Customer-B (same structure)                 ││
│  └─────────────────────────────────────────────────────────────┘│
└─────────────────────────────────────────────────────────────────┘

Internet
    │
    ▼
 [Route53] → customer-a.workhelix.com → ALB (Customer-A VPC)
```

---

## Conclusion

This architecture balances enterprise compliance requirements (account-level isolation), operational pragmatism (manual provisioning for first customer), and future scalability (GitOps, automation roadmap). The 4-week timeline is achievable by a solo DevOps engineer focusing on core infrastructure and deferring automation polish to month 2-3.

**Success Metrics**:
- First enterprise customer live in 4 weeks ✅
- Tenant provisioning time: 1 hour (manual) → 15 minutes (automated by Month 2)
- Zero security incidents related to tenant isolation
- 99.9% uptime SLA met

**Next Steps**:
1. CTO review and approval
2. Provision shared services account + first tenant account
3. Terraform module development
4. Parallel ECS/EKS testing environment
