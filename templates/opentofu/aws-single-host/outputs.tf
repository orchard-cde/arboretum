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
  value       = var.record_name != null ? "https://${var.record_name}" : (var.certificate_arn != null ? "https://${aws_lb.this.dns_name}" : "http://${aws_lb.this.dns_name}")
}

output "rds_endpoint" {
  description = "RDS endpoint (host:port)."
  value       = aws_db_instance.this.endpoint
}

output "bundle_bucket" {
  description = "S3 bucket holding the Ansible bootstrap bundle."
  value       = aws_s3_bucket.bundle.id
}

# Restored in Task 9: ASG creation
# output "asg_name" {
#   description = "Auto Scaling Group name."
#   value       = aws_autoscaling_group.this.name
# }
