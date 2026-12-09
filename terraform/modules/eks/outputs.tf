output "cluster_name" {
  value = aws_eks_cluster.this.name
}

output "cluster_endpoint" {
  value = aws_eks_cluster.this.endpoint
}

output "oidc_provider_url" {
  # Strip the https:// prefix — IAM condition keys expect the bare URL.
  value = trimprefix(aws_eks_cluster.this.identity[0].oidc[0].issuer, "https://")
}

output "oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.eks.arn
}
