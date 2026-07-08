resource "random_password" "db" {
  length  = 32
  special = false # keep JDBC/URL-safe; avoids shell-quoting hazards in User Data
}

resource "aws_ssm_parameter" "db_password" {
  name        = "/${local.name_prefix}/db_password"
  description = "Orchard RDS master password"
  type        = "SecureString"
  value       = random_password.db.result
  tags        = local.common_tags
}

resource "aws_db_subnet_group" "this" {
  name_prefix = "${local.name_prefix}-"
  subnet_ids  = local.subnet_ids
  tags        = merge(local.common_tags, { Name = "${local.name_prefix}-db-subnets" })
}

resource "aws_db_instance" "this" {
  identifier_prefix = "${local.name_prefix}-"
  engine            = "postgres"
  engine_version    = var.rds_engine_version
  instance_class    = var.rds_instance_class

  allocated_storage = var.rds_allocated_storage
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = var.db_name
  username = var.db_username
  password = random_password.db.result

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.rds.id]

  publicly_accessible = false
  skip_final_snapshot = true

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-db" })
}
