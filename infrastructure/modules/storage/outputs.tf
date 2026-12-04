output "bucket_id" {
  description = "Name (ID) of the images bucket."
  value       = aws_s3_bucket.images.id
}

output "bucket_arn" {
  description = "ARN of the images bucket."
  value       = aws_s3_bucket.images.arn
}

output "bucket_region" {
  description = "Region of the images bucket."
  value       = aws_s3_bucket.images.region
}
