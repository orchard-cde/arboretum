mock_provider "aws" {
  mock_resource "aws_lb" {
    defaults = {
      arn      = "arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/orchard/0123456789abcdef"
      dns_name = "orchard-123456.us-east-1.elb.amazonaws.com"
    }
  }

  mock_resource "aws_lb_target_group" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/orchard/0123456789abcdef"
    }
  }

  mock_resource "aws_iam_instance_profile" {
    defaults = {
      arn = "arn:aws:iam::123456789012:instance-profile/orchard"
    }
  }

  mock_resource "aws_launch_template" {
    defaults = {
      id = "lt-0123456789abcdef0"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

override_data {
  target = data.aws_availability_zones.available
  values = {
    names = ["us-east-1a", "us-east-1b"]
  }
}

variables {
  region           = "us-east-1"
  web_ingress_cidr = "203.0.113.0/24"
}

run "rejects_certificate_arn" {
  command = plan
  variables {
    certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/parked"
  }
  expect_failures = [var.certificate_arn]
}

run "accepts_null_certificate_arn" {
  command = plan
  assert {
    condition     = startswith(output.app_url, "http://")
    error_message = "app_url must be an http origin while TLS is parked"
  }
}

run "record_name_sets_public_origin" {
  command = apply
  variables {
    record_name     = "orchard.example.com"
    route53_zone_id = "Z0000000000000000000"
  }
  assert {
    condition     = output.app_url == "http://orchard.example.com"
    error_message = "app_url must be derived from record_name"
  }
  assert {
    condition     = strcontains(base64decode(aws_launch_template.this.user_data), "orchard_public_origin=http://orchard.example.com")
    error_message = "user-data must pass record_name's origin to the playbook"
  }
  assert {
    condition     = strcontains(base64decode(aws_launch_template.this.user_data), "127.0.0.1 orchard.example.com")
    error_message = "user-data must resolve record_name to the local nginx"
  }
}
