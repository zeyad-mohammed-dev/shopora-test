# ==============================================================================
# Shopora on EKS — root composition
#
# Modules:
#   networking  -> VPC, public/private subnets, IGW, NAT, route tables
#   ecr         -> one ECR repo per microservice (immutable tags + scan-on-push)
#   eks         -> EKS cluster + managed node group + IRSA + add-ons
#   s3          -> product-images bucket + public-read policy
#
# The databases (MongoDB, PostgreSQL, Redis) are NOT created here on purpose:
# they run as StatefulSets + PVCs INSIDE EKS (see the Helm chart in M2), so the
# whole shop is self-contained in the cluster and reproducible. This matches the
# project decision: "all DB infra is normal containers with Persistent Volumes".
#
# Cross-cutting IAM (GitHub OIDC for CI, IRSA for the catalog S3 access and for
# the AWS Load Balancer Controller) lives in github-oidc.tf and irsa.tf.
# ==============================================================================

module "networking" {
  source = "./modules/network"

  project_name          = var.project_name
  environment           = var.environment
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  public_subnets_count  = var.public_subnets_count
  private_subnets_count = var.private_subnets_count
  nat_gateway_count     = var.nat_gateway_count
}

module "ecr" {
  source = "./modules/registry"

  project_name = var.project_name
  services     = var.services
}

module "eks" {
  source = "./modules/cluster"

  project_name                         = var.project_name
  environment                          = var.environment
  vpc_id                               = module.networking.vpc_id
  private_subnet_ids                   = module.networking.private_subnet_ids
  cluster_version                      = var.cluster_version
  node_instance_types                  = var.node_instance_types
  desired_size                         = var.desired_size
  min_size                             = var.min_size
  max_size                             = var.max_size
  cluster_endpoint_public_access_cidrs = var.cluster_endpoint_public_access_cidrs

  # IRSA role for the EBS CSI driver (irsa.tf) — wired into the aws-ebs-csi-driver
  # add-on so StatefulSet PVCs can provision gp3 volumes.
  ebs_csi_role_arn = aws_iam_role.ebs_csi.arn

  # Who may run kubectl (cluster-admin access entries). Set in terraform.tfvars.
  admin_principal_arns = var.cluster_admin_arns
}

module "s3" {
  source = "./modules/storage"

  project_name = var.project_name
  environment  = var.environment
}
