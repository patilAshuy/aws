# ---------------------------------------------------------------------------
# CIDR conflict detection
# Queries every VPC currently deployed in this account + region so Terraform
# can warn the user before they accidentally pick an overlapping CIDR.
# ---------------------------------------------------------------------------

data "aws_vpcs" "existing" {}

# Fetch details (including cidr_block) for every existing VPC
data "aws_vpc" "existing" {
  for_each = toset(data.aws_vpcs.existing.ids)
  id       = each.value
}

locals {
  # Flat list of every CIDR already in use in this region
  existing_cidrs = [for vpc in data.aws_vpc.existing : vpc.cidr_block]

  # Candidate /16 blocks we suggest users pick from (10.0 – 10.9)
  candidate_cidrs = [for i in range(10) : "10.${i}.0.0/16"]

  # Remove candidates that are already taken
  available_cidrs = [for c in local.candidate_cidrs : c if !contains(local.existing_cidrs, c)]

  # Up to 3 suggestions to show in messages (handles edge case of 0 available)
  top_suggestions = slice(local.available_cidrs, 0, min(3, length(local.available_cidrs)))
}

# ---------------------------------------------------------------------------
# This output is visible during `terraform plan` — the user can read it
# BEFORE committing to apply and pick a free CIDR accordingly.
# ---------------------------------------------------------------------------
output "vpc_cidr_helper" {
  description = "Shows which CIDRs are already taken and suggests free ones. Read this before choosing vpc_cidr."
  value       = <<-EOT
    CIDRs already in use : [${join(", ", local.existing_cidrs)}]
    Free suggestions     : ${length(local.top_suggestions) > 0 ? join(", ", local.top_suggestions) : "none in 10.0–10.9 range, try 10.10.0.0/16+"}
  EOT
}
