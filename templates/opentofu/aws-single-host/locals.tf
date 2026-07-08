locals {
  create_network = var.vpc_id == null
  vpc_id         = local.create_network ? aws_vpc.this[0].id : var.vpc_id
  subnet_ids     = local.create_network ? aws_subnet.public[*].id : var.subnet_ids

  name_prefix = var.name_prefix

  common_tags = merge(
    {
      Project   = "orchard"
      Component = "arboretum-aws-single-host"
      ManagedBy = "opentofu"
    },
    var.tags,
  )
}
