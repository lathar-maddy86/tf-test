# Unit tests for modules/network. mock_provider means no AWS account is needed.

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "eu-west-2"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:eu-west-2:123456789012:log-group:/test-net/vpc-flow-logs"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/test-net-vpc-flow-logs"
    }
  }
}

variables {
  name             = "test-net"
  cidr_block       = "10.20.0.0/16"
  azs              = ["eu-west-2a", "eu-west-2b"]
  nat_gateway_mode = "single"
}

run "subnets_keyed_by_az" {
  command = apply

  module {
    source = "./modules/network"
  }

  assert {
    condition     = length(aws_subnet.public) == 2 && length(aws_subnet.private) == 2
    error_message = "Expected two public and two private subnets."
  }

  assert {
    condition     = toset(keys(aws_subnet.public)) == toset(var.azs) && toset(keys(aws_subnet.private)) == toset(var.azs)
    error_message = "Subnets must be keyed by availability zone name."
  }

  assert {
    condition     = alltrue([for az, s in aws_subnet.private : s.availability_zone == az && endswith(s.cidr_block, "/20")])
    error_message = "Private subnets must be /20 and in the AZ they are keyed by."
  }

  assert {
    condition     = alltrue([for az, s in aws_subnet.public : s.availability_zone == az && endswith(s.cidr_block, "/24") && s.map_public_ip_on_launch == false])
    error_message = "Public subnets must be /24, in their AZ, and must not auto-assign public IPs."
  }

  assert {
    condition     = output.private_subnet_ids == [aws_subnet.private["eu-west-2a"].id, aws_subnet.private["eu-west-2b"].id]
    error_message = "private_subnet_ids must be in azs order."
  }

  assert {
    condition     = aws_default_security_group.this.ingress == null || length(aws_default_security_group.this.ingress) == 0
    error_message = "The default security group must have no ingress rules."
  }

  assert {
    condition     = aws_default_security_group.this.egress == null || length(aws_default_security_group.this.egress) == 0
    error_message = "The default security group must have no egress rules."
  }

  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway" && aws_vpc_endpoint.s3.service_name == "com.amazonaws.eu-west-2.s3"
    error_message = "Expected an S3 gateway endpoint."
  }

  assert {
    condition     = toset(aws_vpc_endpoint.s3.route_table_ids) == toset([for rt in aws_route_table.private : rt.id])
    error_message = "The S3 endpoint must be attached to every private route table."
  }

  assert {
    condition     = aws_flow_log.this.traffic_type == "ALL" && aws_cloudwatch_log_group.flow_logs.name == "/test-net/vpc-flow-logs"
    error_message = "Flow logs must capture all traffic into /<name>/vpc-flow-logs."
  }
}

run "single_nat_gateway" {
  command = apply

  module {
    source = "./modules/network"
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 1 && length(aws_eip.nat) == 1
    error_message = "single mode must create exactly one NAT gateway and one Elastic IP."
  }

  assert {
    condition     = alltrue([for az, r in aws_route.private_nat : r.nat_gateway_id == aws_nat_gateway.this["eu-west-2a"].id])
    error_message = "In single mode every private route must use the one NAT gateway."
  }

  assert {
    condition     = alltrue([for az, r in aws_route.private_nat : r.route_table_id == aws_route_table.private[az].id && r.destination_cidr_block == "0.0.0.0/0"])
    error_message = "Each AZ's private route table must have a default route."
  }
}

run "nat_gateway_per_az" {
  command = apply

  variables {
    nat_gateway_mode = "per_az"
  }

  module {
    source = "./modules/network"
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 2 && length(aws_eip.nat) == 2
    error_message = "per_az mode must create one NAT gateway and Elastic IP per AZ."
  }

  assert {
    condition     = alltrue([for az, r in aws_route.private_nat : r.nat_gateway_id == aws_nat_gateway.this[az].id])
    error_message = "In per_az mode each private route must use the NAT gateway in its own AZ."
  }

  assert {
    condition     = alltrue([for az, n in aws_nat_gateway.this : n.subnet_id == aws_subnet.public[az].id])
    error_message = "Each NAT gateway must sit in the public subnet of its AZ."
  }
}

run "rejects_slash_8_cidr" {
  command = plan

  variables {
    cidr_block = "10.0.0.0/8"
  }

  module {
    source = "./modules/network"
  }

  expect_failures = [var.cidr_block]
}

run "rejects_single_az" {
  command = plan

  variables {
    azs = ["eu-west-2a"]
  }

  module {
    source = "./modules/network"
  }

  expect_failures = [var.azs]
}
