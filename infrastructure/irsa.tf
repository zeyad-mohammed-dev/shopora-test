# ==============================================================================
# IRSA — IAM Roles for Service Accounts inside EKS
# ==============================================================================
# These roles are assumed by Kubernetes pods whose ServiceAccount is annotated
# with the role ARN. The EKS OIDC webhook injects short-lived, scoped credentials
# into the pod — this is the supported, least-privilege way to give a pod AWS
# permissions (much better than attaching permissions to the whole node role).
#
#   catalog_s3     -> productcatalogservice reads/writes product images in S3
#                    (the service uses the AWS SDK default credential chain, so
#                    IRSA works with zero code change — just annotate the SA)
#   alb_controller -> AWS Load Balancer Controller creates ALBs on our behalf
#                    (installed via Helm in M2; this role is ready for it)
#   ebs_csi        -> EBS CSI driver provisions gp3 volumes for StatefulSet PVCs
#                    (Mongo/Postgres/Redis + Grafana); wired to the EKS add-on
# ==============================================================================

locals {
  # IRSA trust condition keys use the issuer URL WITHOUT the https:// prefix.
  oidc_issuer_no_https = replace(module.eks.oidc_issuer_url, "https://", "")
}

# ----------------------------------------------------------------- catalog_s3 -
resource "aws_iam_role" "catalog_s3" {
  name = "${var.project_name}-catalog-s3"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = module.eks.oidc_provider_arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.oidc_issuer_no_https}:aud" = "sts.amazonaws.com"
          "${local.oidc_issuer_no_https}:sub" = "system:serviceaccount:shopora:productcatalogservice"
        }
      }
    }]
  })

  tags = { Name = "${var.project_name}-catalog-s3" }
}

resource "aws_iam_role_policy" "catalog_s3" {
  name = "s3-images"
  role = aws_iam_role.catalog_s3.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = module.s3.bucket_arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${module.s3.bucket_arn}/*"
      },
    ]
  })
}

# ------------------------------------------------------------- alb_controller -
resource "aws_iam_role" "alb_controller" {
  name = "${var.project_name}-alb-controller"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = module.eks.oidc_provider_arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.oidc_issuer_no_https}:aud" = "sts.amazonaws.com"
          "${local.oidc_issuer_no_https}:sub" = "system:serviceaccount:kube-system:aws-load-balancer-controller"
        }
      }
    }]
  })

  tags = { Name = "${var.project_name}-alb-controller" }
}

# The official AWS Load Balancer Controller policy, fetched verbatim from
# kubernetes-sigs/aws-load-balancer-controller (docs/install/iam_policy.json) and
# kept as a file so it stays byte-identical to upstream and trivially diffable.
# The earlier inline copy was MISSING the ec2 write actions the controller needs
# to build the ALB's security group (ec2:CreateSecurityGroup, ec2:CreateTags,
# ec2:AuthorizeSecurityGroupIngress, ...), so ALB creation silently failed.
resource "aws_iam_policy" "alb_controller" {
  name        = "${var.project_name}-alb-controller"
  description = "Permissions for the AWS Load Balancer Controller (IRSA). Verbatim from kubernetes-sigs/aws-load-balancer-controller."

  policy = file("${path.module}/iam_alb_controller.json")
}

resource "aws_iam_role_policy_attachment" "alb_controller" {
  role       = aws_iam_role.alb_controller.id
  policy_arn = aws_iam_policy.alb_controller.arn
}

# -------------------------------------------------------------------- ebs_csi -
# IRSA role for the aws-ebs-csi-driver EKS add-on (cluster_addons in
# modules/cluster/main.tf). The add-on runs the ebs-csi-controller pods under the
# kube-system:ebs-csi-controller-sa ServiceAccount; this role is annotated onto
# that SA so the controller can call EC2 to create/attach/delete gp3 volumes for
# every StatefulSet PVC (Mongo, Postgres, Redis) and the Grafana PVC.
resource "aws_iam_role" "ebs_csi" {
  name = "${var.project_name}-ebs-csi"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = module.eks.oidc_provider_arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.oidc_issuer_no_https}:aud" = "sts.amazonaws.com"
          "${local.oidc_issuer_no_https}:sub" = "system:serviceaccount:kube-system:ebs-csi-controller-sa"
        }
      }
    }]
  })

  tags = { Name = "${var.project_name}-ebs-csi" }
}

# AWS-managed policy — exactly what the EBS CSI driver needs (describe/create/
# attach/delete volumes & snapshots). No need to hand-write it.
resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.ebs_csi.id
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}
