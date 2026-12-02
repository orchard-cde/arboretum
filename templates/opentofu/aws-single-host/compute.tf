data "aws_ssm_parameter" "ubuntu_ami" {
  name = "/aws/service/canonical/ubuntu/server/${var.ubuntu_release}/stable/current/${var.instance_arch}/hvm/ebs-gp3/ami-id"
}

resource "aws_launch_template" "this" {
  name_prefix   = "${local.name_prefix}-"
  image_id      = data.aws_ssm_parameter.ubuntu_ami.value
  instance_type = var.instance_type

  iam_instance_profile {
    arn = aws_iam_instance_profile.this.arn
  }

  vpc_security_group_ids = [aws_security_group.instance.id]

  metadata_options {
    http_tokens   = "required" # IMDSv2 only
    http_endpoint = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size = var.root_volume_gb
      volume_type = "gp3"
      encrypted   = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user-data.sh.tftpl", {
    region            = var.region
    bundle_bucket     = aws_s3_bucket.bundle.id
    bundle_key        = aws_s3_object.bundle.key
    db_password_param = aws_ssm_parameter.db_password.name
    rds_address       = aws_db_instance.this.address
    rds_port          = aws_db_instance.this.port
    db_name           = var.db_name
    db_username       = var.db_username
    trellis_version   = var.trellis_version
    canopy_version    = var.canopy_version
    public_origin     = local.public_origin
    public_host       = local.public_host

    enable_aws_nursery     = var.enable_aws_nursery
    seedling_ssh_key_param = var.enable_aws_nursery ? aws_ssm_parameter.seedling_ssh_key[0].name : ""
    seedling_ami_id        = var.enable_aws_nursery ? local.seedling_ami_id : ""
    seedling_key_pair_name = var.enable_aws_nursery ? aws_key_pair.orchard[0].key_name : ""
    seedling_sg_id         = var.enable_aws_nursery ? aws_security_group.seedling[0].id : ""
    seedling_subnet_id     = var.enable_aws_nursery ? local.seedling_subnet_id : ""
    seedling_ip_mode       = var.seedling_ip_mode
    seedling_ssh_key_path  = "/opt/orchard/.ssh/orchard_ed25519"
    seedling_public_key    = var.enable_aws_nursery ? trimspace(tls_private_key.orchard[0].public_key_openssh) : ""
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = merge(local.common_tags, { Name = "${local.name_prefix}-instance" })
  }

  tags = local.common_tags
}

resource "aws_autoscaling_group" "this" {
  name_prefix         = "${local.name_prefix}-"
  min_size            = 1
  max_size            = 1
  desired_capacity    = 1
  vpc_zone_identifier = local.subnet_ids
  target_group_arns   = [aws_lb_target_group.this.arn]

  health_check_type         = "ELB"
  health_check_grace_period = 300

  launch_template {
    id      = aws_launch_template.this.id
    version = "$Latest"
  }

  # Roll the instance when the bundle (and thus user_data) changes.
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 0
    }
  }

  tag {
    key                 = "Name"
    value               = "${local.name_prefix}-instance"
    propagate_at_launch = true
  }

  dynamic "tag" {
    for_each = local.common_tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }
}
