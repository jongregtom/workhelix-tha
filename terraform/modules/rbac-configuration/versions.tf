# ==============================================================================
# Provider Version Constraints - Workhelix RBAC Module
# ==============================================================================

terraform {
  required_version = ">= 1.6.0"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.25"
    }
  }
}

# Note: The Kubernetes provider configuration is expected to be passed
# from the root module. This module does NOT configure the provider itself.
#
# Example root module configuration:
#
# provider "kubernetes" {
#   host                   = data.aws_eks_cluster.cluster.endpoint
#   cluster_ca_certificate = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
#   token                  = data.aws_eks_cluster_auth.cluster.token
# }
