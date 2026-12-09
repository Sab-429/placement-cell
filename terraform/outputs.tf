# ── EKS ──────────────────────────────────────────────────────────────────────
output "eks_cluster_name" {
  description = "EKS cluster name — use with: aws eks update-kubeconfig --name <value>"
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "EKS API server endpoint"
  value       = module.eks.cluster_endpoint
}

# ── RDS ──────────────────────────────────────────────────────────────────────
output "rds_endpoint" {
  description = "RDS PostgreSQL endpoint — set as DB_HOST in placement-secrets"
  value       = module.rds.endpoint
}

# ── ElastiCache ───────────────────────────────────────────────────────────────
output "redis_primary_endpoint" {
  description = "ElastiCache Redis primary endpoint — set as REDIS_PRIMARY_ENDPOINT in placement-secrets"
  value       = module.elasticache.primary_endpoint
}

# ── EFS ───────────────────────────────────────────────────────────────────────
output "efs_dns_name" {
  description = "EFS DNS name — set as EFS_DNS in placement-secrets or the StorageClass volumeHandle"
  value       = module.efs.dns_name
}

output "efs_id" {
  description = "EFS file system ID — used in the EFS StorageClass volumeHandle"
  value       = module.efs.file_system_id
}

# ── ECR ───────────────────────────────────────────────────────────────────────
output "ecr_repository_urls" {
  description = "ECR repository URLs keyed by service name"
  value       = module.ecr.repository_urls
}
