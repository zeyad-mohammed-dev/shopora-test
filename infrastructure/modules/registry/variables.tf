variable "project_name" {
  type = string
}

variable "services" {
  type        = list(string)
  description = "Microservice names; one ECR repo is created per name."
}
