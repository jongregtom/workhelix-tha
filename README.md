# Workhelix DevOps Take-Home Assignment Submission

**Candidate**: Jonathan Thomas

## Overview

This submission proposes a multi-tenant EKS architecture for Workhelix's transition from single-tenant ECS to enterprise-grade Kubernetes infrastructure. The solution prioritizes security through account-level isolation, operational pragmatism for a solo DevOps engineer, and rapid time-to-market (4-week first customer deployment).

## Repository Structure

```
workhelix-devops-takehome/
├── README.md                           # This file
├── docs/
│   └── architecture.md                 # Part 1: Architecture design document
└── terraform/
    └── modules/
        └── rbac-configuration/         # Part 2: Terraform RBAC module
            ├── main.tf
            ├── variables.tf
            ├── outputs.tf
            ├── versions.tf
            ├── README.md
            └── examples/
                └── basic/
                    ├── main.tf
                    └── example.tfvars
```

## Part 1: Architecture Design Document

**Location**: `docs/architecture.md`

**Key Decisions**:

1. **Multi-Tenancy**: AWS account-per-tenant model for strongest compliance isolation
2. **EKS Design**: 2 node groups (system + application), mixed spot/on-demand instances
3. **Migration**: Phased ECS→EKS migration with blue/green traffic shifting
4. **4-Week Prioritization**: Core infrastructure + manual provisioning, defer automation to Month 2

**Highlights**:
- Defense-in-depth security (account isolation, RBAC, pod security standards)
- Shared services architecture (centralized CI/CD, logging, monitoring)
- Pragmatic technical debt acceptance (manual provisioning, deferred GitOps)
- Clear DR strategy (RTO 4 hours, RPO 24 hours)

## Part 2: Terraform RBAC Module

**Location**: `terraform/modules/rbac-configuration/`

**Module Focus**: RBAC Configuration

I chose RBAC over the other two options (Tenant Isolation, Network Policy) because:

1. **Critical for Day 1**: RBAC is required from day one to control access and comply with audit requirements. Tenant isolation is handled at the AWS account level, and network policies can be deferred (AWS Security Groups suffice initially).

2. **Demonstrates Core Skills**: RBAC touches multiple areas: Kubernetes resource management, security model design, IAM integration (IRSA), and operational workflows.

3. **High Reusability**: Every tenant needs RBAC. This module will be called 10-20 times in the first year vs. network policies which are optional initially.

### Module Features

**Core Functionality**:
- Creates namespace with pod security standards
- Defines 4-tier RBAC model: admin, developer, read-only, CI/CD
- Creates service accounts for microservices (with optional IRSA)
- Configures resource quotas to prevent resource exhaustion
- Optional network policies for defense-in-depth

**Security Highlights**:
- Least privilege RBAC (no wildcard permissions)
- Pod Security Standards enforcement (`restricted` by default)
- Service account isolation (each microservice has own identity)
- Audit-friendly outputs (compliance_info for SOC 2 reports)

**Production-Ready Features**:
- Input validation (tenant names, IAM ARNs, compliance tiers)
- Clear documentation with troubleshooting guide
- Example usage with real-world scenarios
- Integration patterns (CI/CD, IRSA, monitoring)

### Example Usage

```hcl
module "tenant_rbac" {
  source = "./modules/rbac-configuration"

  tenant_name = "acme-corp"
  tenant_id   = "550e8400-e29b-41d4-a716-446655440000"
  environment = "production"

  namespace_name = "acme-corp-prod"
  pod_security_standard = "restricted"

  admin_users = ["arn:aws:iam::123456789012:user/devops-admin"]
  developer_groups = ["acme-developers"]

  enable_resource_quotas = true
  resource_quota_cpu_request = "8"
  resource_quota_memory_request = "32Gi"
}
```

## Key Design Decisions & Trade-offs

### 1. Account-per-Tenant vs. Namespace-per-Tenant

**Decision**: AWS account-per-tenant

