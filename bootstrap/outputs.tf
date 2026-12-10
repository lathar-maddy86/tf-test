output "state_bucket_name" {
  description = "Name of the S3 bucket that holds Terraform state. Set as the TF_STATE_BUCKET repository variable."
  value       = aws_s3_bucket.state.bucket
}

output "lock_table_name" {
  description = "Name of the DynamoDB table that holds Terraform state locks. Set as the TF_LOCK_TABLE repository variable."
  value       = aws_dynamodb_table.lock.name
}

output "oidc_provider_arn" {
  description = "ARN of the GitHub OIDC provider the CI roles trust (created here or reused)."
  value       = local.oidc_provider_arn
}

output "plan_role_arn" {
  description = "ARN of the plan role, assumable from pull requests and main. Set as the PLAN_ROLE_ARN repository variable."
  value       = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  description = "ARN of the apply role, assumable only from the production environment. Set as the APPLY_ROLE_ARN repository variable."
  value       = aws_iam_role.apply.arn
}

output "gh_variable_commands" {
  description = "Copy-paste commands that set the GitHub repository variables the workflows read. None of these values are secrets."
  value       = <<-EOT
    gh variable set PLAN_ROLE_ARN   --repo ${var.github_repository} --body "${aws_iam_role.plan.arn}"
    gh variable set APPLY_ROLE_ARN  --repo ${var.github_repository} --body "${aws_iam_role.apply.arn}"
    gh variable set TF_STATE_BUCKET --repo ${var.github_repository} --body "${aws_s3_bucket.state.bucket}"
    gh variable set TF_LOCK_TABLE   --repo ${var.github_repository} --body "${aws_dynamodb_table.lock.name}"
    gh variable set AWS_REGION      --repo ${var.github_repository} --body "${var.region}"
    gh variable set AWS_ACCOUNT_ID  --repo ${var.github_repository} --body "${var.account_id}"
  EOT
}
