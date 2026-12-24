terraform {
  required_version = "~> 1.17.0"

  # Local state: this stack creates the bucket every other stack keeps its state in.
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = { project = "get-to-work" }
  }
}
