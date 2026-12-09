# ── VPC ─────────────────────────────────────────────────────────────────────
module "vpc" {
  source = "./modules/vpc"

  environment          = var.environment
  project_name         = var.project_name
  vpc_cidr             = var.vpc_cidr
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
  availability_zones   = var.availability_zones
  cluster_name         = var.eks_cluster_name
}

# ── ECR ──────────────────────────────────────────────────────────────────────
# Repositories are created before EKS so CI can push images immediately
# after they exist, without waiting for the full cluster.
module "ecr" {
  source = "./modules/ecr"

  environment      = var.environment
  project_name     = var.project_name
  repository_names = var.ecr_repository_names
}

# ── IAM (cluster + node roles — no OIDC dependency) ─────────────────────────
# These roles are needed by the EKS cluster and node group, so they are
# created before the cluster.
module "iam" {
  source = "./modules/iam"

  environment  = var.environment
  project_name = var.project_name
  cluster_name = var.eks_cluster_name
}

# ── EKS Cluster + Node Group + OIDC Provider ────────────────────────────────
module "eks" {
  source = "./modules/eks"

  environment                = var.environment
  project_name               = var.project_name
  cluster_name               = var.eks_cluster_name
  kubernetes_version         = var.eks_version
  vpc_id                     = module.vpc.vpc_id
  public_subnet_ids          = module.vpc.public_subnet_ids
  private_subnet_ids         = module.vpc.private_subnet_ids
  cluster_security_group_ids = [module.vpc.cluster_security_group_id]
  node_security_group_ids    = [module.vpc.node_security_group_id]
  node_role_arn              = module.iam.node_role_arn
  cluster_role_arn           = module.iam.cluster_role_arn
  node_instance_type         = var.node_instance_type
  node_desired_size          = var.node_desired_size
  node_max_size              = var.node_max_size
  node_min_size              = var.node_min_size
  availability_zones         = var.availability_zones
}

# ── EFS CSI Driver IRSA Role ─────────────────────────────────────────────────
# Created at root level to break the circular dependency:
#   module.iam needs module.eks.oidc_provider_arn
#   module.eks (addon) needs the IRSA role ARN
# Solution: IAM module creates cluster/node roles (no OIDC needed).
#           EKS module creates the cluster and OIDC provider.
#           Root creates the IRSA role using the OIDC outputs.
#           Root creates the EFS CSI addon with the IRSA role.
data "aws_iam_policy_document" "efs_csi_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [module.eks.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${module.eks.oidc_provider_url}:sub"
      values   = ["system:serviceaccount:kube-system:efs-csi-controller-sa"]
    }
    condition {
      test     = "StringEquals"
      variable = "${module.eks.oidc_provider_url}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "efs_csi" {
  name               = "${var.project_name}-${var.environment}-efs-csi"
  assume_role_policy = data.aws_iam_policy_document.efs_csi_assume.json
  tags               = { Name = "${var.project_name}-${var.environment}-efs-csi" }
}

resource "aws_iam_role_policy_attachment" "efs_csi" {
  role       = aws_iam_role.efs_csi.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEFSCSIDriverPolicy"
}

resource "aws_eks_addon" "efs_csi" {
  cluster_name             = module.eks.cluster_name
  addon_name               = "aws-efs-csi-driver"
  addon_version            = "v2.0.7-eksbuild.1"
  service_account_role_arn = aws_iam_role.efs_csi.arn
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  tags = { Name = "${var.project_name}-${var.environment}-efs-csi" }
  depends_on = [module.eks]
}

# ── RDS PostgreSQL ───────────────────────────────────────────────────────────
module "rds" {
  source = "./modules/rds"

  environment       = var.environment
  project_name      = var.project_name
  vpc_id            = module.vpc.vpc_id
  subnet_ids        = module.vpc.private_subnet_ids
  security_groups   = [module.vpc.rds_security_group_id]
  instance_class    = var.rds_instance_class
  allocated_storage = var.rds_allocated_storage
  db_name           = var.rds_db_name
  username          = var.rds_username
  password          = var.rds_password
}

# ── ElastiCache Redis ────────────────────────────────────────────────────────
module "elasticache" {
  source = "./modules/elasticache"

  environment     = var.environment
  project_name    = var.project_name
  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.private_subnet_ids
  security_groups = [module.vpc.redis_security_group_id]
  node_type       = var.redis_node_type
  port            = var.redis_port
}

# ── EFS ──────────────────────────────────────────────────────────────────────
module "efs" {
  source = "./modules/efs"

  environment     = var.environment
  project_name    = var.project_name
  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.private_subnet_ids
  security_groups = [module.vpc.efs_security_group_id]
}
