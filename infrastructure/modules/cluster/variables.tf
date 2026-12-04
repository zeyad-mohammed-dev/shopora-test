variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "cluster_version" {
  type    = string
  default = "1.36"
}

variable "node_instance_types" {
  type    = list(string)
  default = ["m7i-flex.large"]
}

variable "desired_size" {
  type    = number
  default = 2
}

variable "min_size" {
  type    = number
  default = 1
}

variable "max_size" {
  type    = number
  default = 2
}

variable "cluster_endpoint_public_access_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"]
}

# ARN of the IRSA role for the EBS CSI driver (lets StatefulSet PVCs provision gp3
# volumes). Created in root irsa.tf; the cluster_addons entry wires it to the add-on.
variable "ebs_csi_role_arn" {
  type = string
}

variable "admin_principal_arns" {
  type        = list(string)
  description = "IAM principals that get cluster-admin through EKS access entries."
}
