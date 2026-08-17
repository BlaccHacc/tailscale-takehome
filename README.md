# Tailscale Take-Home: Subnet Router + SSH Device

## What this is

This repo provisions a personal Tailscale network (tailnet) inside AWS using Terraform, demonstrating two of Tailscale's core use cases:

1. A **subnet router** that lets other devices on the tailnet reach machines that don't have Tailscale installed on them
2. A **Tailscale SSH device** that can be securely accessed with no open ports, no VPN client, and no public IP address

The goal was to build something close to a real customer deployment — not just two Tailscale nodes sitting side-by-side, but an actual isolated network boundary that Tailscale has to bridge.

## Architecture

```
                    Internet
                        │
                ┌───────┴───────┐
                │ Internet GW   │
                └───────┬───────┘
                        │
        ┌───────────────┴───────────────┐
        │        Public Subnet          │
        │        10.0.1.0/24            │
        │                                │
        │  ┌──────────────────────┐     │
        │  │   Subnet Router       │     │
        │  │   (advertises         │     │
        │  │    10.0.2.0/24)        │     │
        │  └───────────┬───────────┘     │
        │              │                  │
        │  ┌───────────┴───────────┐     │
        │  │     NAT Gateway        │     │
        │  └───────────┬───────────┘     │
        └──────────────┼──────────────────┘
                        │
        ┌───────────────┴───────────────┐
        │       Private Subnet          │
        │       10.0.2.0/24             │
        │                                │
        │  ┌──────────────────────┐     │
        │  │   SSH Device           │     │
        │  │   (tailscale up --ssh) │     │
        │  │   No public IP          │     │
        │  └──────────────────────┘     │
        └────────────────────────────────┘

              Both nodes join the same
              tailnet via Tailscale OAuth
```

**VPC:** `10.0.0.0/16`, split into a public subnet (`10.0.1.0/24`) and a private subnet (`10.0.2.0/24`).

**Public subnet** — has a route to the Internet Gateway. Hosts the subnet router, which needs outbound access to reach Tailscale's coordination servers, and the NAT Gateway.

**Private subnet** — has *no* route to the Internet Gateway. Its only outbound path is through the NAT Gateway sitting in the public subnet. This means the SSH device is never directly reachable from the internet, and has no public IP of its own — the only way in is through the Tailscale tunnel.

**Security groups** — both instances allow all outbound traffic and **zero inbound rules**. No port 22 is ever opened to the internet on either machine. All access happens over Tailscale's WireGuard tunnel instead of AWS-level firewall holes.

## Why it's built this way

The private subnet's isolation is deliberate — it's the actual scenario a subnet router exists to solve: reaching a machine that has no direct route to the outside world and can't run Tailscale to "call home" on its own... except it turns out it *does* need one outbound path, just to install and register Tailscale in the first place. That's why the NAT Gateway is there: it lets the private instance make outbound calls (to install Tailscale, hit `pkgs.tailscale.com`, and authenticate) without ever being reachable from outside.

Tags and ACLs (Access Control Lists) are scoped tightly on purpose. The Terraform OAuth client can only create/manage devices tagged `tag:terraform` — not touch anything else on the tailnet. This means a leaked OAuth secret has a limited blast radius.

## What's deployed

| Resource | Purpose |
|---|---|
| `aws_vpc.main` | Isolated network, `10.0.0.0/16` |
| `aws_subnet.public` / `aws_subnet.private` | Public and private subnets |
| `aws_internet_gateway.main` | Internet access for the public subnet |
| `aws_nat_gateway.main` + `aws_eip.nat` | Outbound-only internet access for the private subnet |
| `aws_route_table.public` / `aws_route_table.private` | Routing rules for each subnet |
| `aws_security_group.router` / `aws_security_group.ssh_device` | Firewall rules — outbound only, no inbound |
| `tailscale_tailnet_key.router` / `tailscale_tailnet_key.ssh_device` | Single-use, preauthorized auth keys, tagged `tag:terraform` |
| `aws_instance.router` | Amazon Linux 2023 instance in the public subnet; installs Tailscale, enables IP forwarding, advertises the private subnet's CIDR |
| `aws_instance.ssh_device` | Amazon Linux 2023 instance in the private subnet; installs Tailscale, enables Tailscale SSH |

## Prerequisites

- Terraform >= 1.x
- AWS CLI, configured with credentials that can create VPC/EC2 resources
- A Tailscale account with an OAuth client generated (Devices: Write / Auth Keys: Write scopes, tagged `tag:terraform`)

## Setup

1. Create a `terraform.env` file (not committed — see `.gitignore`) with:
   ```
   TF_VAR_tailscale_oauth_client_id="..."
   TF_VAR_tailscale_oauth_client_secret="..."
   ```
2. Load the variables and initialize:
   ```
   set -a && source terraform.env && set +a
   terraform init
   ```
3. Review and apply:
   ```
   terraform plan
   terraform apply
   ```
4. **Approve the advertised route** in the Tailscale admin console ([login.tailscale.com/admin/machines](https://login.tailscale.com/admin/machines)) — the router advertises `10.0.2.0/24`, but Tailscale requires a separate manual approval for routes even when the device itself is preauthorized. This is an intentional extra safety gate: a device joining the network is a different trust decision than a device asking to route traffic for an entire subnet.
5. **Add an SSH ACL rule** allowing your user to connect to `tag:terraform` devices with `action: accept` (see `acl-ssh-example.json` or the Tailscale SSH policy tab in the admin console). Without this, Tailscale SSH's default policy denies all connections even though the SSH server itself is running.

## Verifying it works

Once the route is approved and the ACL rule is saved, SSH directly to the private instance's Tailscale IP from any device on the tailnet:

```
ssh ec2-user@<ssh-device-tailscale-ip>
```

No bastion host, no VPN client, no open port 22 — just a direct connection over the tailnet to a machine with no public IP.

## Notable issues hit during development (and how they were diagnosed)

- **AMI (Amazon Machine Image) lookup returned zero results.** A one-character typo (`a12023` instead of `al2023`) in the AMI name filter meant the pattern matched nothing in AWS's real catalog. Diagnosed by running the identical filter directly against `aws ec2 describe-images`, outside of Terraform, to isolate whether the pattern or the Terraform config was at fault.
- **The subnet router's `tailscale up` command failed at boot** (`flag provided but not defined: -advertise-`) because the command got split across multiple lines inside the `user_data` heredoc — bash has no automatic line continuation inside a heredoc without an explicit trailing backslash. Diagnosed via the EC2 instance's system log (`Actions → Monitor and troubleshoot → Get system log`).
- **The SSH device never joined the tailnet at all.** Its `user_data` script hung for over two minutes trying to reach `tailscale.com`, then failed — because the private subnet legitimately had no outbound internet path. Fixed by adding a NAT Gateway and a private route table, then force-recreating both instances (`terraform apply -replace=...`) so their startup scripts ran again against the corrected network.
- **`tailscale: tailnet policy does not permit you to SSH to this node`** even after the SSH server was running and the route was approved — Tailscale SSH access is governed by a separate ACL policy section, not implied by `--ssh` alone. Fixed by adding an explicit `ssh` rule to the tailnet policy with `action: accept`.

## Cleanup

```
terraform destroy
```

This tears down all AWS resources, including the NAT Gateway (which incurs an hourly charge while running).
