output "region" {
  description = "AWS region."
  value       = var.region
}

output "alb_dns_name" {
  description = "Public DNS name of the ALB."
  value       = aws_lb.this.dns_name
}

output "app_url" {
  description = "URL to reach Orchard."
  value       = local.public_origin
}

output "rds_endpoint" {
  description = "RDS endpoint (host:port)."
  value       = aws_db_instance.this.endpoint
}

output "bundle_bucket" {
  description = "S3 bucket holding the Ansible bootstrap bundle."
  value       = aws_s3_bucket.bundle.id
}

output "asg_name" {
  description = "Auto Scaling Group name."
  value       = aws_autoscaling_group.this.name
}

output "seedling_key_pair_name" {
  description = "EC2 key pair name for nursery seedlings (empty when the nursery is disabled)."
  value       = var.enable_aws_nursery ? aws_key_pair.orchard[0].key_name : ""
}

output "seedling_subnet_id" {
  description = "Private subnet id used for nursery seedlings (empty when the nursery is disabled)."
  value       = local.seedling_subnet_id != null ? local.seedling_subnet_id : ""
}

output "nursery_setup_commands" {
  description = "Run these once, as a signed-in user, to add the EC2 nursery (empty when the nursery is disabled)."
  value = var.enable_aws_nursery ? join("\n", [
    "export ORCHARD_SERVER_URL=${local.public_origin}",
    "trowel login",
    join(" ", [
      "trowel provider add aws-ec2 --name aws",
      "--region ${var.region}",
      "--ami-id ${nonsensitive(local.seedling_ami_id)}",
      "--key-pair-name ${aws_key_pair.orchard[0].key_name}",
      "--security-group-id ${aws_security_group.seedling[0].id}",
      "--subnet-id ${local.seedling_subnet_id}",
      "--ip-mode ${var.seedling_ip_mode}",
      "--ssh-key-path /opt/orchard/.ssh/orchard_ed25519",
    ]),
    "trowel provider default aws",
  ]) : ""
}
