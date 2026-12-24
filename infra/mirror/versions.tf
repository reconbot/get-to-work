terraform {
  required_version = "~> 1.17.0"

  # The bucket name carries the account ID, so it's passed in: -backend-config="bucket=..."
  backend "s3" {
    key          = "mirror.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }

  required_providers {
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.8"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = { project = "get-to-work" }
  }
}
