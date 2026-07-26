data "aws_availability_zones" "available" {}

# Subnet CIDRs are derived from var.vpc_cidr using cidrsubnet().
# Each /16 VPC is split into /19 blocks (8192 IPs each):
#   index 0 → private-a   (e.g. 10.0.0.0/19   for 10.0.0.0/16)
#   index 1 → private-b   (e.g. 10.0.32.0/19)
#   index 2 → public-a    (e.g. 10.0.64.0/19)
#   index 3 → public-b    (e.g. 10.0.96.0/19)
# When vpc_cidr changes (e.g. 10.1.0.0/16 for a second cluster),
# all subnet CIDRs shift automatically — no overlap, VPC peering works.

resource "aws_subnet" "private-subnet-a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 3, 0)
  availability_zone = data.aws_availability_zones.available.names[0]

  tags = {
    "Name"                                      = "${var.cluster_name}-private-subnet-a"
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "owned"
  }
}

resource "aws_subnet" "private-subnet-b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 3, 1)
  availability_zone = data.aws_availability_zones.available.names[1]

  tags = {
    "Name"                                      = "${var.cluster_name}-private-subnet-b"
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "owned"
  }
}

resource "aws_subnet" "public-subnet-a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 3, 2)
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    "Name"                                      = "${var.cluster_name}-public-subnet-a"
    "kubernetes.io/role/elb"                    = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "owned"
  }
}

resource "aws_subnet" "public-subnet-b" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 3, 3)
  availability_zone       = data.aws_availability_zones.available.names[1]
  map_public_ip_on_launch = true

  tags = {
    "Name"                                      = "${var.cluster_name}-public-subnet-b"
    "kubernetes.io/role/elb"                    = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "owned"
  }
}
