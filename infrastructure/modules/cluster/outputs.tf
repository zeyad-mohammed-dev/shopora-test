# ==============================================================================
# EKS module outputs (re-exported from the upstream module with stable names)
# ==============================================================================

output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_arn" {
  value = module.eks.cluster_arn
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "cluster_security_group_id" {
  description = "Security group attached to the EKS control plane."
  value       = module.eks.cluster_security_group_id
}

output "node_security_group_id" {
  description = "Security group attached to the EKS worker nodes."
  value       = module.eks.node_security_group_id
}

# IRSA inputs (used by irsa.tf at the root to build trust policies).
output "oidc_provider_arn" {
  description = "ARN of the cluster IAM OIDC provider."
  value       = module.eks.oidc_provider_arn
}

output "oidc_issuer_url" {
  description = "Issuer URL of the cluster OIDC provider (with https://)."
  value       = module.eks.cluster_oidc_issuer_url
}

output "node_role_arn" {
  description = "IAM role ARN of the managed node group."
  value       = module.eks.eks_managed_node_groups["default"].iam_role_arn
}
