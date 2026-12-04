# ==============================================================================
# EKS MODULE (wraps terraform-aws-modules/eks/aws)
#
# We use the official AWS module for the cluster itself (it is verbose to write
# by hand and the module is the supported, battle-tested path). Everything else
# in this project (networking, ECR, S3, IAM) is hand-written so the committee
# can read every resource.
#
# What this creates:
#   - an EKS control plane (k8s 1.36) with public + private API access
#   - the IAM OIDC provider for the cluster (enables IRSA)
#   - managed add-ons: vpc-cni, kube-proxy, coredns, aws-ebs-csi-driver
#   - one managed node group (m7i-flex.large x desired 2, autoscale 1..2)
#   - the node IAM role (auto-attached: EKS worker node, ECR readonly, CNI)
# ==============================================================================

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.0"

  cluster_name    = "${var.project_name}-${var.environment}"
  cluster_version = var.cluster_version

  # API server: public (so kubectl/GitHub runner can reach it) + private.
  cluster_endpoint_public_access       = true
  cluster_endpoint_private_access      = true
  cluster_endpoint_public_access_cidrs = var.cluster_endpoint_public_access_cidrs

  # Networking: nodes live in private subnets.
  vpc_id                   = var.vpc_id
  subnet_ids               = var.private_subnet_ids
  control_plane_subnet_ids = var.private_subnet_ids

  # Cluster admins are listed EXPLICITLY (EKS access entries). We do not use
  # enable_cluster_creator_admin_permissions: it ties admin rights to whoever runs
  # `terraform apply`, so applying once from a laptop and once from the pipeline
  # would swap the admin entry (or collide with another entry for the same role).
  enable_cluster_creator_admin_permissions = false

  access_entries = {
    for idx, arn in var.admin_principal_arns : "admin-${idx}" => {
      principal_arn = arn
      policy_associations = {
        admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }

  # Manage the core add-ons through EKS (not self-managed).
  bootstrap_self_managed_addons = false

  cluster_addons = {
    vpc-cni = {
      most_recent    = true
      before_compute = true # vpc-cni must be ready before nodes join
      preserve       = true
    }
    kube-proxy = {
      most_recent = true
      preserve    = true
    }
    coredns = {
      most_recent = true
      preserve    = true
    }
    # EBS CSI driver — REQUIRED so StatefulSet PVCs (Mongo/Postgres/Redis + Grafana)
    # can provision gp3 volumes. Without it every PVC stays Pending. The IRSA role
    # (AmazonEBSCSIDriverPolicy) is created in root irsa.tf -> aws_iam_role.ebs_csi.
    aws-ebs-csi-driver = {
      most_recent              = true
      preserve                 = true
      service_account_role_arn = var.ebs_csi_role_arn
    }
  }

  # Managed EC2 worker nodes.
  eks_managed_node_groups = {
    default = {
      name            = "${var.project_name}-${var.environment}"
      use_name_prefix = false

      ami_type       = "AL2023_x86_64_STANDARD"
      instance_types = var.node_instance_types
      capacity_type  = "ON_DEMAND"

      subnet_ids = var.private_subnet_ids

      min_size     = var.min_size
      max_size     = var.max_size
      desired_size = var.desired_size

      update_config = {
        max_unavailable_percentage = 33
      }

      labels = {
        role        = "general"
        environment = var.environment
      }
    }
  }

  tags = {
    Project     = var.project_name
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}
