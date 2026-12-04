# ==============================================================================
# S3 MODULE — product / category images bucket
#
# The productcatalogservice stores uploaded product images here (and serves them
# to the browser). Reads are public (anyone can view a product image); writes
# happen only through IRSA from the catalog pod (see irsa.tf).
#
# A random suffix guarantees a globally-unique bucket name.
# ==============================================================================

resource "random_id" "bucket_suffix" {
  byte_length = 4
}

resource "aws_s3_bucket" "images" {
  bucket = "${var.project_name}-${var.environment}-images-${random_id.bucket_suffix.hex}"

  # Allow `terraform destroy` to delete the bucket even when it still holds
  # product images (fine for a dev/demo account; remove for production).
  force_destroy = true

  tags = {
    Name        = "${var.project_name}-${var.environment}-images"
    Environment = var.environment
  }
}

# Public read is granted via the bucket policy below (not via object ACLs).
# We block public ACLs but allow a public *policy*, which is the AWS-recommended
# way to expose a read-only bucket.
resource "aws_s3_bucket_public_access_block" "images" {
  bucket = aws_s3_bucket.images.id

  block_public_acls       = true  # never allow ACL-based public access
  block_public_policy     = false # allow a bucket policy to grant public read
  ignore_public_acls      = true
  restrict_public_buckets = false
}

resource "aws_s3_bucket_policy" "images_public_read" {
  bucket = aws_s3_bucket.images.id

  # The public-access block MUST exist before the bucket policy is applied,
  # otherwise AWS rejects a policy that grants public read on a bucket whose
  # block_public_policy is still true (intermittent apply failures without this).
  depends_on = [aws_s3_bucket_public_access_block.images]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "PublicReadProductImages"
        Effect    = "Allow"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource  = "${aws_s3_bucket.images.arn}/products/*"
      },
      {
        Sid       = "PublicReadCategoryImages"
        Effect    = "Allow"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource  = "${aws_s3_bucket.images.arn}/categories/*"
      },
    ]
  })
}

resource "aws_s3_bucket_versioning" "images" {
  bucket = aws_s3_bucket.images.id

  versioning_configuration {
    status = "Enabled" # recover accidental overwrites/deletes
  }
}
