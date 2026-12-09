resource "aws_db_subnet_group" "this" {
  name       = "${var.project_name}-${var.environment}-rds-subnet-group"
  subnet_ids = var.subnet_ids
}

resource "aws_db_instance" "this" {
  identifier       = "${var.project_name}-${var.environment}-db"
  engine           = "postgres"
  engine_version   = "16.16"
  instance_class   = var.instance_class
  allocated_storage = var.allocated_storage
  db_name          = var.db_name
  username         = var.username
  password         = var.password
  db_subnet_group_name = aws_db_subnet_group.this.name
  vpc_security_group_ids = var.security_groups
  multi_az       = false
  publicly_accessible = false
  skip_final_snapshot = true
  tags = { Environment = var.environment, Project = var.project_name }
}

output "endpoint" {
  value = aws_db_instance.this.endpoint
}
