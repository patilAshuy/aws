# =============================================================================
# NAT GATEWAY  (created only when nat_type = "gateway")
# Managed by AWS, highly available, no maintenance. ~$32/month + data transfer.
# =============================================================================

resource "aws_eip" "nat" {
  count  = var.nat_type == "gateway" ? 1 : 0
  domain = "vpc"

  tags = {
    Name = "${var.cluster_name}-nat-eip"
  }
}

resource "aws_nat_gateway" "nat" {
  count         = var.nat_type == "gateway" ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public-subnet-a.id

  tags = {
    Name = "${var.cluster_name}-nat"
  }

  depends_on = [aws_internet_gateway.igw]
}

# =============================================================================
# NAT INSTANCE  (created only when nat_type = "instance")
# Self-managed EC2 instance running iptables MASQUERADE. Cheaper but requires
# manual intervention if the instance stops or the AZ goes down.
# Instance type is selectable via var.nat_instance_type (default: t3.micro).
# =============================================================================

data "aws_ami" "nat_instance" {
  count       = var.nat_type == "instance" ? 1 : 0
  most_recent = true
  owners      = ["amazon"]

  # Amazon Linux 2 — stable, long-term support, works with yum + iptables-services
  filter {
    name   = "name"
    values = ["amzn2-ami-hvm-*-x86_64-gp2"]
  }
}

resource "aws_security_group" "nat_instance" {
  count       = var.nat_type == "instance" ? 1 : 0
  name        = "${var.cluster_name}-nat-instance-sg"
  description = "Allow VPC traffic in and all traffic out for NAT"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Allow all traffic from within the VPC (private subnets route through here)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "Allow all outbound traffic to the internet"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.cluster_name}-nat-instance-sg"
  }
}

resource "aws_instance" "nat_instance" {
  count         = var.nat_type == "instance" ? 1 : 0
  ami           = data.aws_ami.nat_instance[0].id
  instance_type = var.nat_instance_type
  subnet_id     = aws_subnet.public-subnet-a.id
  key_name      = var.ssh_key

  vpc_security_group_ids      = [aws_security_group.nat_instance[0].id]
  associate_public_ip_address = true

  # CRITICAL: must be false or the instance drops packets not destined for its own IP
  source_dest_check = false

  user_data = base64encode(<<-EOF
    #!/bin/bash
    # Enable kernel IP forwarding
    sysctl -w net.ipv4.ip_forward=1
    echo "net.ipv4.ip_forward = 1" >> /etc/sysctl.conf

    # NAT masquerade: rewrite source IP of outbound packets to the instance's public IP
    /sbin/iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
    /sbin/iptables -A FORWARD -i eth0 -j ACCEPT
    /sbin/iptables -A FORWARD -o eth0 -j ACCEPT

    # Persist rules across reboots
    yum install -y iptables-services
    systemctl enable iptables
    service iptables save
  EOF
  )

  tags = {
    Name = "${var.cluster_name}-nat-instance"
  }

  depends_on = [aws_internet_gateway.igw]
}
