resource "aws_elasticache_subnet_group" "this" {
  name       = "${var.project_name}-${var.environment}-redis-subnet-group"
  subnet_ids = var.subnet_ids
}

resource "aws_elasticache_replication_group" "this" {
  replication_group_id       = "${var.project_name}-${var.environment}-redis"
  description                = "Redis for placement portal"
  engine                     = "redis"
  node_type                  = var.node_type
  num_cache_clusters         = 1
  port                       = var.port
  subnet_group_name          = aws_elasticache_subnet_group.this.name
  security_group_ids         = var.security_groups
  automatic_failover_enabled = false
  tags = { Environment = var.environment, Project = var.project_name }
}

output "primary_endpoint" {
  value = aws_elasticache_replication_group.this.primary_endpoint_address
}
