# Partial configuration. CI passes the account-specific names at init time:
#   terraform init \
#     -backend-config="bucket=<TF_STATE_BUCKET>" \
#     -backend-config="dynamodb_table=<TF_LOCK_TABLE>"
# Locking uses DynamoDB because Terraform 1.8 has no S3-native lock files.
# No `encrypt = true`: that would force SSE-S3 (AES256) on every write and
# override the bucket's default SSE-KMS encryption.
terraform {
  backend "s3" {
    key    = "infra/terraform.tfstate"
    region = "eu-west-2"
  }
}
