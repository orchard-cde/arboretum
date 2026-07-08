data "archive_file" "ansible" {
  type        = "zip"
  source_dir  = "${path.module}/../../ansible"
  output_path = "${path.module}/.build/ansible-bundle.zip"
}

resource "aws_s3_bucket" "bundle" {
  bucket_prefix = "${local.name_prefix}-bootstrap-"
  force_destroy = true
  tags          = merge(local.common_tags, { Name = "${local.name_prefix}-bootstrap" })
}

resource "aws_s3_bucket_public_access_block" "bundle" {
  bucket                  = aws_s3_bucket.bundle.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "bundle" {
  bucket = aws_s3_bucket.bundle.id
  key    = "ansible-bundle-${data.archive_file.ansible.output_md5}.zip"
  source = data.archive_file.ansible.output_path
  etag   = data.archive_file.ansible.output_md5
  tags   = local.common_tags
}
