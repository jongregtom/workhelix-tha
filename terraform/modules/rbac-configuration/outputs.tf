# ==============================================================================
# Output Values - Workhelix RBAC Module
# ==============================================================================

# ------------------------------------------------------------------------------
# Namespace Outputs
# ------------------------------------------------------------------------------

output "namespace_name" {
  description = "The name of the created Kubernetes namespace"
  value       = kubernetes_namespace.tenant.metadata[0].name
}

output "namespace_uid" {
  description = "The UID of the created namespace (for tracking and auditing)"
  value       = kubernetes_namespace.tenant.metadata[0].uid
}

output "namespace_labels" {
  description = "All labels applied to the namespace"
  value       = kubernetes_namespace.tenant.metadata[0].labels
}

# ------------------------------------------------------------------------------
# Service Account Outputs
# ------------------------------------------------------------------------------

output "service_accounts" {
  description = "Map of service account names to their full metadata"
  value = {
    for sa_name, sa in kubernetes_service_account.microservice :
    sa_name => {
      name      = sa.metadata[0].name
      namespace = sa.metadata[0].namespace
      uid       = sa.metadata[0].uid
      annotations = sa.metadata[0].annotations
    }
  }
}

output "service_account_names" {
  description = "List of all service account names created"
  value       = [for sa in kubernetes_service_account.microservice : sa.metadata[0].name]
}

output "argocd_deploy_service_account" {
  description = "Name of the CI/CD deployment service account (for use in GitOps workflows)"
  value       = kubernetes_service_account.microservice["argocd-deploy"].metadata[0].name
}

# ------------------------------------------------------------------------------
# RBAC Role Outputs
# ------------------------------------------------------------------------------

output "roles" {
  description = "Map of role names to their metadata (for audit and documentation)"
  value = {
    admin     = kubernetes_role.namespace_admin.metadata[0].name
    developer = kubernetes_role.developer.metadata[0].name
    readonly  = kubernetes_role.readonly.metadata[0].name
    cicd      = kubernetes_role.cicd_deployer.metadata[0].name
  }
}

output "role_bindings" {
  description = "Map of role binding names (for verification)"
  value = {
    admin     = length(kubernetes_role_binding.namespace_admin) > 0 ? kubernetes_role_binding.namespace_admin[0].metadata[0].name : null
    developer = length(kubernetes_role_binding.developer) > 0 ? kubernetes_role_binding.developer[0].metadata[0].name : null
    readonly  = length(kubernetes_role_binding.readonly) > 0 ? kubernetes_role_binding.readonly[0].metadata[0].name : null
    cicd      = kubernetes_role_binding.cicd_deployer.metadata[0].name
  }
}

# ------------------------------------------------------------------------------
# Resource Quota Outputs
# ------------------------------------------------------------------------------

output "resource_quota" {
  description = "Resource quota limits applied to the namespace (null if disabled)"
  value = var.enable_resource_quotas ? {
    cpu_request    = var.resource_quota_cpu_request
    memory_request = var.resource_quota_memory_request
    cpu_limit      = var.resource_quota_cpu_limit
    memory_limit   = var.resource_quota_memory_limit
    max_pods       = var.resource_quota_pods
    max_services   = var.resource_quota_services
  } : null
}

# ------------------------------------------------------------------------------
# Network Policy Outputs
# ------------------------------------------------------------------------------

output "network_policies_enabled" {
  description = "Whether network policies are enabled for this namespace"
  value       = var.enable_network_policies
}

output "network_policy_names" {
  description = "List of network policy names created (empty if disabled)"
  value = var.enable_network_policies ? [
    kubernetes_network_policy.default_deny_ingress[0].metadata[0].name,
    kubernetes_network_policy.allow_ingress_controller[0].metadata[0].name,
    kubernetes_network_policy.allow_namespace_internal[0].metadata[0].name,
    kubernetes_network_policy.allow_dns[0].metadata[0].name
  ] : []
}

# ------------------------------------------------------------------------------
# Audit & Compliance Outputs
# ------------------------------------------------------------------------------

output "compliance_info" {
  description = "Compliance and security configuration summary (for audit reports)"
  value = {
    tenant_name           = var.tenant_name
    tenant_id             = var.tenant_id
    compliance_tier       = var.compliance_tier
    pod_security_standard = var.pod_security_standard
    resource_quotas       = var.enable_resource_quotas
    network_policies      = var.enable_network_policies
    admin_count           = length(var.admin_users) + length(var.admin_groups)
    developer_count       = length(var.developer_users) + length(var.developer_groups)
    readonly_count        = length(var.readonly_users) + length(var.readonly_groups)
  }
}

# ------------------------------------------------------------------------------
# Integration Outputs (for downstream modules)
# ------------------------------------------------------------------------------

output "namespace_for_deployments" {
  description = "Namespace name to use in deployment manifests (convenience output)"
  value       = kubernetes_namespace.tenant.metadata[0].name
}

output "cicd_service_account_full_name" {
  description = "Fully qualified service account name for CI/CD (namespace/name)"
  value       = "${kubernetes_namespace.tenant.metadata[0].name}/${kubernetes_service_account.microservice["argocd-deploy"].metadata[0].name}"
}
