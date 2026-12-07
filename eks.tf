module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.29.0"


  name = "app-eks-cluster"
  kubernetes_version = "1.37"

  subnet_ids = module.app-vpc.private_subnets
  vpc_id = module.app-vpc.vpc_id
  enable_cluster_creator_admin_permissions = true
  endpoint_public_access = true

  tags = {
    environment = "development"
    application = "app"
  }

  eks_managed_node_groups = {
    dev = {
      ami_type       = "AL2023_x86_64_STANDARD"
      instance_types = ["t3.medium"]
      min_size     = 1
      max_size     = 3
      desired_size = 3

      
    }
  }

}
