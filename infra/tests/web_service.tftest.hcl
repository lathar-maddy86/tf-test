# Unit tests for modules/web-service. mock_provider means no AWS account is needed.

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_resource "aws_lb" {
    defaults = {
      arn      = "arn:aws:elasticloadbalancing:eu-west-2:123456789012:loadbalancer/app/test-web-alb/0123456789abcdef"
      dns_name = "test-web-alb-123456789.eu-west-2.elb.amazonaws.com"
    }
  }

  mock_resource "aws_lb_target_group" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:eu-west-2:123456789012:targetgroup/test-web-tg/0123456789abcdef"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/test-web-web-instance"
    }
  }

  mock_resource "aws_iam_instance_profile" {
    defaults = {
      arn = "arn:aws:iam::123456789012:instance-profile/test-web-web-instance"
    }
  }
}

variables {
  name              = "test-web"
  vpc_id            = "vpc-0123456789abcdef0"
  public_subnet_ids = ["subnet-0aaaaaaaaaaaaaaa1", "subnet-0bbbbbbbbbbbbbbb2"]
  private_subnet_id = "subnet-0ccccccccccccccc3"
  allowed_cidrs     = ["0.0.0.0/0"]
}

run "instance_is_private_and_hardened" {
  command = apply

  module {
    source = "./modules/web-service"
  }

  assert {
    condition     = aws_instance.this.associate_public_ip_address == false && aws_instance.this.subnet_id == var.private_subnet_id
    error_message = "The instance must be in the private subnet with no public IP."
  }

  assert {
    condition     = aws_instance.this.metadata_options[0].http_tokens == "required" && aws_instance.this.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "IMDSv2 must be required with a hop limit of 1."
  }

  assert {
    condition     = aws_instance.this.root_block_device[0].encrypted == true && aws_instance.this.root_block_device[0].volume_type == "gp3"
    error_message = "The root volume must be encrypted gp3."
  }

  assert {
    condition     = aws_instance.this.instance_type == "t2.micro"
    error_message = "The default instance type must be t2.micro."
  }

  assert {
    condition     = aws_instance.this.user_data_replace_on_change == true
    error_message = "Changing user data must replace the instance."
  }
}

run "instance_only_admits_app_port_from_alb" {
  command = apply

  module {
    source = "./modules/web-service"
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.instance_from_alb.security_group_id == aws_security_group.instance.id &&
      aws_vpc_security_group_ingress_rule.instance_from_alb.referenced_security_group_id == aws_security_group.alb.id &&
      aws_vpc_security_group_ingress_rule.instance_from_alb.from_port == 8080 &&
      aws_vpc_security_group_ingress_rule.instance_from_alb.to_port == 8080 &&
      aws_vpc_security_group_ingress_rule.instance_from_alb.ip_protocol == "tcp" &&
      aws_vpc_security_group_ingress_rule.instance_from_alb.cidr_ipv4 == null
    )
    error_message = "The instance group must admit only the app port, and only from the ALB group."
  }

  assert {
    condition     = alltrue([for r in aws_vpc_security_group_ingress_rule.alb_http : r.security_group_id == aws_security_group.alb.id])
    error_message = "CIDR-based ingress rules must only be attached to the ALB group."
  }

  assert {
    condition     = aws_vpc_security_group_egress_rule.alb_to_instance.referenced_security_group_id == aws_security_group.instance.id && aws_vpc_security_group_egress_rule.alb_to_instance.from_port == 8080
    error_message = "The ALB may only send the app port to the instance group."
  }

  assert {
    condition     = aws_lb_target_group.this.port == 8080 && aws_lb_target_group.this.health_check[0].path == "/" && aws_lb_target_group.this.health_check[0].matcher == "200"
    error_message = "The target group must use the app port and health-check / for a 200."
  }
}

run "http_listener_forwards_without_certificate" {
  command = apply

  module {
    source = "./modules/web-service"
  }

  assert {
    condition     = aws_lb_listener.http.port == 80 && aws_lb_listener.http.default_action[0].type == "forward"
    error_message = "Without a certificate the port 80 listener must forward."
  }

  assert {
    condition     = aws_lb_listener.http.default_action[0].target_group_arn == aws_lb_target_group.this.arn
    error_message = "The port 80 listener must forward to the target group."
  }

  assert {
    condition     = length(aws_lb_listener.https) == 0 && length(aws_vpc_security_group_ingress_rule.alb_https) == 0
    error_message = "No HTTPS listener or 443 rule may exist without a certificate."
  }

  assert {
    condition     = output.app_url == "http://test-web-alb-123456789.eu-west-2.elb.amazonaws.com"
    error_message = "app_url must be http:// plus the ALB DNS name."
  }
}

run "https_listener_with_certificate" {
  command = apply

  variables {
    certificate_arn = "arn:aws:acm:eu-west-2:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  }

  module {
    source = "./modules/web-service"
  }

  assert {
    condition     = length(aws_lb_listener.https) == 1 && aws_lb_listener.https[0].port == 443 && aws_lb_listener.https[0].default_action[0].target_group_arn == aws_lb_target_group.this.arn
    error_message = "With a certificate there must be a 443 listener forwarding to the target group."
  }

  assert {
    condition     = aws_lb_listener.http.default_action[0].type == "redirect" && aws_lb_listener.http.default_action[0].redirect[0].protocol == "HTTPS"
    error_message = "With a certificate port 80 must redirect to HTTPS."
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.alb_https) == 1
    error_message = "With a certificate the ALB group must admit 443."
  }
}

run "rejects_invalid_cidr" {
  command = plan

  variables {
    allowed_cidrs = ["not-a-cidr"]
  }

  module {
    source = "./modules/web-service"
  }

  expect_failures = [var.allowed_cidrs]
}
