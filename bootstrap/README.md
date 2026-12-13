# bootstrap/

Creates what the pipeline needs before it can run. You apply it **once, by hand, from your laptop** with an admin role. GitHub Actions never touches it.

| Resource | Name | Purpose |
| --- | --- | --- |
| S3 bucket | `<project>-tfstate-<account id>` | Terraform state: versioned, SSE-KMS, public access blocked, TLS only, `prevent_destroy` |
| DynamoDB table | `<project>-tflock` | State locks (Terraform 1.8 can't lock in S3): on-demand, encrypted, point-in-time recovery, deletion protection, `prevent_destroy` |
| IAM OIDC provider | `token.actions.githubusercontent.com` | Lets GitHub Actions swap its OIDC token for short-lived AWS credentials (skipped if `existing_oidc_provider_arn` is set) |
| IAM role | `<project>-github-plan` | `ReadOnlyAccess`, plus state read and its lock items in DynamoDB. No S3 writes. Trusted from pull requests and `main` |
| IAM role | `<project>-github-apply` | Least privilege for the stack. Trusted **only** from the `production` GitHub Environment |

## Terraform version

This repository is locked to **Terraform 1.8.0** (`required_version = "1.8.0"`, and `.terraform-version` for tfenv). Terraform 1.8 has no S3-native locking (`use_lockfile` arrived in 1.10), so state locks live in the DynamoDB table above.

## 1. Configure

```bash
cd bootstrap
cp terraform.tfvars.example terraform.tfvars   # git-ignored
# edit terraform.tfvars: account_id, github_repository (OWNER/REPO, exact), github_ids
```

`github_ids` holds the numeric owner and repository IDs, which GitHub now puts in the OIDC `sub` claim. They're public; get them with `curl -s https://api.github.com/repos/OWNER/REPO` (`owner.id` and `id`).

If the account already has a GitHub OIDC provider (`aws iam list-open-id-connect-providers`), set `existing_oidc_provider_arn` to its ARN. An account can only have one provider per URL.

## 2. First apply (local state)

```bash
aws sso login --profile <sandbox>
export AWS_PROFILE=<sandbox>

terraform init
terraform plan -out=bootstrap.tfplan
terraform apply bootstrap.tfplan
```

## 3. Migrate the bootstrap state into the bucket

The first apply wrote `terraform.tfstate` to your laptop. Move it into the bucket it just created, so it is versioned and encrypted like everything else:

```bash
BUCKET=$(terraform output -raw state_bucket_name)   # read these before adding the backend
TABLE=$(terraform output -raw lock_table_name)
cp backend.tf.example backend.tf
terraform init -migrate-state \
  -backend-config="bucket=${BUCKET}" \
  -backend-config="dynamodb_table=${TABLE}"           # answer "yes" to copy the state
terraform plan                                                     # must show: No changes
rm -f terraform.tfstate terraform.tfstate.backup                   # only after the plan shows no changes
git add backend.tf && git commit -m "Store bootstrap state in S3"
```

The state lands at `bootstrap/terraform.tfstate`. Neither CI role can read or write that key: only your admin role can. Its lock items are outside the CI roles' `LeadingKeys` scope too. `backend.tf` holds no account ID because the bucket and table names are passed at `init` time. On another machine, run the same `terraform init` with both `-backend-config` flags.

### State encryption: SSE-KMS

The backend blocks have no `encrypt = true`. That setting makes Terraform ask S3 for SSE-S3 (AES256) on every write, which overrides the bucket's default SSE-KMS. Without it, state objects get the bucket default (`aws:kms`).

If you initialised `bootstrap/` before this change, re-initialise once. Nothing is moved; only the local backend settings change:

```bash
terraform init -reconfigure -backend-config=sandbox.s3.tfbackend   # sandbox.s3.tfbackend holds bucket and dynamodb_table (git-ignored)
```

The existing state object stays AES256 until the next bootstrap apply rewrites it with KMS.

## 4. Set the GitHub repository variables

```bash
terraform output -raw gh_variable_commands
```

Run the printed `gh variable set` commands. They set `PLAN_ROLE_ARN`, `APPLY_ROLE_ARN`, `TF_STATE_BUCKET`, `TF_LOCK_TABLE`, `AWS_REGION` and `AWS_ACCOUNT_ID`. These are **variables, not secrets**: none of them are credentials. No AWS access keys are stored anywhere.

## How each role is tied to GitHub

GitHub puts a `sub` claim in every OIDC token. The trust policies match it exactly (`StringEquals`, no wildcards), and also require `aud = sts.amazonaws.com`:

| Job runs on | Token `sub` | Role it can assume |
| --- | --- | --- |
| A pull request | `repo:OWNER@OWNER_ID/REPO@REPO_ID:pull_request` | plan |
| A push to `main` (no environment) | `repo:OWNER@OWNER_ID/REPO@REPO_ID:ref:refs/heads/main` | plan |
| A job with `environment: production` | `repo:OWNER@OWNER_ID/REPO@REPO_ID:environment:production` | apply |
| Anything else (other branches, forks, tags) | something else | none |

With `github_ids = null` the policies use the older `repo:OWNER/REPO:...` form instead. Repositories that still get that format can leave it unset.

## Apply role permissions

| Permission | Why |
| --- | --- |
| `ReadOnlyAccess` | Terraform refreshes every resource before changing it |
| `ec2:*`, `elasticloadbalancing:*` when `aws:RequestedRegion` is the region | Create the VPC, network, instance and load balancer, only in this region |
| IAM role and instance profile actions on `role/<project>-*`, `instance-profile/<project>-*` | Manage the instance role and flow-log role, and nothing outside the project prefix |
| `iam:PassRole` on `role/<project>-*` to `ec2` and `vpc-flow-logs` only | Attach those roles to the instance and the flow log |
| `iam:CreateServiceLinkedRole` for `elasticloadbalancing.amazonaws.com` | The first load balancer in an account creates this role |
| CloudWatch Logs actions on `log-group:/<project>/*`, plus `logs:DescribeLogGroups` | Create the flow-log group and set its retention and tags |
| `ssm:GetParameters` on `/aws/service/ami-amazon-linux-latest/*` | Resolve the Amazon Linux 2023 AMI from its public SSM parameter |
| `s3:ListBucket`, and Get/Put on `infra/terraform.tfstate` | Read and write the stack's state |
| `dynamodb:GetItem/PutItem/DeleteItem` on the lock table, only for the `infra/terraform.tfstate` lock and `-md5` checksum items (`dynamodb:LeadingKeys`) | Take and release the state lock, and keep the state checksum |

## Tearing it down

The state bucket and lock table have `prevent_destroy`, and the table also has deletion protection. Destroy the `infra/` stack first (the destroy workflow). Then, to remove the bootstrap as well, delete both `lifecycle { prevent_destroy = true }` blocks locally, set `deletion_protection_enabled = false` and apply that, empty the bucket (all versions), and run `terraform destroy` with your admin role. Migrate the state back to local first (`rm backend.tf && terraform init -migrate-state`), or the destroy will delete the bucket that holds its own state.
