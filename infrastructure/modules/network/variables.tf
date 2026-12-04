variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "availability_zones" {
  type = list(string)
}

variable "public_subnets_count" {
  type = number
}

variable "private_subnets_count" {
  type = number
}

variable "nat_gateway_count" {
  type = number
}
