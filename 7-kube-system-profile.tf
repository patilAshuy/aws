# EKS managed add-ons — versions are omitted so AWS installs the default
# version compatible with the cluster's Kubernetes version automatically.

resource "aws_eks_addon" "coredns" {
  cluster_name = aws_eks_cluster.cluster.name
  addon_name   = "coredns"

  # EKS pre-installs coredns as a Kubernetes component on every new cluster.
  # OVERWRITE tells AWS to adopt and replace it with the managed addon version.
  resolve_conflicts_on_create = "OVERWRITE"

  depends_on = [aws_eks_node_group.default]
}

resource "aws_eks_addon" "kube_proxy" {
  cluster_name = aws_eks_cluster.cluster.name
  addon_name   = "kube-proxy"

  # Same reason as coredns — pre-installed, needs OVERWRITE to become managed.
  resolve_conflicts_on_create = "OVERWRITE"

  depends_on = [aws_eks_node_group.default]
}

resource "aws_eks_addon" "vpc_cni" {
  cluster_name = aws_eks_cluster.cluster.name
  addon_name   = "vpc-cni"

  # Same reason as coredns — pre-installed, needs OVERWRITE to become managed.
  resolve_conflicts_on_create = "OVERWRITE"

  depends_on = [aws_eks_node_group.default]
}
