resource "aws_lb" "this" {
  name_prefix        = substr(local.name_prefix, 0, 6)
  load_balancer_type = "application"
  internal           = false
  subnets            = local.subnet_ids
  security_groups    = [aws_security_group.alb.id]
  tags               = merge(local.common_tags, { Name = "${local.name_prefix}-alb" })

  lifecycle {
    precondition {
      condition     = var.record_name == null || var.route53_zone_id != null
      error_message = "route53_zone_id must be set when record_name is set; otherwise app_url would advertise a hostname with no Route53 record."
    }
  }
}

resource "aws_lb_target_group" "this" {
  name_prefix = substr(local.name_prefix, 0, 6)
  port        = 80
  protocol    = "HTTP"
  vpc_id      = local.vpc_id

  health_check {
    # Trellis serves its API (incl. health) under /api; nginx forwards /api/* to
    # Trellis preserving the prefix, so /api/health reaches Trellis's HealthController.
    path                = "/api/health"
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 5
    interval            = 30
    timeout             = 5
  }

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-tg" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = var.certificate_arn == null ? "forward" : "redirect"

    target_group_arn = var.certificate_arn == null ? aws_lb_target_group.this.arn : null

    dynamic "redirect" {
      for_each = var.certificate_arn == null ? [] : [1]
      content {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }
}

resource "aws_lb_listener" "https" {
  count = var.certificate_arn == null ? 0 : 1

  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

resource "aws_route53_record" "this" {
  count = var.route53_zone_id == null || var.record_name == null ? 0 : 1

  zone_id = var.route53_zone_id
  name    = var.record_name
  type    = "A"

  alias {
    name                   = aws_lb.this.dns_name
    zone_id                = aws_lb.this.zone_id
    evaluate_target_health = true
  }
}
