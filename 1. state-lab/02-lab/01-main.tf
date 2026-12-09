# Terraform configuration for the 02-lab environment

terraform {
  required_version = ">= 1.10.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
  # backend S3 Bucket
  backend "s3" {
    bucket       = "tfstate-lab-af3a08db37bd3bff2ca15a9674"
    key          = "state-lab/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = "us-east-1"
}

# SSM Parameter 1
resource "aws_ssm_parameter" "application" {
  name  = "/state-lab/app_name"
  type  = "String"
  value = "weekly-rhythm"
}

# SSM Parameter 2
resource "aws_ssm_parameter" "environment" {
  name  = "/state-lab/env"
  type  = "String"
  value = "lab"
}
moved {
  from = aws_ssm_parameter.env
  to = aws_ssm_parameter.environment
}


# SSM Parameter 3
resource "aws_ssm_parameter" "owner" {
  name  = "/state-lab/owner"
  type  = "String"
  value = "Kareem-t-locktest"
}