# ==============================================================================
# Workhelix EKS RBAC Configuration Module
# ==============================================================================
# Purpose: Configure Kubernetes RBAC for multi-tenant EKS clusters
# Scope: Per-tenant namespace isolation with role-based access control
# ==============================================================================

terraform {
  required_version = ">= 1.6"
}

# ------------------------------------------------------------------------------
# Local Variables
# ------------------------------------------------------------------------------

locals {
  # Standard labels applied to all Kubernetes resources
  common_labels = merge(
    var.common_labels,
    {
      "app.kubernetes.io/managed-by" = "terraform"
      "workhelix.com/tenant"         = var.tenant_name
      "workhelix.com/environment"    = var.environment
    }
  )

  # Service accounts to create for each namespace
  # These map to common microservice patterns in our architecture
  default_service_accounts = {
    api-gateway    = { description = "API Gateway service account with ingress permissions" }
    auth-service   = { description = "Authentication service with secret access" }
    backend-api    = { description = "Backend API services" }
    worker         = { description = "Background job workers" }
    frontend       = { description = "Frontend application" }
    argocd-deploy  = { description = "CI/CD deployment service account" }
  }

  # Merge user-provided service accounts with defaults
  service_accounts = merge(local.default_service_accounts, var.additional_service_accounts)
}

# ------------------------------------------------------------------------------
# Application Namespace
# ------------------------------------------------------------------------------

resource "kubernetes_namespace" "tenant" {
  metadata {
    name = var.namespace_name
    labels = merge(
      local.common_labels,
      {
        "pod-security.kubernetes.io/enforce" = var.pod_security_standard
        "pod-security.kubernetes.io/audit"   = "restricted"
        "pod-security.kubernetes.io/warn"    = "restricted"
      }
    )
    annotations = {
      "workhelix.com/tenant-id"       = var.tenant_id
      "workhelix.com/compliance-tier" = var.compliance_tier
      "workhelix.com/created-by"      = "terraform"
    }
  }
}

# ------------------------------------------------------------------------------
# Service Accounts
# ------------------------------------------------------------------------------

# Create service accounts for microservices
resource "kubernetes_service_account" "microservice" {
  for_each = local.service_accounts

  metadata {
    name      = each.key
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
    annotations = merge(
      {
        "workhelix.com/description" = each.value.description
      },
      # IRSA annotation for AWS IAM integration (if ARN provided)
      lookup(each.value, "iam_role_arn", null) != null ? {
        "eks.amazonaws.com/role-arn" = each.value.iam_role_arn
      } : {}
    )
  }

  # Automatically mount service account token
  automount_service_account_token = true
}

# ------------------------------------------------------------------------------
# ClusterRole: Platform Admin (cluster-wide, bound externally)
# ------------------------------------------------------------------------------

resource "kubernetes_cluster_role" "platform_admin" {
  count = var.create_platform_admin_role ? 1 : 0

  metadata {
    name   = "workhelix-platform-admin"
    labels = local.common_labels
  }

  # Full cluster access for DevOps engineers
  rule {
    api_groups = ["*"]
    resources  = ["*"]
    verbs      = ["*"]
  }

  rule {
    non_resource_urls = ["*"]
    verbs             = ["*"]
  }
}

# ------------------------------------------------------------------------------
# Role: Namespace Admin (full control within namespace)
# ------------------------------------------------------------------------------

