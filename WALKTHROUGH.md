# Walkthrough: set up, understand, then build phase by phase

This file explains what has been built so far, how it works, and exactly what **you** run to get it working. Read it top to bottom once, then follow it step by step. The full specification is in `BRIEF.md`.

**How we work:** every phase in the brief is its own branch and its own pull request (PR). You review and merge each PR before the next phase starts. Nothing is ever pushed straight to `main`.

| Phase | Branch | PR contains | Status |
| --- | --- | --- | --- |
| 1 | `phase-1-bootstrap` | `bootstrap/`, `CLAUDE.md`, `.gitignore`, `.tflint.hcl`, `.checkov.yaml`, this file | Merged (PR #1) |
| 1b | `phase-1-dynamodb-lock` | Lock Terraform at 1.8.0; DynamoDB lock table instead of S3 locking | Merged (PR #2) |
| 1c | `bootstrap-remote-state` | `bootstrap/backend.tf`: bootstrap state in S3 | Merged (PR #3); bootstrap applied |
| 2 | `phase-2-infra` | `infra/` stack, `network` and `web-service` modules, tests; state uses SSE-KMS | **Built, ready for you** |
| 3 | `phase-3-actions` | `.github/workflows/terraform.yml`, `destroy.yml`, `dependabot.yml` | Later |
| 4 | `phase-4-readme` | Top-level `README.md` and handover | Later |

---

## Part A: What was done in Phase 1

### Decision: Terraform 1.8.0 with DynamoDB locking (changes the brief)

You chose to stay on **Terraform 1.8.0** instead of upgrading. The brief assumed Terraform 1.12+ with S3-native locking (`use_lockfile`), which only exists from 1.10. So:

- `required_version = "1.8.0"` exactly, plus a `.terraform-version` file for tfenv. CI (Phase 3) will use 1.8.0 too.
- Bootstrap adds a DynamoDB table `pairing-demo-tflock` for state locks.
- Both CI roles get DynamoDB item access to **only** the infra state's lock and checksum items, and the plan role now has **no S3 write access at all**.
- `terraform test` runs use `command = plan`. On 1.8, an `apply` test's clean-up tries to destroy the `prevent_destroy` resources and fails the suite.

### Files

```
BRIEF.md                    the specification
CLAUDE.md                   rules for future Claude Code sessions (never apply, never push to main, pin everything)
WALKTHROUGH.md              this file
.gitignore                  keeps state, plans, .terraform/ and *.tfvars out of git
.terraform-version          1.8.0, read by tfenv
.tflint.hcl                 TFLint config, AWS ruleset pinned to 0.50.0
.checkov.yaml               Checkov config; each skipped check has a reason
bootstrap/
  versions.tf               Terraform exactly 1.8.0, hashicorp/aws ~> 6.0 (locked to 6.75.0)
  providers.tf              allowed_account_ids guard and default tags
  variables.tf              typed, described, validated inputs
  main.tf                   state bucket (+ versioning, encryption, lifecycle, policy), DynamoDB lock table, OIDC provider
  iam.tf                    plan role and apply role: trust policies and permissions
  outputs.tf                role ARNs, bucket name, ready-to-run `gh variable set` commands
  backend.tf.example        S3 backend used after the first apply (state migration)
  terraform.tfvars.example  copy to terraform.tfvars and fill in
  README.md                 bootstrap reference
  tests/bootstrap.tftest.hcl  11 tests with a mock provider (no AWS needed)
  .terraform.lock.hcl       pins the exact provider build
```

### Checks that pass (run locally with Terraform 1.8.0, no AWS access)

| Check | Result |
| --- | --- |
| `terraform fmt -check -recursive` | pass |
| `terraform init -backend=false` and `terraform validate` | pass |
| `tflint` (AWS ruleset 0.50.0) | pass |
| `terraform test` | 11 passed, 0 failed |
| `checkov` 3.4.14 | 91 passed, 0 failed (4 reasoned skips) |

The tests were also checked by deliberately breaking the code: a wildcard `sub`, an extra trusted branch, plan-role write access to the state, a wildcard DynamoDB lock scope, `iam:*`, PassRole to Lambda, apply-role `s3:DeleteObject`, a public-access setting off, and table deletion protection off. Each break made a test fail.

---

## Part B: Understand what bootstrap creates

### Why there is a separate bootstrap at all

The pipeline needs three things **before** it can run: a place to keep Terraform state, a way for GitHub to log in to AWS, and roles for it to log in as. The pipeline can't create the things it needs to start, so you create them once, by hand, with an admin login. After that, GitHub Actions does everything.

### The five things it creates

1. **State bucket** `pairing-demo-tfstate-<account id>`
   - **Versioning:** every state change keeps the previous copy, so a bad apply can be rolled back.
   - **SSE-KMS encryption:** state can contain sensitive values.
   - **Public access block (all four) and `BucketOwnerEnforced`:** the bucket can never be made public or hold objects owned by someone else.
   - **Bucket policy denies non-TLS requests:** state never travels unencrypted.
   - **Lifecycle:** old versions expire after 90 days (the newest 10 are always kept), and leftover delete markers are cleaned up.
   - **`prevent_destroy`:** Terraform refuses to delete the bucket.

2. **Lock table** `pairing-demo-tflock` (DynamoDB). Before changing state, Terraform writes a lock item (`<bucket>/infra/terraform.tfstate`), so two runs can't change the same state at once. It also stores a checksum item (`...-md5`) so it can spot a stale state read. On-demand billing (costs nothing when idle), encrypted, point-in-time recovery, deletion protection and `prevent_destroy`.

3. **GitHub OIDC provider** (`token.actions.githubusercontent.com`). This tells AWS to trust tokens signed by GitHub Actions. There are no access keys: each job gets credentials that last about an hour.

4. **Plan role** `pairing-demo-github-plan`. It can read everything (`ReadOnlyAccess`), so `terraform plan` can compare real AWS with the code. Its only write permission is on its two lock items in DynamoDB; it cannot write anything to S3.

5. **Apply role** `pairing-demo-github-apply`. It has only what this stack needs: EC2 and load balancers in `eu-west-2`, IAM roles named `pairing-demo-*`, the `/pairing-demo/*` log groups, the state file and its lock items.

### How OIDC login works

```
GitHub Actions job                         AWS
------------------                         ---
1. asks GitHub for an OIDC token
   (contains sub = who/where the job is)
2. sends it to STS:  AssumeRoleWithWebIdentity(role, token)
                                           3. checks the token is signed by GitHub (OIDC provider)
                                           4. checks aud = sts.amazonaws.com
                                           5. checks sub matches the role's trust policy EXACTLY
                                           6. returns 1-hour credentials
7. runs terraform with them
```

The `sub` claim decides which role a job can use:

| Where the job runs | Its `sub` | Role allowed |
| --- | --- | --- |
| A pull request | `repo:lathar-maddy86/tf-test:pull_request` | plan |
| A push to `main` | `repo:lathar-maddy86/tf-test:ref:refs/heads/main` | plan |
| A job with `environment: production` | `repo:lathar-maddy86/tf-test:environment:production` | apply |
| Any other branch, fork or tag | something else | **none** |

The apply role can only be reached through the `production` environment, and you will make that environment need your approval (step 7). So nothing can change AWS without you clicking **Approve**.

---

## Part C: What you run, step by step

> Rules from the brief: you run every apply yourself, and no credentials ever go into the repository. Run all commands from the repository root unless a step says otherwise.

### Step 0: Tools

| Tool | Why | Check / install |
| --- | --- | --- |
| Terraform **exactly 1.8.0** | The code refuses any other version | `terraform version`. Don't `brew upgrade` it. If you use tfenv, `.terraform-version` selects 1.8.0 |
| AWS CLI v2 | Log in and check what was created | `aws --version` |
| GitHub CLI | Push, open PRs, set variables | `brew install gh` then `gh auth login` |
| (optional) TFLint 0.66.0, Checkov 3.4.14 | Run the same checks locally | `brew install tflint`, `pipx install checkov==3.4.14` |

### Step 1: Put the repository on GitHub and open the Phase 1 PR

The GitHub repository is still empty. `main` exists locally with one commit, so you push it first. (Claude Code must never push `main`, so you do this.)

```bash
git push -u origin main
git push -u origin phase-1-bootstrap
gh pr create --base main --head phase-1-bootstrap \
  --title "Phase 1: bootstrap (state bucket, OIDC provider, CI roles)" \
  --body "See WALKTHROUGH.md part A."
```

Do **not** push the local `backup/phase-2` branch. It is a saved copy of earlier Phase 2 work, kept only for reference.

Review the PR on GitHub, in particular `bootstrap/iam.tf`. Then merge it, and update your local `main`:

```bash
gh pr merge --merge          # or merge in the browser
git checkout main && git pull
```

### Step 2: Fill in your values

```bash
cd bootstrap
cp terraform.tfvars.example terraform.tfvars    # git-ignored, never committed
```

Edit `terraform.tfvars`:

```hcl
account_id        = "<your 12-digit sandbox account ID>"
region            = "eu-west-2"
project_name      = "pairing-demo"
github_repository = "lathar-maddy86/tf-test"   # must match GitHub exactly
```

### Step 3: Log in to the sandbox account

```bash
aws sso login --profile <sandbox-profile>
export AWS_PROFILE=<sandbox-profile>
aws sts get-caller-identity     # the Account must be your SANDBOX account
```

Check whether the account already has a GitHub OIDC provider:

```bash
aws iam list-open-id-connect-providers
```

If the list contains `token.actions.githubusercontent.com`, add its ARN to `terraform.tfvars` as `existing_oidc_provider_arn = "arn:aws:iam::...:oidc-provider/token.actions.githubusercontent.com"`. An account can only have one provider for that URL.

### Step 4: Apply bootstrap (local state)

```bash
terraform init
terraform plan -out=bootstrap.tfplan
```

**Read the plan before applying.** You should see **15 to add, 0 to change, 0 to destroy** (14 if you reuse an existing OIDC provider):

- `aws_s3_bucket.state` and its versioning, encryption, lifecycle, public access block, ownership controls and policy (7)
- `aws_dynamodb_table.lock`
- `aws_iam_openid_connect_provider.github[0]` (not present if you set `existing_oidc_provider_arn`)
- `aws_iam_role.plan`, `aws_iam_role_policy.plan`, `aws_iam_role_policy_attachment.plan_readonly`
- `aws_iam_role.apply`, `aws_iam_role_policy.apply`, `aws_iam_role_policy_attachment.apply_readonly`

Then apply:

```bash
terraform apply bootstrap.tfplan
```

This costs pennies a month (one small S3 bucket; IAM is free).

### Step 5: Move the bootstrap state into the bucket

At this point `terraform.tfstate` exists only on your laptop. Move it into the bucket:

```bash
BUCKET=$(terraform output -raw state_bucket_name)   # read these BEFORE adding backend.tf
TABLE=$(terraform output -raw lock_table_name)
cp backend.tf.example backend.tf
terraform init -migrate-state \
  -backend-config="bucket=${BUCKET}" \
  -backend-config="dynamodb_table=${TABLE}"         # type "yes"
terraform plan                                                     # must say: No changes
rm -f terraform.tfstate terraform.tfstate.backup bootstrap.tfplan  # only after "No changes"
```

`backend.tf` must be committed, and `main` only takes PRs, so commit it on a small branch:

```bash
cd ..
git checkout -b bootstrap-remote-state
git add bootstrap/backend.tf
git commit -m "Store bootstrap state in S3"
git push -u origin bootstrap-remote-state
gh pr create --fill && gh pr merge --merge
git checkout main && git pull
```

### Step 6: Set the GitHub repository variables

```bash
cd bootstrap
terraform output -raw gh_variable_commands     # prints six commands
# copy, paste and run them
gh variable list                               # should show the six variables
```

These are **variables, not secrets**. Role ARNs, a bucket name, a region and an account ID are not credentials. In Settings > Secrets and variables > Actions, the **Secrets** tab must stay empty.

### Step 7: Create the `production` environment

In GitHub: **Settings > Environments > New environment**, name it `production` (exactly; the apply role's trust policy depends on the name).

- **Required reviewers:** add yourself.
- **Deployment branches and tags:** choose *Selected branches and tags* and add `main`.

Branch protection for `main` (require a PR and the `checks` and `plan` jobs) comes **after Phase 3**: GitHub can only require a check it has seen run.

### Step 8: Check the setup (read-only)

```bash
aws s3api get-bucket-versioning --bucket "$(terraform -chdir=bootstrap output -raw state_bucket_name)"
aws iam get-role --role-name pairing-demo-github-plan  --query 'Role.AssumeRolePolicyDocument'
aws iam get-role --role-name pairing-demo-github-apply --query 'Role.AssumeRolePolicyDocument'
```

What to expect:
- The versioning command shows `"Status": "Enabled"`.
- The plan role's trust shows the `pull_request` and `refs/heads/main` subjects.
- The apply role's trust shows only `environment:production`.

The OIDC login itself is first tested in Phase 3, when a workflow runs.

When this works, tell Claude Code: **"Phase 1 is applied and merged. Start Phase 2."**

---

## Part D: The next phases, as pull requests

Each phase starts from an up-to-date `main` on a new branch. Claude Code builds it, stops at the brief's checkpoint for you to review, then you open the PR, review and merge.

### Phase 2: `infra/` (PR 2)

- VPC with 2 public and 2 private subnets, internet gateway, NAT, routes, a locked-down default security group, an S3 endpoint and flow logs.
- The ALB, target group and private `t2.micro` serving a page.
- `terraform test` suites with a mock provider.
- **Merging creates nothing in AWS:** no workflow exists yet to deploy it. (An earlier version is saved on the local `backup/phase-2` branch and can be reused.)

### Phase 3: GitHub Actions (PR 3)

- `terraform.yml`: `checks`, then `plan` (posted as a comment on the PR), then on `main`, `plan` followed by `apply` after your approval.
- `destroy.yml` (manual only), `dependabot.yml`, every action pinned to a commit SHA.
- **The PR is the first real test of OIDC:** its `plan` job assumes the plan role.
- **Merging this PR deploys:** the push to `main` runs plan, then `apply` waits for your approval. Approving creates the stack, which costs roughly **$70–90 a month** while it runs (mostly the NAT gateway, the ALB and public IPv4 addresses). Destroy it when you have finished practising.
- After merging, protect `main`: require a PR, and the `checks` and `plan` status checks.

### Phase 4: README (PR 4)

- The architecture, the requirement-to-file map, the daily flow, cost, how to destroy, troubleshooting and next steps.

---

## Troubleshooting bootstrap

| Symptom | Cause and fix |
| --- | --- |
| `Unsupported Terraform Core version` | The code needs exactly 1.8.0. If Homebrew upgraded Terraform, reinstall 1.8.0 (or `tfenv use 1.8.0`) |
| `ConditionalCheckFailedException` / `Error acquiring the state lock` | Another run holds the lock. Check no run is active, then `terraform force-unlock <LOCK_ID>` |
| `AWS account ID not allowed` | You are logged in to a different account from `account_id`. Check `aws sts get-caller-identity` and your `AWS_PROFILE` |
| `EntityAlreadyExists` on the OIDC provider | The account already has one. Set `existing_oidc_provider_arn` (step 3) |
| `AccessDeniedException` on `dynamodb:PutItem` (in CI, later) | The backend's bucket, key or table differs from what bootstrap scoped the roles to (`TF_STATE_BUCKET`, `TF_LOCK_TABLE`, key `infra/terraform.tfstate`) |
| `BucketAlreadyExists` | Bucket names are global. Change `project_name` (and keep it the same in later phases) |
| `ExpiredToken` / SSO errors | Run `aws sso login --profile <sandbox-profile>` again |
| Migration asks about an existing state | Answer `yes` to copy; then `terraform plan` must show *No changes* before you delete the local file |
| Later: `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The job's `sub` does not match the trust policy: wrong repo name in `terraform.tfvars`, the environment is not named exactly `production`, or the job ran on a branch other than `main` |
