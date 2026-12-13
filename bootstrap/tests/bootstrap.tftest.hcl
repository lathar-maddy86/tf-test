# Unit tests for bootstrap/. mock_provider means no AWS account is needed.
# Every run uses command = plan: on Terraform 1.8 an apply run's clean-up
# would try to destroy the prevent_destroy resources and fail the suite.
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
  command = plan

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
  command = plan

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
  command = plan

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
  command = plan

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

run "plan_role_only_writes_the_lock" {
  command = plan

  assert {
    condition = !anytrue(flatten([
      for s in data.aws_iam_policy_document.plan.statement : [
        for a in s.actions : startswith(a, "s3:") && !contains(["s3:ListBucket", "s3:GetObject"], a)
      ]
    ]))
    error_message = "The plan role must not write anything to S3."
  }

  assert {
    condition = alltrue(flatten([
      for s in data.aws_iam_policy_document.plan.statement : [
        for a in s.actions : contains(["s3:ListBucket", "s3:GetObject", "dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:DeleteItem", "ssm:GetParameters"], a)
      ]
    ]))
    error_message = "The plan role's inline policy must hold only state read, the lock items and the AMI parameter lookup."
  }

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.plan.statement :
      anytrue([
        for c in s.condition :
        c.test == "ForAllValues:StringEquals" && c.variable == "dynamodb:LeadingKeys" && toset(c.values) == toset([
          "pairing-demo-tfstate-123456789012/infra/terraform.tfstate",
          "pairing-demo-tfstate-123456789012/infra/terraform.tfstate-md5",
        ])
      ])
      if anytrue([for a in s.actions : startswith(a, "dynamodb:")])
    ])
    error_message = "The plan role may only touch the infra state's lock and checksum items."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.plan_readonly.policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "The plan role must have ReadOnlyAccess."
  }
}

run "lock_table_is_protected" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.lock.name == "pairing-demo-tflock" && aws_dynamodb_table.lock.hash_key == "LockID"
    error_message = "The lock table must be <project>-tflock with the LockID hash key the S3 backend expects."
  }

  assert {
    condition     = one([for a in aws_dynamodb_table.lock.attribute : a.type if a.name == "LockID"]) == "S"
    error_message = "LockID must be a string attribute."
  }

  assert {
    condition     = aws_dynamodb_table.lock.billing_mode == "PAY_PER_REQUEST"
    error_message = "The lock table must be on-demand (no idle cost)."
  }

  assert {
    condition = (
      aws_dynamodb_table.lock.deletion_protection_enabled &&
      aws_dynamodb_table.lock.server_side_encryption[0].enabled &&
      aws_dynamodb_table.lock.point_in_time_recovery[0].enabled
    )
    error_message = "The lock table needs deletion protection, encryption and point-in-time recovery."
  }
}

run "apply_role_trust_is_production_environment_only" {
  command = plan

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
  command = plan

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

run "apply_role_state_access_is_scoped" {
  command = plan

  assert {
    condition = alltrue([
      for s in data.aws_iam_policy_document.apply.statement :
      anytrue([
        for c in s.condition :
        c.test == "ForAllValues:StringEquals" && c.variable == "dynamodb:LeadingKeys" && toset(c.values) == toset([
          "pairing-demo-tfstate-123456789012/infra/terraform.tfstate",
          "pairing-demo-tfstate-123456789012/infra/terraform.tfstate-md5",
        ])
      ])
      if anytrue([for a in s.actions : startswith(a, "dynamodb:")])
    ])
    error_message = "The apply role may only touch the infra state's lock and checksum items."
  }

  assert {
    condition = !anytrue(flatten([
      for s in data.aws_iam_policy_document.apply.statement : [for a in s.actions : a == "s3:DeleteObject" || a == "dynamodb:*"]
    ]))
    error_message = "The apply role must not delete state objects or hold dynamodb:*."
  }
}

run "rejects_bad_account_id" {
  command = plan

  variables {
    account_id = "1234"
  }

  expect_failures = [var.account_id]
}

run "trust_uses_github_ids_when_given" {
  command = plan

  variables {
    github_ids = {
      owner      = "111"
      repository = "222"
    }
  }

  assert {
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.plan_trust.statement : [
        for c in s.condition : c.values if c.variable == "token.actions.githubusercontent.com:sub" && c.test == "StringEquals"
      ]
      ])) == toset([
      "repo:example-owner@111/example-repo@222:pull_request",
      "repo:example-owner@111/example-repo@222:ref:refs/heads/main",
    ])
    error_message = "With IDs, the plan role must trust OWNER@ID/REPO@ID subjects for pull requests and main."
  }

  assert {
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.apply_trust.statement : [
        for c in s.condition : c.values if c.variable == "token.actions.githubusercontent.com:sub" && c.test == "StringEquals"
      ]
    ])) == toset(["repo:example-owner@111/example-repo@222:environment:production"])
    error_message = "With IDs, the apply role must trust only the production environment subject."
  }
}

run "rejects_non_numeric_github_ids" {
  command = plan

  variables {
    github_ids = {
      owner      = "lathar"
      repository = "222"
    }
  }

  expect_failures = [var.github_ids]
}

run "rejects_bad_repository" {
  command = plan

  variables {
    github_repository = "not-a-repo"
  }

  expect_failures = [var.github_repository]
}