resource "kubernetes_role" "namespace_admin" {
  metadata {
    name      = "${var.namespace_name}-admin"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  # Full control over application resources in namespace
  rule {
    api_groups = [
      "",
      "apps",
      "batch",
      "autoscaling",
      "networking.k8s.io",
      "policy"
    ]
    resources = [
      "pods",
      "pods/log",
      "pods/exec",
      "services",
      "deployments",
      "replicasets",
      "statefulsets",
      "daemonsets",
      "jobs",
      "cronjobs",
      "configmaps",
      "secrets",
      "persistentvolumeclaims",
      "ingresses",
      "networkpolicies",
      "horizontalpodautoscalers",
      "poddisruptionbudgets"
    ]
    verbs = ["*"]
  }

  # View-only access to resource quotas and limit ranges
  rule {
    api_groups = [""]
    resources  = ["resourcequotas", "limitranges"]
    verbs      = ["get", "list"]
  }
}

# ------------------------------------------------------------------------------
# Role: Developer (read-only + deploy)
# ------------------------------------------------------------------------------

resource "kubernetes_role" "developer" {
  metadata {
    name      = "${var.namespace_name}-developer"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  # Read access to most resources
  rule {
    api_groups = ["", "apps", "batch", "autoscaling", "networking.k8s.io"]
    resources = [
      "pods",
      "pods/log",
      "services",
      "deployments",
      "replicasets",
      "statefulsets",
      "jobs",
      "cronjobs",
      "configmaps",
      "ingresses",
      "horizontalpodautoscalers"
    ]
    verbs = ["get", "list", "watch"]
  }

  # Limited write access for deployments (for CI/CD)
  rule {
    api_groups = ["apps"]
    resources  = ["deployments", "deployments/scale"]
    verbs      = ["get", "list", "watch", "update", "patch"]
  }

  # NO access to secrets (security boundary)
  # NO exec into pods (security boundary)
}

# ------------------------------------------------------------------------------
# Role: Read-Only (view logs and pod status)
# ------------------------------------------------------------------------------

resource "kubernetes_role" "readonly" {
  metadata {
    name      = "${var.namespace_name}-readonly"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  # View pods and logs only
  rule {
    api_groups = [""]
    resources  = ["pods", "pods/log", "services", "configmaps"]
    verbs      = ["get", "list", "watch"]
  }

  rule {
    api_groups = ["apps"]
    resources  = ["deployments", "replicasets"]
    verbs      = ["get", "list", "watch"]
  }
}

# ------------------------------------------------------------------------------
# Role: CI/CD Deployer (automated deployments)
# ------------------------------------------------------------------------------

resource "kubernetes_role" "cicd_deployer" {
  metadata {
    name      = "${var.namespace_name}-cicd-deployer"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  # Write access to application resources (no secrets)
  rule {
    api_groups = ["apps"]
    resources  = ["deployments", "replicasets", "statefulsets"]
    verbs      = ["get", "list", "watch", "create", "update", "patch", "delete"]
  }

  rule {
    api_groups = [""]
    resources  = ["services", "configmaps"]
    verbs      = ["get", "list", "watch", "create", "update", "patch"]
  }

  rule {
    api_groups = ["batch"]
    resources  = ["jobs", "cronjobs"]
    verbs      = ["get", "list", "watch", "create", "update", "patch", "delete"]
  }

  # Read-only access to pods (for deployment verification)
  rule {
    api_groups = [""]
    resources  = ["pods", "pods/log"]
    verbs      = ["get", "list", "watch"]
  }
}

# ------------------------------------------------------------------------------
# RoleBindings: Bind IAM Users/Groups to Kubernetes Roles
# ------------------------------------------------------------------------------

# Namespace Admin RoleBinding
resource "kubernetes_role_binding" "namespace_admin" {
  count = length(var.admin_users) > 0 || length(var.admin_groups) > 0 ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-admin-binding"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role.namespace_admin.metadata[0].name
  }

  # Bind IAM users
  dynamic "subject" {
    for_each = var.admin_users
    content {
      kind      = "User"
      name      = subject.value
      api_group = "rbac.authorization.k8s.io"
    }
  }

  # Bind IAM groups
  dynamic "subject" {
    for_each = var.admin_groups
    content {
      kind      = "Group"
      name      = subject.value
      api_group = "rbac.authorization.k8s.io"
    }
  }
}

# Developer RoleBinding
resource "kubernetes_role_binding" "developer" {
  count = length(var.developer_users) > 0 || length(var.developer_groups) > 0 ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-developer-binding"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role.developer.metadata[0].name
  }

  dynamic "subject" {
    for_each = var.developer_users
    content {
      kind      = "User"
      name      = subject.value
      api_group = "rbac.authorization.k8s.io"
    }
  }

  dynamic "subject" {
    for_each = var.developer_groups
    content {
      kind      = "Group"
      name      = subject.value
      api_group = "rbac.authorization.k8s.io"
    }
  }
}

# Read-Only RoleBinding
resource "kubernetes_role_binding" "readonly" {
  count = length(var.readonly_users) > 0 || length(var.readonly_groups) > 0 ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-readonly-binding"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role.readonly.metadata[0].name
  }

  dynamic "subject" {
    for_each = var.readonly_users
    content {
      kind      = "User"
      name      = subject.value
      api_group = "rbac.authorization.k8s.io"
    }
  }

  dynamic "subject" {
    for_each = var.readonly_groups
    content {
      kind      = "Group"
      name      = subject.value
      api_group = "rbac.authorization.k8s.io"
    }
  }
}

# CI/CD Deployer RoleBinding (bound to service account)
resource "kubernetes_role_binding" "cicd_deployer" {
  metadata {
    name      = "${var.namespace_name}-cicd-deployer-binding"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role.cicd_deployer.metadata[0].name
  }

  # Bind to argocd-deploy service account
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.microservice["argocd-deploy"].metadata[0].name
    namespace = kubernetes_namespace.tenant.metadata[0].name
  }
}

