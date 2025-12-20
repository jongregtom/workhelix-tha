# Workhelix EKS RBAC Configuration Module

## Overview

This Terraform module configures Kubernetes Role-Based Access Control (RBAC) for multi-tenant EKS clusters at Workhelix. It provides a standardized, secure approach to tenant isolation by creating namespaces with appropriate roles, service accounts, and resource constraints.

**Key Features**:
- Per-tenant namespace isolation with resource quotas
- Four-tier RBAC model (admin, developer, read-only, CI/CD)
- Service accounts for microservices with optional AWS IAM integration (IRSA)
- Network policies for defense-in-depth security
- Pod Security Standards enforcement
- Audit-friendly outputs for compliance reporting

## Architecture Context

This module is part of Workhelix's multi-tenant SaaS architecture where each enterprise customer receives:
- Dedicated AWS account (strongest isolation)
- Dedicated EKS cluster within that account
- Multiple namespaces per cluster (if needed for staging/production)

This module configures **one namespace** with all necessary RBAC, service accounts, and policies for a tenant's application workloads.

## Module Structure

```
rbac-configuration/
├── main.tf          # Core RBAC resources
├── variables.tf     # Input variables with validation
├── outputs.tf       # Key identifiers and metadata
├── versions.tf      # Provider version constraints
├── README.md        # This file
└── examples/
    └── basic/       # Example usage
```

## Usage

### Basic Example

```hcl
module "tenant_rbac" {
  source = "./modules/rbac-configuration"

  # Tenant identification
  tenant_name = "acme-corp"
  tenant_id   = "550e8400-e29b-41d4-a716-446655440000"
  environment = "production"
  compliance_tier = "soc2"

  # Namespace configuration
  namespace_name        = "acme-corp-prod"
  pod_security_standard = "restricted"

  # RBAC assignments
  admin_users = [
    "arn:aws:iam::123456789012:user/devops-admin"
  ]
  
  developer_groups = [
    "acme-developers"
  ]

  readonly_users = [
    "arn:aws:iam::123456789012:user/support-viewer"
  ]

  # Resource limits
  enable_resource_quotas       = true
  resource_quota_cpu_request   = "8"
  resource_quota_memory_request = "32Gi"
  resource_quota_pods          = "50"

  # Network policies (requires compatible CNI)
  enable_network_policies = false  # Disabled for AWS VPC CNI
  ingress_namespace       = "ingress-nginx"

  # Common labels
  common_labels = {
    "cost-center" = "engineering"
    "managed-by"  = "terraform"
  }
}
```

### Advanced Example: Custom Service Accounts with IRSA

```hcl
module "tenant_rbac" {
  source = "./modules/rbac-configuration"

  tenant_name = "acme-corp"
  tenant_id   = "550e8400-e29b-41d4-a716-446655440000"
  environment = "production"

  namespace_name = "acme-corp-prod"

  # Add custom service account with AWS IAM role
  additional_service_accounts = {
    s3-uploader = {
      description  = "Service for uploading files to S3"
      iam_role_arn = "arn:aws:iam::123456789012:role/acme-corp-s3-uploader"
    }
    
    ses-mailer = {
      description  = "Service for sending emails via SES"
      iam_role_arn = "arn:aws:iam::123456789012:role/acme-corp-ses-sender"
    }
  }

  admin_users      = ["arn:aws:iam::123456789012:user/devops-admin"]
  developer_groups = ["acme-developers"]
}
```

## Design Decisions

### 1. Account-per-Tenant Isolation Model

**Decision**: Each tenant gets a dedicated AWS account with their own EKS cluster, and this module configures the namespace within that cluster.

**Rationale**:
- **Compliance**: SOC 2 and HIPAA often require tenant data isolation at the infrastructure level. Separate AWS accounts provide the clearest audit trail.
- **Blast Radius**: Security incidents (misconfigured IAM, compromised credentials) cannot affect other tenants.
- **Cost Transparency**: AWS Organizations provides native per-account billing.

**Trade-off**: Higher operational complexity (more API calls, more accounts to manage) vs. stronger security guarantees. For enterprise customers paying >$50K/year, this trade-off is acceptable.

### 2. Four-Tier RBAC Model

