# ==============================================================================
# ECR MODULE
# One repository per microservice:
#   - IMMUTABLE image tags   -> a tag can never be silently overwritten, so a
#     given commit SHA always points at the exact same image (rollback-safe).
#   - scan-on-push           -> every push is scanned for vulnerabilities.
#   - force_delete           -> `terraform destroy` can delete non-empty repos
#     (fine for a dev/demo account; remove for prod).
#   - lifecycle policy       -> only UNTAGGED images are expired. Tagged images
#     are kept forever so any past SHA can be rolled back to.
# ==============================================================================

resource "aws_ecr_repository" "services" {
  for_each             = toset(var.services)
  name                 = "${var.project_name}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = {
    Name        = "${var.project_name}-${each.key}-ecr"
    Service     = each.key
    Environment = "dev"
  }
}

# Expire only untagged images older than 7 days. Tagged images are kept so every
# past deploy remains rollback-eligible.
resource "aws_ecr_lifecycle_policy" "cleanup" {
  for_each   = aws_ecr_repository.services
  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images older than 7 days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 7
        }
        action = { type = "expire" }
      }
    ]
  })
}
