variable "aws_region" {
  description = "AWS region to deploy resources in (e.g. ap-south-1, us-east-1)"
  type        = string
}

variable "cluster_name" {
  description = "Name of the EKS cluster — used to prefix all resource names"
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR block. Must be unique per cluster to allow VPC peering (e.g. 10.0.0.0/16, 10.1.0.0/16, 10.2.0.0/16)"
  type        = string
}

variable "ssh_key" {
  description = "Name of an existing EC2 key pair for node group SSH access"
  type        = string
}

variable "nat_type" {
  description = "'gateway' = NAT Gateway (managed, highly available, ~$32/month plus data transit charges). 'instance' = NAT Instance (self-managed, cheaper, e.g. t3.micro ~$7/month)"
  type        = string

  validation {
    condition     = contains(["gateway", "instance"], var.nat_type)
    error_message = "nat_type must be either 'gateway' or 'instance'."
  }
}

variable "nat_instance_type" {
  description = "EC2 instance type for the NAT instance. Only used when nat_type = 'instance'. (e.g. t3.micro, t3.small, t3.medium)"
  type        = string
  default     = "t4g.micro"
}

provider "aws" {
  region = var.aws_region
}

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.0"
    }
  }
}