**Roles**:
1. **Platform Admin** (optional ClusterRole): Workhelix DevOps team, full cluster access
2. **Namespace Admin**: Tenant administrators, full control within namespace
3. **Developer**: CI/CD and developers, can deploy but not exec into pods or view secrets
4. **Read-Only**: Support staff, can view logs and pod status

**Rationale**: This mirrors typical enterprise org structures. Developers need deployment permissions but should not access production secrets or exec into pods (auditability).

### 3. Service Accounts for Microservices

**Decision**: Create default service accounts for common microservice patterns (api-gateway, auth-service, worker, etc.).

**Rationale**:
- Each microservice runs with its own identity (principle of least privilege).
- IRSA (IAM Roles for Service Accounts) allows fine-grained AWS API access without hardcoded credentials.
- Service accounts are easier to rotate and audit than shared credentials.

**Future Enhancement**: Generate service accounts dynamically based on `deployments` in the namespace (Day 2 automation).

### 4. Resource Quotas

**Decision**: Enable resource quotas by default with conservative limits.

**Rationale**:
- Prevent "noisy neighbor" issues where one tenant exhausts cluster resources.
- Encourage right-sizing of resource requests/limits (cost optimization).
- Quotas are adjustable per tenant based on contract tier (e.g., enterprise customers get higher quotas).

**Default Quotas**:
- 8 CPU requests, 16 CPU limits
- 32 GB memory requests, 64 GB memory limits
- 50 pods, 20 services

### 5. Network Policies (Optional)

**Decision**: Network policies are *opt-in* and disabled by default.

**Rationale**:
- AWS VPC CNI (default for EKS) does not support Kubernetes Network Policies without additional plugins (Calico, Cilium).
- For initial 4-week launch, we rely on AWS Security Groups for network isolation (good enough for account-per-tenant model).
- Network policies add operational complexity (troubleshooting connectivity issues).

**Future Enhancement**: Enable network policies when we migrate to a CNI that supports them (Month 3-4), or use AWS Security Groups for Pods feature.

### 6. No Secrets Management in This Module

**Decision**: This module does NOT create Kubernetes secrets. Secrets are managed separately via External Secrets Operator + AWS Secrets Manager.

**Rationale**:
- Terraform state files are not suitable for storing secrets (even with encryption).
- External Secrets Operator syncs secrets from AWS Secrets Manager to Kubernetes at runtime.
- Secrets rotation is automated via AWS Lambda (no Terraform apply required).

## Security Considerations

### Pod Security Standards

This module enforces `restricted` Pod Security Standard by default, which:
- Denies privileged containers
- Requires non-root user execution
- Disallows host namespace access
- Enforces seccomp profiles

**Override**: Set `pod_security_standard = "baseline"` for legacy applications that require relaxed constraints.

### RBAC Least Privilege

- **No wildcard permissions**: Roles explicitly list allowed resources and verbs.
- **No exec into pods**: Developers cannot `kubectl exec` (security boundary). Platform admins can exec for troubleshooting.
- **No secret access**: Developers cannot read secrets (even namespace admins can, but with audit logging).

### Network Isolation (When Enabled)

- **Default deny ingress**: All inbound traffic blocked unless explicitly allowed.
- **Allow internal namespace**: Pods can communicate within the namespace.
- **Allow ingress controller**: Only the ingress namespace can route traffic in.
- **Allow DNS**: Pods can resolve DNS via kube-dns/CoreDNS.

**Egress**: Not restricted (pods can call external APIs). Future enhancement: Egress filtering via network policies or AWS NAT Gateway allowlists.

### Audit Logging

Kubernetes audit logs (configured at cluster level) capture:
- All RBAC actions (who accessed what)
- Pod exec attempts
- Secret access

Logs are shipped to CloudWatch → S3 (35-day retention) for compliance audits.

## Integration with Other Systems

### CI/CD (GitHub Actions + ArgoCD)

The `argocd-deploy` service account created by this module is bound to the `cicd-deployer` role, which allows:
- Creating/updating Deployments, StatefulSets, Jobs
- Reading ConfigMaps and Secrets (for deployment verification)
- Viewing pod logs (for smoke tests)

**Usage in GitHub Actions**:
```yaml
- name: Deploy to EKS
  run: |
    kubectl config set-credentials argocd-deploy \
      --token=$(cat /path/to/token)
    kubectl apply -f k8s/deployment.yaml
```

### AWS IAM Integration (IRSA)

