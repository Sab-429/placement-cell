module "vpc" {
  source = "./modules/vpc"
  environment        = var.environment
  project_name       = var.project_name
  vpc_cidr           = var.vpc_cidr
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
  availability_zones   = var.availability_zones
}

module "iam" {
  source = "./modules/iam"

  environment      = var.environment
  project_name     = var.project_name
  cluster_name     = var.eks_cluster_name
}

module "eks" {
  source = "./modules/eks"

  environment          = var.environment
  project_name         = var.project_name
  cluster_name         = var.eks_cluster_name
  kubernetes_version   = var.eks_version
  vpc_id               = module.vpc.vpc_id
  public_subnet_ids    = module.vpc.public_subnet_ids
  private_subnet_ids   = module.vpc.private_subnet_ids
  cluster_security_group_ids = [module.vpc.cluster_security_group_id]
  node_security_group_ids    = [module.vpc.node_security_group_id]
  node_role_arn            = module.iam.node_role_arn
  cluster_role_arn         = module.iam.cluster_role_arn
  node_instance_type       = var.node_instance_type
  node_desired_size        = var.node_desired_size
  node_max_size            = var.node_max_size
  node_min_size            = var.node_min_size
  availability_zones       = var.availability_zones
}

module "rds" {
  source = "./modules/rds"

  environment     = var.environment
  project_name    = var.project_name
  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.private_subnet_ids
  security_groups = [module.vpc.rds_security_group_id]
  instance_class  = var.rds_instance_class
  allocated_storage = var.rds_allocated_storage
  db_name         = var.rds_db_name
  username        = var.rds_username
  password        = var.rds_password
}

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

module "efs" {
  source = "./modules/efs"

  environment     = var.environment
  project_name    = var.project_name
  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.private_subnet_ids
  security_groups = [module.vpc.efs_security_group_id]
}