# ------------------------------------------------------------------------------
# Resource Quotas (prevent resource exhaustion)
# ------------------------------------------------------------------------------

resource "kubernetes_resource_quota" "tenant" {
  count = var.enable_resource_quotas ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-quota"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  spec {
    hard = {
      "requests.cpu"    = var.resource_quota_cpu_request
      "requests.memory" = var.resource_quota_memory_request
      "limits.cpu"      = var.resource_quota_cpu_limit
      "limits.memory"   = var.resource_quota_memory_limit
      "pods"            = var.resource_quota_pods
      "services"        = var.resource_quota_services
    }
  }
}

# ------------------------------------------------------------------------------
# Network Policy (Default Deny + Explicit Allows)
# ------------------------------------------------------------------------------

# Default deny all ingress (security baseline)
resource "kubernetes_network_policy" "default_deny_ingress" {
  count = var.enable_network_policies ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-default-deny-ingress"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  spec {
    pod_selector {}
    policy_types = ["Ingress"]
  }
}

# Allow ingress from ingress controller
resource "kubernetes_network_policy" "allow_ingress_controller" {
  count = var.enable_network_policies ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-allow-ingress"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  spec {
    pod_selector {
      match_labels = {
        "workhelix.com/ingress-access" = "true"
      }
    }

    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = var.ingress_namespace
          }
        }
      }
    }

    policy_types = ["Ingress"]
  }
}

# Allow internal namespace communication
resource "kubernetes_network_policy" "allow_namespace_internal" {
  count = var.enable_network_policies ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-allow-internal"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  spec {
    pod_selector {}

    ingress {
      from {
        pod_selector {}
      }
    }

    policy_types = ["Ingress"]
  }
}

# Allow DNS resolution (kube-dns/CoreDNS)
resource "kubernetes_network_policy" "allow_dns" {
  count = var.enable_network_policies ? 1 : 0

  metadata {
    name      = "${var.namespace_name}-allow-dns"
    namespace = kubernetes_namespace.tenant.metadata[0].name
    labels    = local.common_labels
  }

  spec {
    pod_selector {}

    egress {
      to {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "kube-system"
          }
        }
        pod_selector {
          match_labels = {
            "k8s-app" = "kube-dns"
          }
        }
      }

      ports {
        protocol = "UDP"
        port     = "53"
      }
    }

    policy_types = ["Egress"]
  }
}
