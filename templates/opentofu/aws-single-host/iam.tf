data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  name_prefix        = "${local.name_prefix}-instance-"
  assume_role_policy = data.aws_iam_policy_document.assume.json
  tags               = local.common_tags
}

# Session Manager shell access (no open SSH port).
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "bootstrap" {
  statement {
    sid       = "ReadBundle"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.bundle.arn}/*"]
  }
  statement {
    sid       = "ReadDbPassword"
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.db_password.arn]
  }
}

resource "aws_iam_role_policy" "bootstrap" {
  name_prefix = "${local.name_prefix}-bootstrap-"
  role        = aws_iam_role.instance.id
  policy      = data.aws_iam_policy_document.bootstrap.json
}

resource "aws_iam_instance_profile" "this" {
  name_prefix = "${local.name_prefix}-"
  role        = aws_iam_role.instance.name
  tags        = local.common_tags
}
