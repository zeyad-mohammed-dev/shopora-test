# ==============================================================================
# Terraform & provider versions + remote state backend (S3 + native lockfile)
# ==============================================================================
# Native S3 state locking (`use_lockfile = true`) requires Terraform >= 1.10.
# It uses S3 conditional writes for locking, so NO DynamoDB table is needed.
# See: https://developer.hashicorp.com/terraform/language/backend/s3#state-locking
# ==============================================================================
terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # ---- Remote state -----------------------------------------------------------
  # The state bucket MUST exist BEFORE `terraform init` (chicken-and-egg: Terraform
  # cannot create the bucket that stores its own state).
  # Create it once, manually (see README.md -> "Bootstrap the state bucket"), then
  # put its real, globally-unique name in `bucket` below.
  backend "s3" {
    bucket       = "shopora-tfstate-217777497795-dev" # <-- CHANGE to a globally-unique name you own
    key          = "shopora/dev/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # native S3 locking (Terraform >= 1.10), no DynamoDB
  }
}
