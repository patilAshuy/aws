# EKS Cluster — Terraform Infrastructure

This directory contains Terraform scripts that provision a production-ready Amazon EKS cluster and all its dependencies on AWS.

---

## Table of Contents

- [Prerequisites](#prerequisites)
- [Variables](#variables)
- [CIDR Planning (Multi-Cluster)](#cidr-planning-multi-cluster)
- [Usage](#usage)
- [Step-by-Step Walkthrough](#step-by-step-walkthrough)
  - [0-provider.tf — Foundation](#0-providertf--foundation)
  - [17-cidr-check.tf — CIDR Conflict Guard](#17-cidr-checktf--cidr-conflict-guard)
  - [1-vpc.tf — VPC](#1-vpctf--vpc)
  - [2-igw.tf — Internet Gateway](#2-igwtf--internet-gateway)
  - [3-subnets.tf — Subnets](#3-subnetstf--subnets)
  - [4-nat.tf — NAT Gateway / NAT Instance](#4-nattf--nat-gateway--nat-instance)
  - [5-routes.tf — Route Tables](#5-routestf--route-tables)
  - [6-eks.tf — EKS Cluster](#6-ekstf--eks-cluster)
  - [15-node-group.tf — EC2 Node Group](#15-node-grouptf--ec2-node-group)
  - [10-iam-oidc.tf — OIDC Provider](#10-iam-oidctf--oidc-provider)
  - [7-kube-system-profile.tf — EKS Add-ons](#7-kube-system-profiletf--eks-add-ons)
  - [13-efs.tf — Elastic File System](#13-efstf--elastic-file-system)
  - [11-iam-lb-controller.tf — LB Controller IAM](#11-iam-lb-controllertf--lb-controller-iam)
  - [AWSLoadBalancerController.json — LB Policy](#awsloadbalancercontrollerjson--lb-policy)
  - [9-metrics-server.tf — Metrics Server](#9-metrics-servertf--metrics-server)
  - [12-lb-controller.tf — AWS Load Balancer Controller](#12-lb-controllertf--aws-load-balancer-controller)
- [Full Execution Order](#full-execution-order)
- [Final State](#final-state)
- [Multi-Cluster CIDR Reference](#multi-cluster-cidr-reference)

---

## Prerequisites

The following tools must be installed and configured on your machine before running this:

- [Terraform](https://developer.hashicorp.com/terraform/install) >= 1.2
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html) configured with credentials (`aws configure`)
- [kubectl](https://kubernetes.io/docs/tasks/tools/) for interacting with the cluster after creation
- [Helm](https://helm.sh/docs/intro/install/) >= 3.x
- An existing **EC2 Key Pair** in the target AWS region (for SSH access to nodes)

---

## Variables

**Required** — no defaults, Terraform will prompt interactively if not provided:

| Variable | Description | Example |
|---|---|---|
| `aws_region` | AWS region to deploy into | `ap-south-1` |
| `cluster_name` | Name of the cluster. Used as a prefix on **all** resource names | `honey-store-prod` |
| `vpc_cidr` | VPC IP range. Must be unique per cluster (see CIDR Planning below) | `10.0.0.0/16` |
| `ssh_key` | Name of an existing EC2 key pair for SSH access to nodes | `my-ec2-key` |

**Optional** — have defaults, Terraform will NOT prompt. Override in `terraform.tfvars` or with `-var` to change them:

| Variable | Default | Description |
|---|---|---|
| `nat_type` | `"gateway"` | `"gateway"` = NAT Gateway (managed, ~$32/month). `"instance"` = NAT Instance (self-managed, ~$7/month). |
| `nat_instance_type` | `"t3.micro"` | EC2 instance type for the NAT instance. Only used when `nat_type = "instance"`. |

Provide all values in a `terraform.tfvars` file to avoid interactive prompts entirely:

```hcl
# Required
aws_region   = "ap-south-1"
cluster_name = "honey-store-prod"
vpc_cidr     = "10.0.0.0/16"
ssh_key      = "my-ec2-key"

# Optional — defaults shown. Change nat_type to "instance" for a cheaper NAT.
nat_type          = "gateway"
nat_instance_type = "t3.micro"
```

> **Never commit `terraform.tfvars` to version control if it contains sensitive values.**

---

## CIDR Planning (Multi-Cluster)

If you deploy more than one cluster in the same AWS account and region, each cluster **must** use a different `vpc_cidr`. Overlapping CIDRs prevent VPC peering between clusters.

Recommended allocation — increment the second octet for each new cluster:

| Cluster | `vpc_cidr` | Private Subnets | Public Subnets |
|---|---|---|---|
| Cluster 1 | `10.0.0.0/16` | 10.0.0.0/19, 10.0.32.0/19 | 10.0.64.0/19, 10.0.96.0/19 |
| Cluster 2 | `10.1.0.0/16` | 10.1.0.0/19, 10.1.32.0/19 | 10.1.64.0/19, 10.1.96.0/19 |
| Cluster 3 | `10.2.0.0/16` | 10.2.0.0/19, 10.2.32.0/19 | 10.2.64.0/19, 10.2.96.0/19 |

Subnet CIDRs are computed automatically from `vpc_cidr` using `cidrsubnet()` — you only need to change `vpc_cidr`.

Terraform will automatically detect conflicts and refuse to proceed (see [17-cidr-check.tf](#17-cidr-checktf--cidr-conflict-guard)).

---

## Usage

```bash
# 1. Initialise — downloads the aws, helm, tls, and null providers
terraform init

# 2. Plan — shows what will be created and prints CIDR suggestions
terraform plan

# 3. Apply — creates all resources (~15-20 minutes)
terraform apply

# To destroy everything
terraform destroy
```

**Selecting NAT type at the command line (without a tfvars file):**

```bash
# Use a NAT Gateway (default — managed by AWS)
terraform plan -var="nat_type=gateway"

# Use a NAT Instance (cheaper, self-managed)
terraform plan -var="nat_type=instance" -var="nat_instance_type=t3.small"
```

After a successful apply, your `~/.kube/config` is updated automatically. Verify with:

```bash
kubectl get nodes
```

---

## Step-by-Step Walkthrough

Terraform does not execute files in filename order. It builds a dependency graph and runs resources in parallel where possible. The sections below describe the logical execution sequence.

---

### `0-provider.tf` — Foundation

**What it does:**
This file is read first by Terraform before any resources are created or any AWS calls are made. It defines three things:

**1. Variables (4 required inputs):**

- `aws_region` — Passed into the AWS provider so every resource lands in the right region.
- `cluster_name` — Used as a name prefix on every resource across all files. This is what allows multiple clusters to coexist in the same account without name conflicts.
- `vpc_cidr` — The IP space for the entire cluster. All subnet CIDRs are derived from this.
- `ssh_key` — Name of an EC2 key pair already existing in your account. Used to enable SSH access to worker nodes.

**2. Provider configuration:**

```hcl
provider "aws" {
  region = var.aws_region
}
```

This single block wires your chosen region into every AWS API call made across all files. Without it, Terraform would not know where to create resources.

**3. Required providers (downloaded during `terraform init`):**

| Provider | Version | Purpose |
|---|---|---|
| `hashicorp/aws` | `~> 5.0` | All AWS resources — VPC, EKS, IAM, EFS, etc. |
| `hashicorp/helm` | `~> 2.0` | Deploy Helm charts into the cluster |
| `hashicorp/tls` | `~> 4.0` | Read TLS certificates for the OIDC provider setup |
| `hashicorp/null` | `~> 3.0` | Powers `null_resource` used to run `aws eks update-kubeconfig` locally |

The `~> 5.0` constraint means any `5.x` version is accepted, but `6.0` is not — protecting against breaking changes.

**4. Optional variables (with defaults — no interactive prompt):**

- `nat_type` (default `"gateway"`) — choose between `"gateway"` (NAT Gateway) or `"instance"` (NAT Instance). Validated: any other value fails immediately.
- `nat_instance_type` (default `"t3.micro"`) — only used when `nat_type = "instance"`.

---

### `17-cidr-check.tf` — CIDR Conflict Guard

**What it does:**
Before creating any resources, Terraform queries AWS for every VPC currently deployed in your account and region. It then checks whether your chosen `vpc_cidr` is already in use and either proceeds or aborts with helpful suggestions.

**Step 1 — Query existing VPCs:**
```
data "aws_vpcs"        → fetches IDs of all VPCs in this account + region
data "aws_vpc"         → fetches CIDR block for each VPC ID (using for_each)
```

**Step 2 — Compute locals:**
```
existing_cidrs  → flat list of all CIDRs currently in use
candidate_cidrs → 10.0.0.0/16 through 10.9.0.0/16
available_cidrs → candidates minus the ones already taken
top_suggestions → first 3 available ones (shown in messages)
```

**Step 3 — Output (visible during `terraform plan`):**

The `vpc_cidr_helper` output prints immediately during planning so you can see what's available before choosing:

```
vpc_cidr_helper = <<-EOT
  CIDRs already in use : [10.0.0.0/16, 172.31.0.0/16]
  Free suggestions     : 10.1.0.0/16, 10.2.0.0/16, 10.3.0.0/16
EOT
```

**Step 4 — Precondition on the VPC resource (`1-vpc.tf`):**

If your chosen CIDR is already taken, planning is aborted immediately with this error:

```
Error: Resource precondition failed
  '10.0.0.0/16' is already used by an existing VPC in this region.
  CIDRs in use : [10.0.0.0/16, 172.31.0.0/16]
  Try one of   : 10.1.0.0/16, 10.2.0.0/16, 10.3.0.0/16
```

**Nothing gets created** if this check fails. It fires during both `terraform plan` and `terraform apply`.

---

### `1-vpc.tf` — VPC

**What it creates:** One VPC — the private network that contains everything else.

- CIDR block is set to `var.vpc_cidr`
- `enable_dns_support = true` and `enable_dns_hostnames = true` are both required for EFS (Elastic File System) to resolve its mount target hostnames
- Tagged `<cluster_name>-vpc`
- Contains the precondition from `17-cidr-check.tf` that guards against CIDR conflicts

Everything in this project — subnets, nodes, load balancers — lives inside this VPC. Nothing else can be created until this exists.

---

### `2-igw.tf` — Internet Gateway

**What it creates:** An Internet Gateway attached to the VPC.

- Tagged `<cluster_name>-igw`
- The IGW is what gives the public subnets a two-way connection to the internet
- Private subnets do **not** use the IGW directly — they route through the NAT Gateway instead
- Without this, nothing in the cluster could reach the internet (nodes couldn't pull images, load balancers couldn't receive traffic)

---

### `3-subnets.tf` — Subnets

**What it creates:** 4 subnets across 2 Availability Zones.

Subnet CIDRs are computed automatically from `var.vpc_cidr` using `cidrsubnet()`. You never need to hardcode them:

| Subnet | Formula | Result (for 10.0.0.0/16) | AZ | Purpose |
|---|---|---|---|---|
| `private-subnet-a` | `cidrsubnet(vpc_cidr, 3, 0)` | 10.0.0.0/19 | AZ[0] | EKS nodes, internal LBs |
| `private-subnet-b` | `cidrsubnet(vpc_cidr, 3, 1)` | 10.0.32.0/19 | AZ[1] | EKS nodes, internal LBs |
| `public-subnet-a`  | `cidrsubnet(vpc_cidr, 3, 2)` | 10.0.64.0/19 | AZ[0] | NAT gateway, public LBs |
| `public-subnet-b`  | `cidrsubnet(vpc_cidr, 3, 3)` | 10.0.96.0/19 | AZ[1] | Public LBs |

If you use `10.1.0.0/16` for a second cluster, all subnet CIDRs automatically become `10.1.x.x` — no manual calculation needed.

**Kubernetes tags on subnets:**
- `kubernetes.io/role/internal-elb = 1` (private) — tells the AWS LB Controller to place internal load balancers here
- `kubernetes.io/role/elb = 1` (public) — tells the AWS LB Controller to place internet-facing load balancers here
- `kubernetes.io/cluster/<cluster_name> = owned` — marks these subnets as belonging to this cluster

---

### `4-nat.tf` — NAT Gateway / NAT Instance

**What it creates:** One of two options depending on `var.nat_type`. All resources use `count` so only the chosen type is created — the other is completely skipped.

#### Option A — NAT Gateway (`nat_type = "gateway"`, default)

This is the managed, zero-maintenance option. AWS handles availability and patching.

**Elastic IP (`<cluster_name>-nat-eip`):**
- A static public IP reserved for the NAT Gateway
- `domain = "vpc"` — current syntax replacing the deprecated `vpc = true`

**NAT Gateway (`<cluster_name>-nat`):**
- Placed in `public-subnet-a` so it has IGW access
- All outbound internet traffic from private subnets routes through it
- `depends_on = [aws_internet_gateway.igw]` — ensures IGW is ready first
- Approximate cost: **~$32/month** + $0.045 per GB of data processed

#### Option B — NAT Instance (`nat_type = "instance"`)

A self-managed EC2 instance that performs the same job as a NAT Gateway at lower cost. Requires manual intervention if the instance stops.

**AMI:** Latest Amazon Linux 2 (`amzn2-ami-hvm-*-x86_64-gp2`) — auto-selected at plan time via `data "aws_ami"`.

**Security Group (`<cluster_name>-nat-instance-sg`):**
- Inbound: all traffic from the VPC CIDR (private subnet nodes route through it)
- Outbound: all traffic to `0.0.0.0/0`

**EC2 Instance (`<cluster_name>-nat-instance`):**
- Instance type set by `var.nat_instance_type` (default `t3.micro`)
- Placed in `public-subnet-a` with a public IP
- `source_dest_check = false` — **critical**: without this the instance drops all forwarded packets
- `user_data` script on boot:
  1. Enables kernel IP forwarding (`net.ipv4.ip_forward = 1`)
  2. Adds an iptables `MASQUERADE` rule — rewrites outbound packet source IPs to the instance's public IP
  3. Persists the iptables rules across reboots via `iptables-services`
- Approximate cost: **~$7.50/month** for `t3.micro`, **~$15/month** for `t3.small`

**Choosing between them:**

| | NAT Gateway | NAT Instance |
|---|---|---|
| Cost | ~$32/month + data | ~$7–15/month flat |
| Maintenance | None (AWS managed) | You manage it |
| Availability | AWS HA within AZ | Single point of failure |
| Throughput | Up to 100 Gbps | Limited by instance size |
| Best for | Production | Dev / cost-sensitive |

To select at plan time: `terraform plan -var="nat_type=instance" -var="nat_instance_type=t3.small"`

---

### `5-routes.tf` — Route Tables

**What it creates:** 2 route tables, 4 subnet associations, and 1 conditional default route.

**Private Route Table (`<cluster_name>-private-rt`):**
- The table itself has no inline route — the default route is managed as a separate `aws_route` resource so it can be conditionally pointed at either the NAT Gateway or the NAT Instance:
  - `aws_route.private_nat_gateway` — created when `nat_type = "gateway"`, routes `0.0.0.0/0` → NAT Gateway ID
  - `aws_route.private_nat_instance` — created when `nat_type = "instance"`, routes `0.0.0.0/0` → NAT instance's primary network interface ID
- Associated with: `private-subnet-a`, `private-subnet-b`
- Effect: nodes can initiate outbound internet connections but cannot be reached directly from the internet

**Public Route Table (`<cluster_name>-public-rt`):**
- Default route: `0.0.0.0/0` → Internet Gateway (always — public subnets are not affected by `nat_type`)
- Associated with: `public-subnet-a`, `public-subnet-b`
- Effect: resources in these subnets have full two-way internet access — load balancers live here

---

### `6-eks.tf` — EKS Cluster

**What it creates:** An IAM role, a Kubernetes control plane, and a local kubeconfig update. Three steps in sequence:

**Step 1 — IAM Role (`eks-cluster-<cluster_name>`):**
- Allows the EKS service (`eks.amazonaws.com`) to assume this role
- `AmazonEKSClusterPolicy` is attached — gives EKS permission to manage ENIs, security groups, load balancers, and other AWS resources on your behalf

**Step 2 — EKS Cluster:**
- Creates the Kubernetes control plane (the master nodes are fully managed by AWS — you never see or pay for them directly)
- No `version` is specified → AWS automatically uses the **latest available Kubernetes version**
- `lifecycle { ignore_changes = [version] }` — prevents Terraform from trying to change the version on subsequent `plan`/`apply` runs
- Public API endpoint enabled (`0.0.0.0/0`) — the `kubectl` API is reachable from the internet. Restrict `public_access_cidrs` to your IP/VPN in production
- The control plane is placed across all 4 subnets for redundancy
- AWS automatically creates a **cluster security group** used by both the control plane and nodes

**Step 3 — `update_kubeconfig` (local-exec):**
- Runs on your local machine after the cluster is ready:
  ```bash
  aws eks update-kubeconfig --name <cluster_name> --region <aws_region>
  ```
- Updates `~/.kube/config` so `kubectl` works immediately after apply completes

---

### `15-node-group.tf` — EC2 Node Group

**What it creates:** An IAM role with 3 policy attachments and a managed EC2 node group. Waits for the EKS cluster to be ready.

**IAM Role (`eks-node-group-<cluster_name>`):**
- Allows EC2 instances to assume this role
- 3 policies attached:

| Policy | Purpose |
|---|---|
| `AmazonEKSWorkerNodePolicy` | Lets the node register with the EKS cluster |
| `AmazonEKS_CNI_Policy` | Lets the VPC CNI plugin assign pod IPs from the VPC CIDR |
| `AmazonEC2ContainerRegistryReadOnly` | Lets nodes pull container images from ECR |

**Node Group (`<cluster_name>-default-node-group`):**
- Instance type: `t3.medium` (2 vCPU, 4GB RAM)
- Starts with **2 nodes**, scales between 1 and 4
- Placed in **private subnets only** — nodes have no public IPs and cannot be directly reached from the internet
- Outbound internet access goes through the NAT Gateway (for pulling images)
- SSH access enabled via `var.ssh_key` using the `remote_access` block
- Nodes automatically register themselves with the EKS cluster on boot

---

### `10-iam-oidc.tf` — OIDC Provider

**What it creates:** An IAM OIDC Identity Provider. Runs in parallel with the node group since both only require the EKS cluster.

**Why this is needed:**
By default, pods have no AWS identity. OIDC enables **IRSA (IAM Roles for Service Accounts)** — pods can assume AWS IAM roles without hardcoded credentials. This is how the Load Balancer Controller gets permission to create ALBs, and how your own apps can assume roles to access S3, DynamoDB, etc.

**Step 1 — Fetch TLS Certificate:**
```hcl
data "tls_certificate" "eks" {
  url = aws_eks_cluster.cluster.identity[0].oidc[0].issuer
}
```
Terraform reaches out to the cluster's OIDC issuer URL and downloads its TLS certificate. It extracts the SHA1 thumbprint. This thumbprint is used by AWS to verify it is communicating with your actual EKS cluster and not an impersonator.

**Step 2 — Register OIDC Provider:**
- Creates an IAM OIDC provider in your AWS account
- Points at your cluster's unique OIDC URL
- AWS will now trust JWT tokens signed by this OIDC provider, allowing pods to exchange them for temporary AWS credentials

---

### `7-kube-system-profile.tf` — EKS Add-ons

**What it creates:** 3 EKS managed add-ons. Waits for the node group (nodes must exist before add-ons can run). No version is pinned — AWS installs the version compatible with your cluster's Kubernetes version automatically.

**Why `resolve_conflicts_on_create = "OVERWRITE"` is set on all three:**
When EKS creates a new cluster it automatically pre-installs `coredns`, `kube-proxy`, and `vpc-cni` as plain Kubernetes components (not as managed addons). When Terraform then tries to create the managed addon versions, AWS returns a conflict error unless you explicitly tell it to take over. `OVERWRITE` instructs AWS to adopt and replace the existing component with the managed addon version. Without this, all three addon resources would fail on first apply.

**`vpc-cni`:**
- The VPC Container Network Interface plugin
- Gives every pod its own IP address directly from the VPC CIDR (pods are first-class VPC citizens)
- Enables pod-to-pod communication across nodes and allows direct access to pods from within the VPC

**`kube-proxy`:**
- Runs on every node
- Maintains network rules (iptables/ipvs) that implement Kubernetes Services
- When traffic hits a Service ClusterIP, kube-proxy routes it to the correct pod

**`coredns`:**
- The in-cluster DNS server
- Resolves Kubernetes service names like `my-service.default.svc.cluster.local` to their ClusterIPs
- Without this, pods cannot discover each other by service name

---

### `13-efs.tf` — Elastic File System

**What it creates:** An EFS file system and 2 mount targets. Runs in parallel with add-ons.

**EFS File System (`<cluster_name>-efs`):**
- `creation_token = "<cluster_name>-efs"` — a unique idempotency key so duplicate file systems are never accidentally created
- `performance_mode = generalPurpose` — suitable for most workloads
- `throughput_mode = bursting` — throughput scales with storage size
- `encrypted = true` — data at rest is encrypted

**2 Mount Targets (one per private subnet):**
- One in `private-subnet-a` (AZ 0)
- One in `private-subnet-b` (AZ 1)
- Uses the EKS cluster security group — pods in the cluster can mount EFS without additional security group rules
- Having a mount target in each AZ means pods can mount EFS regardless of which AZ they land on, with no cross-AZ latency

EFS provides **shared persistent storage** — multiple pods on different nodes can read and write the same files simultaneously. Data survives pod restarts and node replacements.

---

### `11-iam-lb-controller.tf` — LB Controller IAM

**What it creates:** An IAM trust policy, role, and policy for the AWS Load Balancer Controller. Waits for the OIDC provider.

**Step 1 — Trust Policy (OIDC-scoped):**
The trust policy uses a precise `StringEquals` condition:
```
system:serviceaccount:default:aws-load-balancer-controller
```
This means **only** the Kubernetes service account named `aws-load-balancer-controller` in the `default` namespace can assume this IAM role. No other pod, user, or service can assume it. This is IRSA in action.

**Step 2 — IAM Role (`aws-load-balancer-controller-<cluster_name>`):**
- The role the controller's pod assumes at runtime
- Scoped with `<cluster_name>` suffix so multiple clusters in the same account each get their own role without conflicts

**Step 3 — IAM Policy (`AWSLoadBalancerController-<cluster_name>`):**
- Created from the `AWSLoadBalancerController.json` file using `file()`
- Contains the complete permission set the controller needs (see next section)
- Scoped with `<cluster_name>` suffix for the same reason

**Step 4 — Policy Attachment:**
Attaches the policy to the role, completing the permission setup.

**Output:**
```
aws_load_balancer_controller_role_arn = "arn:aws:iam::123456789:role/aws-load-balancer-controller-honey-store-prod"
```

---

### `AWSLoadBalancerController.json` — LB Policy

This is not a Terraform file. It is an IAM policy JSON document referenced by `11-iam-lb-controller.tf` via `file("./AWSLoadBalancerController.json")`. It must be present in this directory when you run Terraform.

It is the official AWS-published policy that grants the Load Balancer Controller exactly what it needs:

| Permission Group | What it allows |
|---|---|
| `elasticloadbalancing:*` | Create, modify, delete ALBs, NLBs, target groups, listeners, and rules |
| `ec2:Describe*` | Read VPCs, subnets, security groups, AZs — so the controller knows where to place LBs |
| `ec2:*SecurityGroup*` | Create and manage security groups for the load balancers it provisions |
| `acm:ListCertificates` | Look up SSL/TLS certificates to attach to HTTPS listeners |
| `iam:CreateServiceLinkedRole` | Create the ELB service-linked role if it doesn't already exist |
| `waf-regional:*`, `wafv2:*` | Attach WAF web ACLs to load balancers |
| `shield:*` | Integration with AWS Shield for DDoS protection |

---

### `9-metrics-server.tf` — Metrics Server

**What it creates:** A Helm release for the Kubernetes Metrics Server. Waits for the node group.

**Helm Provider configuration:**
```hcl
provider "helm" {
  kubernetes {
    host                   = aws_eks_cluster.cluster.endpoint
    cluster_ca_certificate = base64decode(...)
    exec {
      args    = ["eks", "get-token", "--cluster-name", ..., "--region", var.aws_region]
      command = "aws"
    }
  }
}
```
Terraform authenticates to the cluster by running `aws eks get-token` behind the scenes, getting a short-lived token. The `--region` flag ensures this works correctly regardless of your AWS CLI default region.

**Metrics Server (`kube-system` namespace, chart version `3.8.2`):**
- Runs as a deployment inside the cluster
- Scrapes CPU and memory usage from the kubelet on every node every 15 seconds
- Required for:
  - `kubectl top pods` and `kubectl top nodes` to work
  - Horizontal Pod Autoscaler (HPA) to scale pods based on CPU/memory
  - Vertical Pod Autoscaler (VPA) recommendations

---

### `12-lb-controller.tf` — AWS Load Balancer Controller

**What it creates:** A Helm release for the AWS Load Balancer Controller. Waits for the node group.

This controller is the bridge between Kubernetes and AWS load balancing services:

- When you create a Kubernetes `Ingress` → controller creates an **AWS ALB** (Application Load Balancer)
- When you create a `Service` of type `LoadBalancer` → controller creates an **AWS NLB** (Network Load Balancer)

**Key configuration values passed in:**

| Setting | Value | Why |
|---|---|---|
| `clusterName` | `var.cluster_name` | Controller needs to know which cluster's resources to manage |
| `region` | `var.aws_region` | Required to make AWS API calls in the correct region |
| `vpcId` | VPC ID | Controller needs to know which VPC to place load balancers in |
| `serviceAccount.annotations` | LB controller IAM role ARN | Links the pod's service account to the IAM role via IRSA |
| `replicaCount` | `1` | Single replica (increase to 2 for high availability in production) |

---

## Full Execution Order

```
terraform apply
│
├── READ  0-provider.tf       → download aws/helm/tls/null providers, prompt 4 required variables
│                               nat_type + nat_instance_type use defaults (no prompt)
│
├── READ  17-cidr-check.tf    → query existing VPCs, compute free CIDRs, print suggestions
│         └── GUARD: if vpc_cidr conflicts → ABORT with error + suggestions
│
├── CREATE 1-vpc.tf            VPC
│   │
│   ├── CREATE 2-igw.tf        Internet Gateway
│   │
│   ├── CREATE 3-subnets.tf    4 subnets (2 private, 2 public across 2 AZs)
│   │   │
│   │   └── CREATE 4-nat.tf    [if nat_type="gateway"] EIP + NAT Gateway
│   │   │                      [if nat_type="instance"] AMI lookup + SG + EC2 instance
│   │   │
│   │   └── CREATE 5-routes.tf    private RT + public RT + 4 associations
│   │                             [if nat_type="gateway"] aws_route → NAT Gateway
│   │                             [if nat_type="instance"] aws_route → NAT Instance ENI
│   │
│   └── CREATE 6-eks.tf        IAM role → attach policy → EKS cluster → update_kubeconfig
│       │                       (update_kubeconfig runs: aws eks update-kubeconfig --region <aws_region>)
│       │
│       ├── CREATE 15-node-group.tf   IAM role → 3 policies → EC2 node group (private subnets)
│       │   │
│       │   └── CREATE 7-kube-system-profile.tf   coredns + kube-proxy + vpc-cni add-ons
│       │   │                                      (all with resolve_conflicts_on_create = OVERWRITE)
│       │   ├── CREATE 9-metrics-server.tf         Helm: metrics-server (kube-system)
│       │   │
│       │   └── CREATE 12-lb-controller.tf          Helm: aws-load-balancer-controller (default)
│       │
│       ├── CREATE 10-iam-oidc.tf     TLS cert fetch → IAM OIDC provider
│       │   │
│       │   └── CREATE 11-iam-lb-controller.tf     IAM role + policy (reads JSON) + attachment
│       │
│       └── CREATE 13-efs.tf          EFS filesystem + 2 mount targets (private subnets)
```

---

## Final State

After a successful `terraform apply`, your AWS account will have:

```
AWS Region
└── VPC (<cluster_name>-vpc)  CIDR: <vpc_cidr>
    │
    ├── public-subnet-a  ──┐
    ├── public-subnet-b  ──┤──► Internet Gateway ──► internet
    │                      │
    ├── private-subnet-a ──┤──► NAT Gateway  (nat_type="gateway") ──► internet (outbound only)
    ├── private-subnet-b ──┘    NAT Instance (nat_type="instance")
    │
    ├── EKS Control Plane (managed by AWS, no cost for the nodes)
    │   └── Kubernetes API server (public endpoint)
    │
    ├── EC2 Node Group  (2x t3.medium in private subnets, scales 1-4)
    │   ├── vpc-cni addon       pod networking
    │   ├── kube-proxy addon    service networking
    │   ├── coredns addon       in-cluster DNS
    │   └── metrics-server      CPU/memory metrics
    │
    ├── AWS Load Balancer Controller
    │   └── watches Ingress resources → provisions ALBs automatically
    │
    └── EFS File System (<cluster_name>-efs)
        ├── Mount target in private-subnet-a
        └── Mount target in private-subnet-b
```

**IAM resources created:**
- `eks-cluster-<cluster_name>` — EKS control plane role
- `eks-node-group-<cluster_name>` — EC2 node role
- `aws-load-balancer-controller-<cluster_name>` — LB controller role
- `AWSLoadBalancerController-<cluster_name>` — LB controller policy
- IAM OIDC Identity Provider (enables IRSA for all service accounts)

Your `~/.kube/config` is updated and `kubectl` is ready to use:

```bash
kubectl get nodes          # see your EC2 nodes
kubectl top nodes          # see CPU/memory (via metrics-server)
kubectl get pods -A        # see all running pods across namespaces
```

---

## Multi-Cluster CIDR Reference

Keep a record of assigned CIDRs to avoid conflicts. Update this table as clusters are created:

| Cluster Name | Region | `vpc_cidr` | Deployed By | Date |
|---|---|---|---|---|
| honey-store-prod | ap-south-1 | 10.0.0.0/16 | | |
| honey-store-staging | ap-south-1 | 10.1.0.0/16 | | |
| honey-store-dev | ap-south-1 | 10.2.0.0/16 | | |

> Terraform will automatically block duplicate CIDRs via the precondition in `1-vpc.tf`, but this table serves as a human-readable record for planning purposes.
