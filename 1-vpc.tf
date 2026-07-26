resource "aws_vpc" "main" {
  cidr_block = var.vpc_cidr

  # Must be enabled for EFS
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.cluster_name}-vpc"
  }

  lifecycle {
    # Fail early (at plan time) if the chosen CIDR is already in use.
    # The error message shows what's taken and suggests free alternatives.
    precondition {
      condition     = !contains(local.existing_cidrs, var.vpc_cidr)
      error_message = <<-EOT
        '${var.vpc_cidr}' is already used by an existing VPC in this region.
        CIDRs in use : [${join(", ", local.existing_cidrs)}]
        Try one of   : ${length(local.top_suggestions) > 0 ? join(", ", local.top_suggestions) : "none free in 10.0-10.9 range"}
      EOT
    }
  }
}
