
variable "environment" {
  description = "Deployment environment"
  type        = string
}

variable "project_name" {
  description = "Name of the project"
  type        = string
}

variable "vpc_id" {
  description = "VPC ID for EFS"
  type        = string
}

variable "subnet_ids" {
  description = "Private subnet IDs for EFS mount targets"
  type        = list(string)
}

variable "security_groups" {
  description = "Security groups for EFS mount targets"
  type        = list(string)
}
