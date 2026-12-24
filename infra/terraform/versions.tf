terraform {
  required_version = ">= 1.10.0"

  # Bucket, region, key and locking are supplied with
  # `terraform init -backend-config=backend.hcl`.
  backend "s3" {}

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}
