# ==============================================================================
# Root outputs
# ==============================================================================

output "vpc_id" {
  description = "ID of the VPC."
  value       = module.networking.vpc_id
}

output "public_subnet_ids" {
  description = "Public subnet IDs (ALBs live here)."
  value       = module.networking.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs (EKS nodes + in-cluster DBs live here)."
  value       = module.networking.private_subnet_ids
}

output "ecr_repository_urls" {
  description = "ECR repository URL per service. Use this registry prefix in the Helm chart values."
  value       = module.ecr.repository_urls
}

output "eks_cluster_name" {
  description = "Name of the EKS cluster."
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "Endpoint of the EKS API server."
  value       = module.eks.cluster_endpoint
}

output "eks_oidc_provider_arn" {
  description = "ARN of the EKS IAM OIDC provider. Used to build IRSA trust policies."
  value       = module.eks.oidc_provider_arn
}

output "eks_oidc_issuer_url" {
  description = "Issuer URL of the EKS OIDC provider."
  value       = module.eks.oidc_issuer_url
}

output "eks_node_role_arn" {
  description = "IAM role ARN of the EKS managed node group."
  value       = module.eks.node_role_arn
}

output "images_bucket_name" {
  description = "Name of the S3 bucket that holds product / category images."
  value       = module.s3.bucket_id
}

output "images_bucket_arn" {
  description = "ARN of the product-images S3 bucket."
  value       = module.s3.bucket_arn
}

output "catalog_s3_role_arn" {
  description = "IAM role the productcatalogservice pod assumes (via IRSA) to read/write product images."
  value       = aws_iam_role.catalog_s3.arn
}

output "alb_controller_role_arn" {
  description = "IAM role for the AWS Load Balancer Controller (IRSA). Used by the Helm install in M2."
  value       = aws_iam_role.alb_controller.arn
}

output "github_ecr_role_arn" {
  description = "IAM role the release pipeline assumes via OIDC to push images to ECR (GitHub variable AWS_ROLE_ARN)."
  value       = aws_iam_role.github_ecr.arn
}

output "github_terraform_role_arn" {
  description = "IAM role the infrastructure pipeline assumes via OIDC to run Terraform (GitHub variable AWS_TF_ROLE_ARN)."
  value       = aws_iam_role.github_terraform.arn
}

output "ebs_csi_role_arn" {
  description = "IAM role (IRSA) of the EBS CSI driver add-on."
  value       = aws_iam_role.ebs_csi.arn
}

output "aws_region" {
  description = "Region of the deployment (read by runbooks/cluster-bootstrap.sh and pre-destroy.sh)."
  value       = var.aws_region
}

output "configure_kubectl" {
  description = "Run this to point kubectl at the new cluster."
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}
