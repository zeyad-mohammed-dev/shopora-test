# ==============================================================================
# AWS provider
# Every resource inherits these default tags (visible in the AWS console and in
# cost reports) so you can filter the whole project by Project / Environment.
# ==============================================================================
provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}

provider "random" {}
