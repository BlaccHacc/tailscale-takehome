variable "tailscale_oauth_client_id" {
    type = string
    sensitive = true
}

variable "tailscale_oauth_client_secret" {
    type = string
    default = true
}

variable "aws_region" {
    type = string
    default = "us-east-1"
}