# compute.tf

data "aws_ami" "amazon_linux" {
    most_recent = true
    owners = ["amazon"]

filter {
    name = "name"
    values = ["al2023-ami-*-x86_64"]
    }
}

resource "aws_security_group" "router" {
    name_prefix = "tailscale-router-"
    vpc_id = aws_vpc.main.id

egress {
    from_port = 0
    to_port = 0
    protocol = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    }
}
resource "aws_security_group" "ssh_device" {
    name_prefix = "tailscale-ssh-device-"
    vpc_id = aws_vpc.main.id

    egress {
        from_port = 0
        to_port = 0
        protocol = "-1"
        cidr_blocks = ["0.0.0.0/0"]
    }
}

resource "aws_instance" "router" {
    ami = data.aws_ami.amazon_linux.id
    instance_type = "t3.micro"
    subnet_id = aws_subnet.public.id
    vpc_security_group_ids = [aws_security_group.router.id]

    user_data = <<-EOF
    #!/bin/bash
    curl -fsSL https://tailscale.com/install.sh | sh
    echo 'net.ipv4.ip_forward = 1' | sudo tee -a /etc/sysctl.conf
    echo 'net.ipv6.conf.all.forwarding = 1' | sudo tee -a /etc/sysctl.conf
    sudo sysctl -p /etc/sysctl.conf
    sudo tailscale up --authkey=${tailscale_tailnet_key.router.key} --advertise-routes=${aws_subnet.private.cidr_block} --accept-routes
    EOF

    tags = {
        Name = "subnet-router"
    }
}

resource "aws_instance" "ssh_device" {
    ami = data.aws_ami.amazon_linux.id
    instance_type = "t3.micro"
    subnet_id = aws_subnet.private.id
    vpc_security_group_ids = [aws_security_group.ssh_device.id]

    user_data = <<-EOF
    #!/bin/bash
    curl -fsSL https://tailscale.com/install.sh | sh
    sudo tailscale up --authkey=${tailscale_tailnet_key.ssh_device.key} --ssh
    EOF

    tags = {
        Name = "ssh-device"
    }

    depends_on = [aws_instance.router]
}