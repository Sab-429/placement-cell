resource "aws_efs_file_system" "this" {
  creation_token   = "${var.project_name}-${var.environment}-efs"
  performance_mode = "generalPurpose"
  throughput_mode  = "bursting"

  tags = { Environment = var.environment, Project = var.project_name }
}

resource "aws_efs_mount_target" "this" {
  count           = length(var.subnet_ids)
  file_system_id  = aws_efs_file_system.this.id
  subnet_id       = var.subnet_ids[count.index]
  security_groups = var.security_groups
}

output "dns_name" {
  value = aws_efs_file_system.this.dns_name
}

output "file_system_id" {
  value = aws_efs_file_system.this.id
}
