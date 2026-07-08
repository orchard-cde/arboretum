# AWS EC2 nursery: seedling AMI, keypair, security group, and the EC2
# permissions Trellis needs to provision seedlings. Everything is gated on
# var.enable_aws_nursery.

locals {
  seedling_ami_id = var.enable_aws_nursery ? (
    var.seedling_ami_id != null ? var.seedling_ami_id : data.aws_ssm_parameter.seedling_ami[0].value
  ) : null
}

# Seedlings use the default t3.* instance-type-mapping (x86_64), so resolve an
# amd64 AMI for the same latest-LTS release the host tracks (var.ubuntu_release).
data "aws_ssm_parameter" "seedling_ami" {
  count = var.enable_aws_nursery && var.seedling_ami_id == null ? 1 : 0

  name = "/aws/service/canonical/ubuntu/server/${var.ubuntu_release}/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

# One keypair is both the EC2 key pair and Trellis's SSH identity to seedlings.
# Like random_password.db, the private key lives in state — treat state as
# sensitive (documented in the guide).
resource "tls_private_key" "orchard" {
  count = var.enable_aws_nursery ? 1 : 0

  algorithm = "ED25519"
}

resource "aws_key_pair" "orchard" {
  count = var.enable_aws_nursery ? 1 : 0

  key_name   = "${local.name_prefix}-seedling"
  public_key = trimspace(tls_private_key.orchard[0].public_key_openssh)
  tags       = local.common_tags

  lifecycle {
    precondition {
      condition     = local.create_network || var.seedling_subnet_id != null
      error_message = "When bringing your own vpc_id with enable_aws_nursery=true, set seedling_subnet_id to a private subnet for seedlings."
    }
  }
}

resource "aws_ssm_parameter" "seedling_ssh_key" {
  count = var.enable_aws_nursery ? 1 : 0

  name        = "/${local.name_prefix}/seedling_ssh_key"
  description = "Orchard nursery SSH private key (Trellis -> seedlings)"
  type        = "SecureString"
  value       = tls_private_key.orchard[0].private_key_openssh
  tags        = local.common_tags
}

# Seedlings: inbound SSH only from the Trellis instance SG; egress open (-> NAT).
resource "aws_security_group" "seedling" {
  count = var.enable_aws_nursery ? 1 : 0

  name_prefix = "${local.name_prefix}-seedling-"
  description = "Orchard nursery seedlings"
  vpc_id      = local.vpc_id
  tags        = merge(local.common_tags, { Name = "${local.name_prefix}-seedling" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "seedling_ssh_from_instance" {
  count = var.enable_aws_nursery ? 1 : 0

  security_group_id            = aws_security_group.seedling[0].id
  referenced_security_group_id = aws_security_group.instance.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
}

resource "aws_vpc_security_group_egress_rule" "seedling_egress" {
  count = var.enable_aws_nursery ? 1 : 0

  security_group_id = aws_security_group.seedling[0].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# EC2 permissions for the nursery + read the seedling SSH key from SSM.
# RunInstances is broad (resource "*") for MVP; tighten with tag conditions later.
data "aws_iam_policy_document" "nursery" {
  count = var.enable_aws_nursery ? 1 : 0

  statement {
    sid = "NurseryEc2"
    actions = [
      "ec2:RunInstances",
      "ec2:DescribeInstances",
      "ec2:TerminateInstances",
      "ec2:StartInstances",
      "ec2:DescribeRegions",
      "ec2:CreateTags",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "ReadSeedlingKey"
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.seedling_ssh_key[0].arn]
  }
}

resource "aws_iam_role_policy" "nursery" {
  count = var.enable_aws_nursery ? 1 : 0

  name_prefix = "${local.name_prefix}-nursery-"
  role        = aws_iam_role.instance.id
  policy      = data.aws_iam_policy_document.nursery[0].json
}