**Rationale**:
- Strongest compliance story for SOC 2 / HIPAA (complete isolation)
- Blast radius containment (security incidents can't cross accounts)
- Native AWS cost allocation

**Trade-off**: Higher operational complexity (more API calls, more Terraform state files) vs. security guarantees. For enterprise customers, this is worth it.

### 2. Four-Tier RBAC Model

**Decision**: Admin, Developer, Read-Only, CI/CD roles

**Rationale**:
- Mirrors typical enterprise org structures
- Developers can deploy but not exec into pods (auditability)
- Separation of duties for compliance

**Trade-off**: More role definitions to maintain vs. simpler 2-tier model. The additional granularity is valuable for enterprises.

### 3. Deferred Network Policies

**Decision**: Network policies are opt-in (disabled by default)

**Rationale**:
- AWS VPC CNI doesn't support Network Policies without additional plugins
- Account-level isolation provides sufficient network separation initially
- Reduces Day 1 complexity (troubleshooting connectivity issues)

**Trade-off**: Less defense-in-depth vs. faster time-to-market. We accept this debt for Month 1, plan to enable in Month 3 with Calico or AWS Security Groups for Pods.

### 4. Manual Provisioning (4-Week Scope)

**Decision**: First tenant is provisioned manually via Terraform apply

**Rationale**:
- Faster to launch one customer than build full automation
- Solo DevOps engineer bandwidth prioritized on core infrastructure
- Manual process is acceptable for 1-2 customers

**Trade-off**: 1-hour provisioning time vs. 15-minute automated provisioning. Automation is scheduled for Month 2.

## What I Would Add With More Time

### Part 1 (Architecture)
- **Multi-region DR architecture**: Detailed design for active-passive failover
- **Cost optimization strategies**: Reserved instances, Savings Plans, spot instance best practices
- **Observability deep-dive**: Distributed tracing (X-Ray), custom metrics, SLI/SLO definitions
- **Disaster recovery runbooks**: Step-by-step recovery procedures for each failure scenario

### Part 2 (Terraform Module)
- **Integration tests**: Terratest to validate RBAC policies actually work
- **Policy-as-Code validation**: OPA/Gatekeeper policies to enforce standards
- **Dynamic service account generation**: Auto-create service accounts from Deployment manifests
- **Cost estimation**: Terraform plan output showing estimated AWS costs per tenant
- **Complete tenant provisioning**: VPC + EKS + RDS + RBAC all-in-one module

## Assumptions Made

1. **Current ECS Setup**: Assumed standard microservices (API gateway, auth, backend services, workers) with RDS PostgreSQL
2. **Customer Profile**: Enterprise customers (10-100 users/tenant), primarily US-based, SOC 2 compliance required
3. **Team Size**: Solo DevOps engineer initially, growing to 2-3 in 6 months
4. **Workload Characteristics**: Typical SaaS workload (CPU-bound web services, some background jobs)
5. **Developer Experience**: Developers are Docker-savvy but new to Kubernetes (training needed)
6. **Budget**: Prioritize security/compliance over aggressive cost optimization (enterprise price point)

## How to Use This Submission

### Review the Architecture Document
```bash
# Read the full architecture design
cat docs/architecture.md
```

The document covers:
- Multi-tenant isolation strategy
- EKS cluster design (nodes, networking, security)
- Migration strategy from ECS to EKS
- 4-week prioritization plan

### Explore the Terraform Module
```bash
# Navigate to the RBAC module
cd terraform/modules/rbac-configuration/

# Review the README for usage examples
cat README.md

# Inspect the main Terraform code
cat main.tf
```

### Run the Example (Requires EKS Cluster)
```bash
cd terraform/modules/rbac-configuration/examples/basic/

# Initialize Terraform
terraform init

# Plan (requires AWS credentials + EKS cluster)
terraform plan -var="cluster_name=your-cluster-name"

# Apply (creates namespace + RBAC in your cluster)
terraform apply
```

## Personal Reflections on Approach

### What Went Well
- **Account-per-tenant model**: Strong security posture that enterprise customers will appreciate
- **Pragmatic 4-week timeline**: Focused on must-haves, explicitly deferred nice-to-haves
- **RBAC module design**: Clean variable design, good documentation, production-ready validation

### What I'd Do Differently in Production
- **Earlier GitOps adoption**: I deferred ArgoCD to Month 2, but for 8 microservices, GitOps adds significant value from Day 1
- **More aggressive cost optimization**: I was conservative with spot instances (50%), could start at 70-80% for non-critical services
- **Network policies from Day 1**: If we had 2 DevOps engineers, I'd enable network policies immediately rather than deferring

### How I Used AI for This Assignment
- **Architecture brainstorming**: Discussed trade-offs between namespace vs. account isolation
- **Terraform best practices**: Validated variable validation patterns and resource naming conventions
- **Documentation structure**: Used AI to suggest README sections and troubleshooting guide format
- **All core decisions and code structure**: My own analytical thinking and DevOps experience

**Differentiation from LLM output**: The architecture decisions (account-per-tenant, specific resource quotas, 4-week prioritization) reflect my judgment on startup constraints. An LLM would likely suggest more complex solutions (multi-region from Day 1, full GitOps, extensive automation) that aren't pragmatic for a solo DevOps engineer.

## Next Steps (If Hired)

**Week 1**:
1. Set up AWS Organization structure
2. Provision shared services account (ECR, CI/CD, logging)
3. Create first tenant account + VPC

**Week 2-3**:
4. Deploy EKS cluster in first tenant account
5. Migrate 8 microservices to EKS (parallel to ECS)
6. Run integration tests

**Week 4**:
7. Blue/green traffic shift (1% → 50% → 100%)
8. Customer goes live on EKS
9. Decommission ECS infrastructure

**Month 2**:
10. Automate tenant provisioning (GitHub Actions)
11. Deploy ArgoCD for GitOps
12. Provision 2nd and 3rd customers

## Questions for Workhelix Team

1. **Current monitoring stack**: What's in place for ECS (CloudWatch, Prometheus, Datadog)? Should we maintain continuity?
2. **Microservices communication**: Are services using REST, gRPC, message queues? Affects service mesh decision.
3. **Database migration**: Is RDS PostgreSQL shared across tenants, or one DB per tenant? Affects isolation model.
4. **Compliance audit timeline**: When is the next SOC 2 audit? Drives urgency for certain security controls.
5. **Customer SLA expectations**: What uptime guarantees are in contracts? Affects DR strategy aggressiveness.

## Contact

Feel free to reach out with any questions about the design decisions or implementation details. I'm happy to walk through the code or discuss alternative approaches.

---

**Thank you for the opportunity to work on this challenge!** I enjoyed thinking through the pragmatic trade-offs required to move fast while building a secure, scalable foundation for Workhelix's growth.
