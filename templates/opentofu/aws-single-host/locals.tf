locals {
  create_network = var.vpc_id == null
  vpc_id         = local.create_network ? aws_vpc.this[0].id : var.vpc_id
  subnet_ids     = local.create_network ? aws_subnet.public[*].id : var.subnet_ids

  create_seedling_network = local.create_network && var.enable_aws_nursery
  seedling_subnet_id = var.enable_aws_nursery ? (
    local.create_network ? aws_subnet.private[0].id : var.seedling_subnet_id
  ) : null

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
