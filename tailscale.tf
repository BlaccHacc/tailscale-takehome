#tailscale.tf 

resource "tailscale_tailnet_key" "router" {
    reusable = false
    ephemeral = false
    preauthorized = true
    tags = ["tag:terraform"]
}

resource "tailscale_tailnet_key" "ssh_device" {
    reusable = false
    ephemeral = false
    preauthorized = true
    tags = ["tag:terraform"]
}