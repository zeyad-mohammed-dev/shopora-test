# ==============================================================================
# Root variables
# ==============================================================================

variable "aws_region" {
  type        = string
  description = "AWS region for all resources."
  default     = "us-east-1"
}

variable "project_name" {
  type        = string
  description = "Lowercase prefix used to name and tag every resource (e.g. shopora)."
  default     = "shopora"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.project_name))
    error_message = "project_name must be lowercase, start with a letter, 2-21 chars, only [a-z0-9-]."
  }
}

variable "environment" {
  type        = string
  description = "Environment name (dev / staging / prod)."
  default     = "dev"
}

variable "vpc_cidr" {
  type        = string
  description = "CIDR block for the VPC."
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  type        = list(string)
  description = "AZs to spread subnets across (3 recommended for EKS spread)."
  default     = ["us-east-1a", "us-east-1b", "us-east-1c"]
}

variable "public_subnets_count" {
  type        = number
  description = "Number of public subnets (ALBs / NAT live here)."
  default     = 3
}

variable "private_subnets_count" {
  type        = number
  description = "Number of private subnets (EKS nodes and the in-cluster DBs live here)."
  default     = 3
}

variable "nat_gateway_count" {
  type        = number
  description = "Number of NAT Gateways. 1 = single-NAT (dev, cheaper); set to 3 for one-per-AZ HA."
  default     = 1

  validation {
    condition     = var.nat_gateway_count > 0 && var.nat_gateway_count <= var.public_subnets_count
    error_message = "nat_gateway_count must be between 1 and public_subnets_count."
  }
}

variable "cluster_version" {
  type        = string
  description = "Kubernetes version for the EKS cluster. Use a standard-supported version (1.36/1.37 as of 2026-12); 1.30 is past end of extended support."
  default     = "1.36"
}

variable "node_instance_types" {
  type        = list(string)
  description = "EC2 instance types for the EKS managed node group (must be Free-tier eligible on a Free plan account; see runbooks/preflight-free-tier.sh)."
  # 2 x m7i-flex.large (2 vCPU / 8 GiB each = 16 GiB total) runs the 13 services,
  # the 3 in-cluster databases, ArgoCD and the monitoring stack. m7i-flex.large is
  # Free-tier eligible and gives 29 pods per node. Do NOT use the small ones: a node
  # only holds a limited number of pods (the pod IPs come from the node's network
  # interfaces): t3.small / t8i.small = 11, *.micro = 4, t3.medium = 17.
  default = ["m7i-flex.large"]

  validation {
    condition     = !anytrue([for t in var.node_instance_types : can(regex("\\.(nano|micro|small|medium)$", t))])
    error_message = "These instance types hold too few pods per node (4-17) for Shopora (about 40-50 pods). Use a *.large or bigger type, e.g. m7i-flex.large."
  }
}

variable "desired_size" {
  type        = number
  description = "Desired number of worker nodes."
  default     = 2
}

variable "min_size" {
  type        = number
  description = "Minimum number of worker nodes."
  default     = 1
}

variable "max_size" {
  type        = number
  description = "Maximum number of worker nodes. 2 on purpose: a new AWS account usually allows only 5 vCPUs of Standard instances, and 2 nodes use 4."
  default     = 2
}

variable "cluster_endpoint_public_access_cidrs" {
  type        = list(string)
  description = "CIDRs allowed to reach the EKS public API endpoint. For production, restrict to your IP."
  default     = ["0.0.0.0/0"]
}

variable "services" {
  type        = list(string)
  description = "Microservices that get an ECR repository (one image repo per service). Matches the 13 Dockerfiles in src/."
  default = [
    "authservice",
    "cartservice",
    "checkoutservice",
    "currencyservice",
    "emailservice",
    "frontend",
    "gateway",
    "ordersservice",
    "paymentservice",
    "productcatalogservice",
    "recommendationservice",
    "searchservice",
    "shippingservice",
  ]
}

variable "github_org_repo" {
  type        = string
  description = "GitHub repo allowed to assume the OIDC IAM role, in 'owner/name' form (e.g. your-user/Shopora). Set in terraform.tfvars."

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_org_repo))
    error_message = "github_org_repo must be 'owner/name', e.g. your-user/Shopora."
  }
}

variable "cluster_admin_arns" {
  type        = list(string)
  description = "IAM user/role ARNs that get cluster-admin on the EKS cluster (EKS access entries). Use your own IAM user ARN: aws sts get-caller-identity --query Arn. Roles must be given WITHOUT their path."

  validation {
    condition     = length(var.cluster_admin_arns) > 0 && alltrue([for a in var.cluster_admin_arns : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:(user|role)/.+$", a))])
    error_message = "Give at least one IAM user/role ARN, e.g. arn:aws:iam::123456789012:user/zeyad."
  }
}

variable "github_infra_environment" {
  type        = string
  description = "Name of the GitHub Environment used by the Terraform apply job (add required reviewers to it). Its OIDC subject is trusted by the github-terraform role."
  default     = "deploy"
}
