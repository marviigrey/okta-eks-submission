terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket = "my-terraform-state"
    key    = "eks/terraform.tfstate"
    region = "us-east-1"
  }
}

provider "aws" {
  region = var.aws_region
}

variable "environment" {
  description = "Deployment environment (staging or production)"
  type        = string
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "cluster_version" {
  description = "Kubernetes version"
  type        = string
  default     = "1.29"
}

variable "okta_issuer_url" {
  description = "Okta OIDC issuer URL — used to connect Okta identity to Kubernetes RBAC"
  type        = string
}

variable "okta_client_id" {
  description = "Okta OIDC client ID"
  type        = string
}

# ── IAM Role for EKS Control Plane 
resource "aws_iam_role" "eks_cluster_role" {
  name = "${var.environment}-eks-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
    }]
  })

  tags = { Environment = var.environment }
}

resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  role       = aws_iam_role.eks_cluster_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

# ─── EKS Cluster 
resource "aws_eks_cluster" "main" {
  name     = "${var.environment}-eks-cluster"
  role_arn = aws_iam_role.eks_cluster_role.arn
  version  = var.cluster_version

  vpc_config {
    subnet_ids              = [] # private subnet IDs
    endpoint_private_access = true
    endpoint_public_access  = false  # only accessible from within VPC / VPN
  }

  # Encrypt Kubernetes secrets at rest
  encryption_config {
    provider {
      key_arn = "" # KMS key ARN 
    }
    resources = ["secrets"]
  }

  # Send all control plane logs to CloudWatch
  enabled_cluster_log_types = ["api", "audit", "authenticator", "controllerManager", "scheduler"]

  # Connect Okta as the OIDC identity provider for Kubernetes RBAC
  # engineers log into the cluster using their Okta credentials
  access_config {
    authentication_mode = "API_AND_CONFIG_MAP"
  }

  tags = { Environment = var.environment }
}

# ─── Okta as OIDC Identity Provider for the Cluster 
# This is the connect between Okta and Kubernetes.
# Once set up, engineers use their Okta login to get kubectl access.
resource "aws_eks_identity_provider_config" "okta" {
  cluster_name = aws_eks_cluster.main.name

  oidc {
    client_id                     = var.okta_client_id
    identity_provider_config_name = "okta"
    issuer_url                    = var.okta_issuer_url
    username_claim                = "email"
    groups_claim                  = "groups"  # Okta groups map to K8s RBAC groups
  }
}

# ── IAM Role for Worker Nodes 
resource "aws_iam_role" "eks_node_role" {
  name = "${var.environment}-eks-node-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node_worker_policy" {
  role       = aws_iam_role.eks_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_iam_role_policy_attachment" "node_cni_policy" {
  role       = aws_iam_role.eks_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "node_ecr_policy" {
  role       = aws_iam_role.eks_node_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

# ─── Node Group (the actual worker machines) 
resource "aws_eks_node_group" "main" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "${var.environment}-node-group"
  node_role_arn   = aws_iam_role.eks_node_role.arn
  subnet_ids      = [] #  private subnet IDs

  # Use larger instances in production, smaller in staging
  instance_types = [var.environment == "production" ? "m5.large" : "t3.medium"]

  scaling_config {
    desired_size = var.environment == "production" ? 3 : 1
    min_size     = 1
    max_size     = var.environment == "production" ? 6 : 2
  }

  # Roll nodes one at a time during updates (zero downtime)
  update_config {
    max_unavailable = 1
  }

  tags = { Environment = var.environment }
}

# ─── OIDC Provider (for pod-level AWS permissions)
# Allows each Kubernetes pods to assume AWS IAM roles
# without storing any AWS credentials in the cluster
data "tls_certificate" "eks_oidc" {
  url = aws_eks_cluster.main.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks_oidc" {
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.eks_oidc.certificates[0].sha1_fingerprint]
  url             = aws_eks_cluster.main.identity[0].oidc[0].issuer
}

output "cluster_name" {
  value = aws_eks_cluster.main.name
}

output "cluster_endpoint" {
  value = aws_eks_cluster.main.endpoint
}

output "oidc_provider_arn" {
  description = "Used to bind Okta groups to Kubernetes RBAC roles"
  value       = aws_iam_openid_connect_provider.eks_oidc.arn
}