Service accounts can be annotated with `eks.amazonaws.com/role-arn` to assume AWS IAM roles. This enables:
- S3 access for file uploads (without AWS access keys)
- SES access for email sending
- DynamoDB access for session storage

**Setup** (external to this module):
1. Create IAM role with trust policy for OIDC provider
2. Pass `iam_role_arn` to `additional_service_accounts` variable
3. Kubernetes automatically injects credentials into pod environment

### Monitoring (Prometheus)

A separate monitoring service account (not created by this module) has cluster-wide read access for metrics scraping. This module's namespace is automatically discovered by Prometheus via namespace labels.

## Limitations & Future Enhancements

### Current Limitations

1. **No automatic service account creation**: Service accounts are predefined (api-gateway, auth-service, etc.). If you have a microservice named differently, add it via `additional_service_accounts`.
   
2. **No multi-cluster support**: This module assumes a single EKS cluster. For multi-region DR, run this module in each region's cluster.

3. **No namespace-level network policies for specific services**: Network policies apply to all pods in the namespace. Fine-grained per-service policies require custom configuration.

4. **No automatic IAM role creation**: IRSA roles must be created separately (via AWS IAM module or manually).

### Roadmap (Next 6 Months)

- **Dynamic service account generation**: Parse Deployments in namespace and auto-create service accounts (Day 2 automation).
- **GitOps integration**: Store RBAC config in Git, apply via ArgoCD (not Terraform).
- **Multi-region replication**: Sync RBAC config across DR regions automatically.
- **Fine-grained network policies**: Per-service network policies based on service mesh (Istio/Linkerd) in Month 6.
- **Automated quota adjustment**: Increase quotas automatically based on usage patterns (ML-driven).

## Testing

### Manual Testing

```bash
# Apply module
terraform apply

# Verify namespace created
kubectl get namespace acme-corp-prod

# Verify roles created
kubectl get roles -n acme-corp-prod

# Verify service accounts
kubectl get serviceaccounts -n acme-corp-prod

# Test RBAC (as developer)
kubectl auth can-i create deployments -n acme-corp-prod --as=arn:aws:iam::123456789012:user/developer
# Expected: yes

kubectl auth can-i delete secrets -n acme-corp-prod --as=arn:aws:iam::123456789012:user/developer
# Expected: no

# Verify resource quota
kubectl describe resourcequota -n acme-corp-prod
```

### Automated Testing (Future)

- Terratest for integration testing (create namespace, deploy test pod, verify RBAC)
- KubeLinter for policy validation (no privileged pods allowed)
- OPA (Open Policy Agent) for runtime policy enforcement

## Troubleshooting

### Issue: "User cannot list pods in namespace"

**Symptom**: `kubectl get pods -n acme-corp-prod` returns "Forbidden".

**Solution**:
1. Verify user is in `admin_users`, `developer_users`, or `readonly_users` variable
2. Check RoleBinding exists: `kubectl get rolebindings -n acme-corp-prod`
3. Verify aws-auth ConfigMap maps IAM user to Kubernetes user: `kubectl get configmap aws-auth -n kube-system -o yaml`

### Issue: "Pods cannot assume IAM role (IRSA not working)"

**Symptom**: Pod logs show "Unable to locate credentials".

**Solution**:
1. Verify `iam_role_arn` is set in service account annotations: `kubectl describe sa s3-uploader -n acme-corp-prod`
2. Check IAM role trust policy allows OIDC provider
3. Verify pod is using the correct service account: `kubectl get pod <name> -n acme-corp-prod -o yaml | grep serviceAccountName`

### Issue: "Network policy blocks legitimate traffic"

**Symptom**: Services cannot communicate even though they should be allowed.

**Solution**:
1. Temporarily disable network policies: Set `enable_network_policies = false`, apply
2. Verify connectivity works without policies
3. Add explicit allow rule for the traffic pattern
4. Re-enable policies incrementally

## Contributing

This module follows Workhelix Terraform standards:
- All variables must have descriptions and validation
- Use descriptive resource names with tenant prefix
- Include audit-friendly outputs (compliance_info)
- Tag resources with tenant metadata (labels/annotations)

## License

Internal use only - Workhelix Inc.

## Authors

Workhelix DevOps Team

## Changelog

- **v1.0.0** (Dec 2025): Initial release for multi-tenant EKS architecture
