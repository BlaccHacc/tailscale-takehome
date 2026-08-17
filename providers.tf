terraform {
    required_providers {
        tailscale = {
            source = "tailscale/tailscale"
            version = "~> 0.19"
        }
        aws = {
            source = "hashicorp/aws"
            version = "~> 5.0"
        }
    }
}

provider "tailscale" {
    oauth_client_id     = var.tailscale_oauth_client_id
    oauth_client_secret = var.tailscale_oauth_client_secret
    scopes              = ["auth_keys", "devices:core"]
}

provider "aws" {
    region = var.aws_region
}