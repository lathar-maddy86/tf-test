# Unit tests for bootstrap/. mock_provider means no AWS account is needed.
# The IAM policy documents are checked through their statement blocks, which
# hold the configured values even though the rendered JSON is mocked.

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::pairing-demo-tfstate-123456789012"
    }
  }

  mock_resource "aws_iam_openid_connect_provider" {
    defaults = {
      arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/pairing-demo-github-role"
    }
  }
}

variables {
  account_id        = "123456789012"
  region            = "eu-west-2"
  project_name      = "pairing-demo"
  github_repository = "example-owner/example-repo"
}

run "state_bucket_is_locked_down" {
  command = apply

  assert {
    condition     = aws_s3_bucket.state.bucket == "pairing-demo-tfstate-123456789012"
    error_message = "The bucket must be named <project>-tfstate-<account id>."
  }

  assert {
    condition     = aws_s3_bucket_versioning.state.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning must be on."
  }

  assert {
    condition     = one([for r in aws_s3_bucket_server_side_encryption_configuration.state.rule : one(r.apply_server_side_encryption_by_default).sse_algorithm]) == "aws:kms"
    error_message = "The bucket must use SSE-KMS."
  }

  assert {
    condition = (
      aws_s3_bucket_public_access_block.state.block_public_acls &&
      aws_s3_bucket_public_access_block.state.block_public_policy &&
      aws_s3_bucket_public_access_block.state.ignore_public_acls &&
      aws_s3_bucket_public_access_block.state.restrict_public_buckets
    )
    error_message = "All four public access block settings must be on."
  }

  assert {
    condition     = aws_s3_bucket_ownership_controls.state.rule[0].object_ownership == "BucketOwnerEnforced"
    error_message = "Object ownership must be BucketOwnerEnforced."
  }

  assert {
    condition = anytrue([
      for s in data.aws_iam_policy_document.state_bucket.statement :
      s.effect == "Deny" && anytrue([for c in s.condition : c.variable == "aws:SecureTransport" && c.values == tolist(["false"])])
    ])
    error_message = "The bucket policy must deny requests without TLS."
  }
}

run "creates_oidc_provider_by_default" {
  command = apply

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 1
    error_message = "An OIDC provider must be created when none is given."
  }

  assert {
    condition = (
      aws_iam_openid_connect_provider.github[0].url == "https://token.actions.githubusercontent.com" &&
      aws_iam_openid_connect_provider.github[0].client_id_list == toset(["sts.amazonaws.com"])
    )
    error_message = "The provider must use GitHub's token URL and the sts.amazonaws.com audience."
  }
}

run "reuses_existing_oidc_provider" {
  command = apply

  variables {
    existing_oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 0
    error_message = "No provider may be created when an existing one is given."
  }

  assert {
    condition     = output.oidc_provider_arn == var.existing_oidc_provider_arn
    error_message = "The roles must trust the existing provider."
  }
}

run "plan_role_trust_is_pull_requests_and_main" {
  command = apply

  assert {
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.plan_trust.statement : [
        for c in s.condition : c.values if c.variable == "token.actions.githubusercontent.com:sub" && c.test == "StringEquals"
      ]
      ])) == toset([
      "repo:example-owner/example-repo:pull_request",
      "repo:example-owner/example-repo:ref:refs/heads/main",
    ])
    error_message = "The plan role must trust exactly pull requests and main."
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.plan_trust.statement :
      anytrue([for c in s.condition : c.variable == "token.actions.githubusercontent.com:aud" && c.values == tolist(["sts.amazonaws.com"])])
    ])
    error_message = "The plan role trust must check the audience."
  }

  assert {
    condition     = aws_iam_role.plan.name == "pairing-demo-github-plan"
    error_message = "The plan role must be named <project>-github-plan."
  }
}

run "plan_role_only_writes_the_lock_file" {
  command = apply

  assert {
    condition = alltrue(flatten([
      for s in data.aws_iam_policy_document.plan.statement : [
        for r in s.resources : endswith(r, "/infra/terraform.tfstate.tflock")
      ] if length(setintersection(toset(s.actions), toset(["s3:PutObject", "s3:DeleteObject"]))) > 0
    ]))
    error_message = "The plan role may only put or delete the state lock file."
  }

  assert {
    condition = alltrue(flatten([
      for s in data.aws_iam_policy_document.plan.statement : [
        for a in s.actions : contains(["s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject", "ssm:GetParameters"], a)
      ]
    ]))
    error_message = "The plan role's inline policy must hold only state access and the AMI parameter lookup."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.plan_readonly.policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "The plan role must have ReadOnlyAccess."
  }
}

run "apply_role_trust_is_production_environment_only" {
  command = apply

  assert {
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.apply_trust.statement : [
        for c in s.condition : c.values if c.variable == "token.actions.githubusercontent.com:sub" && c.test == "StringEquals"
      ]
    ])) == toset(["repo:example-owner/example-repo:environment:production"])
    error_message = "The apply role must trust only the production environment."
  }

  assert {
    condition     = aws_iam_role.apply.name == "pairing-demo-github-apply"
    error_message = "The apply role must be named <project>-github-apply."
  }
}

run "apply_role_is_least_privilege" {
  command = apply

  assert {
    condition     = aws_iam_role_policy_attachment.apply_readonly.policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "The apply role must have ReadOnlyAccess and no AdministratorAccess."
  }

  assert {
    condition = alltrue(flatten([
      for s in data.aws_iam_policy_document.apply.statement : [
        for a in s.actions : !contains(["*", "iam:*", "s3:*", "logs:*", "ssm:*"], a)
      ]
    ]))
    error_message = "The apply role must not have wildcard IAM, S3, Logs or SSM actions."
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.apply.statement :
      anytrue([for c in s.condition : c.variable == "aws:RequestedRegion" && c.values == tolist(["eu-west-2"])])
      if contains(s.actions, "ec2:*") || contains(s.actions, "elasticloadbalancing:*")
    ])
    error_message = "ec2:* and elasticloadbalancing:* must be limited to the region."
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.apply.statement :
      alltrue([for r in s.resources : startswith(r, "arn:aws:iam::123456789012:role/pairing-demo-") || startswith(r, "arn:aws:iam::123456789012:instance-profile/pairing-demo-")])
      if anytrue([for a in s.actions : startswith(a, "iam:") && a != "iam:CreateServiceLinkedRole"])
    ])
    error_message = "IAM actions must be limited to <project>-* roles and instance profiles."
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.apply.statement :
      anytrue([for c in s.condition : c.variable == "iam:PassedToService" && toset(c.values) == toset(["ec2.amazonaws.com", "vpc-flow-logs.amazonaws.com"])])
      if contains(s.actions, "iam:PassRole")
    ])
    error_message = "iam:PassRole must be limited to EC2 and VPC Flow Logs."
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.apply.statement :
      anytrue([for c in s.condition : c.variable == "iam:AWSServiceName" && c.values == tolist(["elasticloadbalancing.amazonaws.com"])])
      if contains(s.actions, "iam:CreateServiceLinkedRole")
    ])
    error_message = "Service-linked role creation must be limited to Elastic Load Balancing."
  }
}

run "rejects_bad_account_id" {
  command = plan

  variables {
    account_id = "1234"
  }

  expect_failures = [var.account_id]
}

run "rejects_bad_repository" {
  command = plan

  variables {
    github_repository = "not-a-repo"
  }

  expect_failures = [var.github_repository]
}
