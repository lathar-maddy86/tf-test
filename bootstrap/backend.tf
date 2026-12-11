# Bootstrap state lives in S3, locked with DynamoDB. Initialise with (see README.md):
#   terraform init \
#     -backend-config="bucket=<state_bucket_name output>" \
#     -backend-config="dynamodb_table=<lock_table_name output>"
# Both names are passed at init time so no account ID is committed.
# No `encrypt = true`: it would force SSE-S3 (AES256) on every write and
# override the bucket's default SSE-KMS encryption.
terraform {
  backend "s3" {
    key    = "bootstrap/terraform.tfstate"
    region = "eu-west-2"
  }
}
