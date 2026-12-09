variable "environment" {
  type = string
}

variable "project_name" {
  type = string
}

variable "repository_names" {
  type        = list(string)
  description = "ECR repository names to create"
}
