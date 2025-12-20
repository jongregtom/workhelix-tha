# ==============================================================================
# Input Variables - Workhelix RBAC Module
# ==============================================================================

# ------------------------------------------------------------------------------
# Tenant Configuration
# ------------------------------------------------------------------------------

variable "tenant_name" {
  description = "Unique tenant identifier (used in labels and resource naming)"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.tenant_name))
    error_message = "Tenant name must be lowercase alphanumeric with hyphens only."
  }
}

variable "tenant_id" {
  description = "Internal tenant UUID for tracking and billing purposes"
  type        = string
}

variable "environment" {
  description = "Environment name (production, staging, development)"
  type        = string
  default     = "production"

  validation {
    condition     = contains(["production", "staging", "development"], var.environment)
    error_message = "Environment must be one of: production, staging, development."
  }
}

variable "compliance_tier" {
  description = "Compliance tier for the tenant (soc2, hipaa, standard)"
  type        = string
  default     = "soc2"

  validation {
    condition     = contains(["soc2", "hipaa", "standard"], var.compliance_tier)
    error_message = "Compliance tier must be one of: soc2, hipaa, standard."
  }
}

# ------------------------------------------------------------------------------
# Namespace Configuration
# ------------------------------------------------------------------------------

variable "namespace_name" {
  description = "Kubernetes namespace name for the tenant workloads"
  type        = string
  default     = null

  validation {
    condition     = var.namespace_name == null || can(regex("^[a-z0-9-]+$", var.namespace_name))
    error_message = "Namespace name must be lowercase alphanumeric with hyphens only."
  }
}

variable "pod_security_standard" {
  description = "Pod Security Standard to enforce (privileged, baseline, restricted)"
  type        = string
  default     = "restricted"

  validation {
    condition     = contains(["privileged", "baseline", "restricted"], var.pod_security_standard)
    error_message = "Pod security standard must be one of: privileged, baseline, restricted."
  }
}

variable "common_labels" {
  description = "Common labels to apply to all Kubernetes resources"
  type        = map(string)
  default     = {}
}

# ------------------------------------------------------------------------------
# Service Account Configuration
# ------------------------------------------------------------------------------

variable "additional_service_accounts" {
  description = <<-EOT
    Additional service accounts to create beyond the defaults.
    Map key is the service account name, value is an object with:
    - description: Human-readable description
    - iam_role_arn: (Optional) AWS IAM role ARN for IRSA
  EOT
  type = map(object({
    description  = string
    iam_role_arn = optional(string)
  }))
  default = {}

  validation {
    condition = alltrue([
      for sa_name, sa_config in var.additional_service_accounts :
      can(regex("^[a-z0-9-]+$", sa_name))
    ])
    error_message = "Service account names must be lowercase alphanumeric with hyphens only."
  }
}

# ------------------------------------------------------------------------------
# RBAC User/Group Assignments
# ------------------------------------------------------------------------------

variable "admin_users" {
  description = <<-EOT
    List of AWS IAM user ARNs to grant namespace admin permissions.
    Format: arn:aws:iam::123456789012:user/username
    Admins have full control within the namespace (create, update, delete, exec).
  EOT
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for user in var.admin_users :
      can(regex("^arn:aws:iam::[0-9]+:(user|assumed-role)/.+$", user))
    ])
    error_message = "Admin users must be valid AWS IAM ARNs."
  }
}

variable "admin_groups" {
  description = <<-EOT
    List of AWS IAM group names to grant namespace admin permissions.
    Groups are mapped to Kubernetes groups via aws-auth ConfigMap.
  EOT
  type        = list(string)
  default     = []
}

variable "developer_users" {
  description = <<-EOT
    List of AWS IAM user ARNs to grant developer permissions.
    Developers have read access + ability to update deployments (no exec, no secrets).
  EOT
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for user in var.developer_users :
      can(regex("^arn:aws:iam::[0-9]+:(user|assumed-role)/.+$", user))
    ])
    error_message = "Developer users must be valid AWS IAM ARNs."
  }
}

variable "developer_groups" {
  description = "List of AWS IAM group names to grant developer permissions"
  type        = list(string)
  default     = []
}

variable "readonly_users" {
  description = <<-EOT
    List of AWS IAM user ARNs to grant read-only permissions.
    Read-only users can view pods, logs, and basic resources.
  EOT
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for user in var.readonly_users :
      can(regex("^arn:aws:iam::[0-9]+:(user|assumed-role)/.+$", user))
    ])
    error_message = "Read-only users must be valid AWS IAM ARNs."
  }
}

variable "readonly_groups" {
  description = "List of AWS IAM group names to grant read-only permissions"
  type        = list(string)
  default     = []
}

# ------------------------------------------------------------------------------
# Cluster-Level RBAC (Optional)
# ------------------------------------------------------------------------------

variable "create_platform_admin_role" {
  description = <<-EOT
    Create a ClusterRole for platform administrators (Workhelix DevOps).
    This role grants full cluster access and should be bound externally via ClusterRoleBinding.
  EOT
  type        = bool
  default     = false
}

# ------------------------------------------------------------------------------
# Resource Quotas
# ------------------------------------------------------------------------------

variable "enable_resource_quotas" {
  description = "Enable resource quotas to limit tenant resource consumption"
  type        = bool
  default     = true
}

variable "resource_quota_cpu_request" {
  description = "Total CPU requests allowed in the namespace (e.g., '10' for 10 cores)"
  type        = string
  default     = "8"
}

variable "resource_quota_memory_request" {
  description = "Total memory requests allowed in the namespace (e.g., '32Gi')"
  type        = string
  default     = "32Gi"
}

variable "resource_quota_cpu_limit" {
  description = "Total CPU limits allowed in the namespace"
  type        = string
  default     = "16"
}

variable "resource_quota_memory_limit" {
  description = "Total memory limits allowed in the namespace"
  type        = string
  default     = "64Gi"
}

variable "resource_quota_pods" {
  description = "Maximum number of pods allowed in the namespace"
  type        = string
  default     = "50"
}

variable "resource_quota_services" {
  description = "Maximum number of services allowed in the namespace"
  type        = string
  default     = "20"
}

# ------------------------------------------------------------------------------
# Network Policies
# ------------------------------------------------------------------------------

variable "enable_network_policies" {
  description = <<-EOT
    Enable Kubernetes Network Policies for namespace isolation.
    Requires a CNI plugin that supports NetworkPolicy (e.g., Calico, Cilium).
    Note: AWS VPC CNI does not support NetworkPolicy by default.
  EOT
  type        = bool
  default     = false
}

variable "ingress_namespace" {
  description = "Namespace where the ingress controller is deployed (for network policy)"
  type        = string
  default     = "ingress-nginx"
}
