resource "aws_eks_cluster" "this" {
  name     = var.cluster_name
  role_arn = var.cluster_role_arn
  version  = var.kubernetes_version

  vpc_config {
    # Include both public and private subnets so the control plane can place
    # ENIs correctly and AWS Load Balancer Controller can discover subnets.
    subnet_ids         = concat(var.public_subnet_ids, var.private_subnet_ids)
    security_group_ids = var.cluster_security_group_ids
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-${var.environment}-eks" }
}

# OIDC provider — required for IRSA (IAM Roles for Service Accounts).
# Used by the EFS CSI driver and AWS Load Balancer Controller.
data "tls_certificate" "eks" {
  url = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks" {
  url             = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.eks.certificates[0].sha1_fingerprint]
}

resource "aws_eks_node_group" "this" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.project_name}-${var.environment}-nodes"
  node_role_arn   = var.node_role_arn
  # Worker nodes go into private subnets only.
  subnet_ids      = var.private_subnet_ids

  scaling_config {
    desired_size = var.node_desired_size
    max_size     = var.node_max_size
    min_size     = var.node_min_size
  }

  instance_types = [var.node_instance_type]
  tags           = { Name = "${var.project_name}-${var.environment}-nodes" }
  depends_on     = [aws_eks_cluster.this]
}
