variable "region" {
  description = "AWS region to deploy into."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for resource names and the Name tag."
  type        = string
  default     = "orchard"
}

variable "vpc_id" {
  description = "Bring-your-own VPC id. Leave null to create a minimal VPC."
  type        = string
  default     = null
}

variable "subnet_ids" {
  description = "Bring-your-own subnet ids (>= 2, in different AZs). Required when vpc_id is set; ignored when creating a VPC."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.subnet_ids) == 0 || length(var.subnet_ids) >= 2
    error_message = "Provide at least two subnet_ids (in different AZs) for the ALB and RDS subnet group, or leave empty to create a VPC."
  }
}

variable "vpc_cidr" {
  description = "CIDR for the created VPC (create-network path only)."
  type        = string
  default     = "10.0.0.0/16"
}

variable "web_ingress_cidr" {
  description = "CIDR allowed to reach the ALB on 80/443."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type (arm64/Graviton)."
  type        = string
  default     = "t4g.large"
}

variable "ubuntu_release" {
  description = "Ubuntu release for the Canonical SSM AMI lookup."
  type        = string
  default     = "26.04"
}

variable "instance_arch" {
  description = "AMI architecture segment for the Canonical SSM path (arm64 or amd64)."
  type        = string
  default     = "arm64"
}

variable "root_volume_gb" {
  description = "Root EBS volume size in GiB."
  type        = number
  default     = 30
}

variable "rds_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t4g.micro"
}

variable "rds_allocated_storage" {
  description = "RDS allocated storage in GiB (gp3)."
  type        = number
  default     = 20
}

variable "rds_engine_version" {
  description = "PostgreSQL engine version for RDS."
  type        = string
  default     = "16"
}

variable "db_name" {
  description = "Application database name."
  type        = string
  default     = "orchard"
}

variable "db_username" {
  description = "Application database master username."
  type        = string
  default     = "orchard"
}

variable "trellis_version" {
  description = "Orchard server (Trellis) release tag to install."
  type        = string
  default     = "v0.7.0"
}

variable "canopy_version" {
  description = "Orchard UI (Canopy) release tag to install."
  type        = string
  default     = "v0.5.0"
}

variable "certificate_arn" {
  description = "Parked: any non-null value is rejected until browser sign-in over TLS lands (arboretum issue #31)."
  type        = string
  default     = null

  validation {
    condition     = var.certificate_arn == null
    error_message = "certificate_arn is parked: browser sign-in needs an https origin end to end (see arboretum issue #31). Leave it null."
  }
}

variable "route53_zone_id" {
  description = "Optional Route53 hosted zone id for an alias record to the ALB."
  type        = string
  default     = null
}

variable "record_name" {
  description = "Optional FQDN for the Route53 alias record (requires route53_zone_id)."
  type        = string
  default     = null
}

variable "tags" {
  description = "Extra tags applied to all resources."
  type        = map(string)
  default     = {}
}

variable "enable_aws_nursery" {
  description = "Provision the AWS EC2 nursery (seedling private subnet + NAT, keypair, security group, EC2 IAM) and configure Trellis to use it. Set false to opt out and leave Trellis on its default provider."
  type        = bool
  default     = true
}

variable "seedling_subnet_id" {
  description = "Bring-your-own private subnet id for nursery seedlings. Required when enable_aws_nursery and vpc_id are both set; ignored when creating a VPC."
  type        = string
  default     = null
}

variable "seedling_ami_id" {
  description = "Override the seedling AMI. Leave null to resolve the latest Ubuntu LTS (var.ubuntu_release) at amd64 via SSM."
  type        = string
  default     = null
}

variable "seedling_ip_mode" {
  description = "How Trellis addresses seedlings: AUTO, PUBLIC, or PRIVATE."
  type        = string
  default     = "PRIVATE"

  validation {
    condition     = contains(["AUTO", "PUBLIC", "PRIVATE"], var.seedling_ip_mode)
    error_message = "seedling_ip_mode must be one of AUTO, PUBLIC, or PRIVATE."
  }
}
