# Walkthrough: set up, understand, then build phase by phase

This file explains what has been built so far, how it works, and exactly what **you** run to get it working. Read it top to bottom once, then follow it step by step. The full specification is in `BRIEF.md`.

**How we work:** every phase in the brief is its own branch and its own pull request (PR). You review and merge each PR before the next phase starts. Nothing is ever pushed straight to `main`.

| Phase | Branch | PR contains | Status |
| --- | --- | --- | --- |
| 1 | `phase-1-bootstrap` | `bootstrap/`, `CLAUDE.md`, `.gitignore`, `.tflint.hcl`, `.checkov.yaml`, this file | Merged (PR #1) |
| 1b | `phase-1-dynamodb-lock` | Lock Terraform at 1.8.0; DynamoDB lock table instead of S3 locking | Merged (PR #2) |
| 1c | `bootstrap-remote-state` | `bootstrap/backend.tf`: bootstrap state in S3 | Merged (PR #3); bootstrap applied |
| 2 | `phase-2-infra` | `infra/` stack, `network` and `web-service` modules, tests; state uses SSE-KMS | Merged (PR #4) |
| 3 | `phase-3-actions` | `.github/workflows/terraform.yml`, `destroy.yml`, `dependabot.yml` | **Built, ready for you**. Merging it deploys (after your approval) |
| 4 | `phase-4-readme` | Top-level `README.md` and handover | Later |

---

## File guide: every file, what it does, by phase

This section is updated with every phase. **Committed** files are in git; **local-only** files exist only on your laptop (git ignores them).

### Phase 1: repository setup and `bootstrap/`

**Repository root**

| File | What it does | Look at |
| --- | --- | --- |
| `BRIEF.md` | The specification for the whole project | Sections 1 (goals), 6 (non-negotiables), 8 (acceptance checks) |
| `CLAUDE.md` | Rules every Claude Code session follows: never apply or destroy, never handle credentials, never push to `main`, pin all versions. Also lists the decisions that override the brief (Terraform 1.8.0, DynamoDB lock, SSE-KMS, public repo) | "Decisions that override BRIEF.md" |
| `WALKTHROUGH.md` | This file | |
| `.gitignore` | Keeps secrets and machine-specific files out of git: state, plans, `.terraform/`, `*.tfvars`, `*.tfbackend` | |
| `.terraform-version` | `1.8.0`. Tells tfenv which Terraform to use | |
| `.tflint.hcl` | TFLint settings: the recommended Terraform rules plus the AWS ruleset (pinned to 0.50.0), which catches things like invalid instance types | `plugin "aws"` |
| `.checkov.yaml` | Checkov (security scanner) settings. Every check we deliberately skip is listed with a one-line reason | The `skip-check` list |

**`bootstrap/`: applied once by hand; creates what the pipeline needs**

| File | What it does | Look at |
| --- | --- | --- |
| `versions.tf` | Requires Terraform exactly 1.8.0 and the AWS provider `~> 6.0` | `required_version` |
| `providers.tf` | AWS provider for `eu-west-2`. `allowed_account_ids` makes Terraform refuse to run against any other account. `default_tags` labels every resource (`Project`, `Environment`, `ManagedBy`, `Repository`, `Component`) | `allowed_account_ids` |
| `variables.tf` | The inputs: `account_id`, `region`, `project_name`, `github_repository`, `existing_oidc_provider_arn`, `state_key`, `production_environment`. Each is typed, described and validated (for example, the account ID must be 12 digits) | `validation` blocks |
| `main.tf` | **State bucket** (versioning, SSE-KMS, lifecycle, public access block, `BucketOwnerEnforced`, TLS-only policy, `prevent_destroy`); **DynamoDB lock table**; **GitHub OIDC provider** (skipped if one already exists) | `locals`, `aws_dynamodb_table.lock` |
| `iam.tf` | The two CI roles. **Trust policies** say *who* may assume each role (the GitHub `sub` claim); **permission policies** say *what* it may do | `plan_trust`, `apply_trust`, `apply` |
| `outputs.tf` | Prints the role ARNs, bucket and table names, and ready-made `gh variable set` commands | `gh_variable_commands` |
| `backend.tf` | Tells Terraform the bootstrap state lives in S3 at `bootstrap/terraform.tfstate`, locked with DynamoDB. The bucket and table names come from `sandbox.s3.tfbackend` at `init` | Added in PR #3 |
| `backend.tf.example` | The template `backend.tf` was copied from during the state migration | |
| `terraform.tfvars.example` | Template for your own `terraform.tfvars` | |
| `README.md` | Bootstrap reference: setup, migration, role-to-GitHub mapping, every apply-role permission explained, teardown | "Apply role permissions" |
| `tests/bootstrap.tftest.hcl` | 11 tests that run without AWS (mock provider): bucket lock-down, OIDC provider create/reuse, each role's trust, plan role can't write S3, lock scope, apply role least privilege, input validation. They run as `plan` because 1.8 can't clean up `prevent_destroy` resources after an `apply` test | Each `run` block's `assert` |
| `.terraform.lock.hcl` | Pins the exact AWS provider build (6.75.0) and its checksums, so every machine and CI uses the same one | |

**Local-only (never committed)**

| File | What it does |
| --- | --- |
| `bootstrap/terraform.tfvars` | Your values: account ID `629953717856`, region, project name, repository |
| `bootstrap/sandbox.s3.tfbackend` | The bucket and lock-table names for `terraform init -backend-config=sandbox.s3.tfbackend` |
| `bootstrap/.terraform/` | Downloaded provider and the saved backend settings. Recreated by `terraform init` |
| `~/.aws/credentials` (outside the repo) | Your `sandbox` profile's access key |

### Phase 2: `infra/`, the stack CI deploys

**Root module: wires the two modules together**

| File | What it does | Look at |
| --- | --- | --- |
| `infra/versions.tf` | Terraform exactly 1.8.0, AWS provider `~> 6.0` | |
| `infra/backend.tf` | State at `infra/terraform.tfstate` in S3, locked in DynamoDB. CI passes the bucket (`TF_STATE_BUCKET`) and table (`TF_LOCK_TABLE`) at `init`. No `encrypt = true`, so state gets the bucket's SSE-KMS default | Comments at the top |
| `infra/providers.tf` | Same account guard and default tags as bootstrap | |
| `infra/variables.tf` | Stack inputs: `account_id`, `region`, `project_name`, `github_repository`, `vpc_cidr` (`10.20.0.0/16`), `azs` (`eu-west-2a`, `eu-west-2b`), `nat_gateway_mode` (`single`), `allowed_cidrs`, `instance_type` (`t2.micro`), `certificate_arn` | Defaults |
| `infra/main.tf` | Calls `network`, then `web_service`, passing it the VPC, both public subnets and the first private subnet | How outputs of one module feed the other |
| `infra/outputs.tf` | `app_url`, `alb_dns_name`, `vpc_id`, `instance_id` | |
| `infra/.terraform.lock.hcl` | Provider pin, as in bootstrap | |

**`infra/modules/network/`: the VPC and everything in it**

| File | What it does | Look at |
| --- | --- | --- |
| `main.tf` | Builds the network. Every per-AZ resource uses `for_each` keyed by AZ name, so adding or removing a zone never renumbers the others:<br>• **VPC** with DNS on, **internet gateway**<br>• **Public subnets** `/24` (`10.20.0.0/24`, `10.20.1.0/24`), no auto public IPs<br>• **Private subnets** `/20` (`10.20.16.0/20`, `10.20.32.0/20`)<br>• **Elastic IP + NAT gateway**: one (`single`) or one per AZ (`per_az`)<br>• **Route tables**: public → internet gateway; each private → its NAT<br>• **Default security group** adopted and emptied<br>• **S3 gateway endpoint** on the private route tables (free; S3 traffic skips the NAT)<br>• **Flow logs** to `/pairing-demo/vpc-flow-logs` with their own IAM role | `local.nat_for_az`, `aws_route.private_nat` |
| `variables.tf` | `name`, `cidr_block` (must be `/16`–`/20`), `azs` (2–3 distinct), `nat_gateway_mode`, `flow_log_retention_days` (30) | The validations |
| `outputs.tf` | `vpc_id`, `public_subnet_ids`, `private_subnet_ids` (in AZ order), `nat_public_ips` | |
| `versions.tf` | Version pins | |

**`infra/modules/web-service/`: load balancer and web server**

| File | What it does | Look at |
| --- | --- | --- |
| `main.tf` | **Security groups**, each rule a separate described resource: ALB accepts 80 (and 443 with a certificate) from `allowed_cidrs` and may only send to the instance on 8080; the instance accepts 8080 **only from the ALB's group** and may only send HTTPS out. No SSH.<br>**ALB** (internet-facing, both public subnets, drops invalid headers), **target group** (HTTP 8080, health check `/` → 200, 30 s deregistration), **listener** on 80 (forward, or redirect to 443 when `certificate_arn` is set) and optional **HTTPS listener**.<br>**Instance role** with `AmazonSSMManagedInstanceCore` only (Session Manager instead of SSH).<br>**EC2 instance**: latest Amazon Linux 2023 via `resolve:ssm:`, `t2.micro`, private subnet, no public IP, IMDSv2 required (hop limit 1), encrypted gp3, replaced if user data changes. **Target group attachment** registers it | The five `aws_vpc_security_group_*_rule` resources, `metadata_options` |
| `user_data.sh.tftpl` | The script the instance runs on first boot: gets a metadata token (IMDSv2), reads its instance ID and AZ, writes `/opt/app/index.html`, and starts `python3 -m http.server 8080` as a systemd service with `DynamicUser=yes` (a throwaway non-root user). Nothing is installed | The `[Service]` section |
| `variables.tf` | `name`, `vpc_id`, `public_subnet_ids` (2+), `private_subnet_id`, `instance_type`, `app_port` (1024–65535, so non-root), `allowed_cidrs` (valid IPv4), `certificate_arn`, `enable_deletion_protection` | |
| `outputs.tf` | `alb_dns_name`, `app_url` (http or https), `instance_id`, `target_group_arn` | |
| `versions.tf` | Version pins | |

**`infra/tests/`: 10 tests, no AWS needed (mock provider, `command = apply` because `infra/` has no `prevent_destroy`)**

| File | What it proves |
| --- | --- |
| `network.tftest.hcl` | Two public and two private subnets keyed by AZ; private subnets are `/20`; one NAT in `single` mode and two in `per_az`; each private route uses the right NAT; the default security group has no rules; the S3 endpoint is on every private route table; flow logs capture all traffic; a `/8` CIDR and a single AZ are rejected |
| `web_service.tftest.hcl` | The instance is private (no public IP), IMDSv2-only and encrypted; its group admits only 8080 from the ALB's group; port 80 forwards to the target group with no certificate, and redirects with one (plus a 443 listener); an invalid CIDR is rejected |

**Changed in Phase 2 outside `infra/`**

| File | Change |
| --- | --- |
| `bootstrap/backend.tf`, `backend.tf.example` | Removed `encrypt = true` so state uses SSE-KMS (needed one `init -reconfigure`) |
| `bootstrap/README.md` | "State encryption: SSE-KMS" section |
| `.checkov.yaml` | 10 reasoned skips for the infra stack (HTTP-only listener, no access logs, no WAF, deletion protection off, no detailed monitoring, flow-log retention and KMS key, t2.micro not EBS-optimised, public port 80 on the ALB, HTTP to the target) |
| `CLAUDE.md` | Test rule clarified; KMS and public-repo rules added |

### Phase 3: GitHub Actions, the pipeline

| File | What it does | Look at |
| --- | --- | --- |
| `.github/workflows/terraform.yml` | The pipeline. Runs on pull requests and pushes to `main` that touch `infra/`, `bootstrap/`, `.tflint.hcl`, `.checkov.yaml` or the workflow itself, and by hand (`workflow_dispatch`). Three jobs: **checks → plan → apply** (details below) | `concurrency`, the `if:` on `plan` and `apply` |
| `.github/workflows/destroy.yml` | Manual teardown of the **infra stack only**. You must type `pairing-demo` and approve in `production`. It makes a destroy plan, shows it in the run summary, then applies exactly that. Bootstrap is never touched | The "Check the confirmation" step |
| `.github/dependabot.yml` | Once a month, opens PRs to update the pinned action SHAs and the AWS provider in the `bootstrap/` and `infra/` lock files. Terraform itself stays at 1.8.0 | |

**The three jobs in `terraform.yml`**

| Job | Runs when | AWS access | What it does |
| --- | --- | --- | --- |
| `checks` | Always | **None** | `terraform fmt -check`; `init -backend=false`, `validate` and `test` for `bootstrap/` and `infra/`; TFLint (v0.66.0, AWS ruleset 0.50.0); Checkov 3.4.14 with `.checkov.yaml` |
| `plan` | After `checks` passes. Skipped for PRs from forks (they get no OIDC token) | **Plan role** via OIDC | `init` with the bucket and lock table from repository variables, then `plan -out=tfplan -detailed-exitcode`. Exit code 2 means "changes", so it sets `has_changes`. Writes the plan to the run summary with add/change/destroy counts. **On a PR:** posts one comment with the plan and updates it on every push (truncated to 60,000 characters). **On `main` with changes:** uploads `tfplan` as an artifact kept for 1 day |
| `apply` | Only on `main`, only if `has_changes` is true | **Apply role** via OIDC | Runs in the `production` environment, so it **waits for your approval**. Then downloads the exact `tfplan` the plan job made and runs `terraform apply tfplan` (no re-plan). Writes `app_url` to the run summary |

**How each job's OIDC `sub` matches the trust policies from Phase 1**

| Job | GitHub puts this `sub` in its token | Trust policy that accepts it (`bootstrap/iam.tf`) |
| --- | --- | --- |
| `plan` on a pull request | `repo:lathar-maddy86@13904256/tf-test@1491819313:pull_request` | `plan_trust` (first value) |
| `plan` on `main` (push or manual run) | `repo:lathar-maddy86@13904256/tf-test@1491819313:ref:refs/heads/main` | `plan_trust` (second value) |
| `apply`, `destroy` (`environment: production`) | `repo:lathar-maddy86@13904256/tf-test@1491819313:environment:production` | `apply_trust` (only value) |
| Anything else (other branches, tags, forks) | something else, or no token at all | **none**: `AssumeRoleWithWebIdentity` is refused |

GitHub now writes the repository part as `OWNER@OWNER_ID/REPO@REPO_ID` (numeric IDs). That stops a deleted-and-recreated repo or a renamed account with the same name from matching the trust policy. The brief shows the older `repo:OWNER/REPO:...` form; bootstrap supports both through the `github_ids` variable.

When a job declares `environment:`, GitHub puts the environment in the `sub` *instead of* the branch. That's why the apply job can't use the plan role, and nothing outside `production` can use the apply role.

**Safety details worth knowing (for interviews too)**

- **No AWS keys anywhere.** The only settings are the six repository *variables*; the Secrets tab is empty.
- **Every action is pinned to a full commit SHA** with its tag in a comment, for example `actions/checkout@3d3c42e… # v7.0.1`. A tag can be moved to different code, but a SHA always points at the same code. All 8 SHAs were checked against their tags with `git ls-remote`.
- **`permissions: contents: read`** at the top. Only `plan` and `apply` get `id-token: write` (needed for OIDC), and only `plan` gets `pull-requests: write` (for the comment).
- **`concurrency`:** one run per branch at a time. Old PR runs are cancelled when you push again; runs on `main` are **never** cancelled, so an apply can't stop halfway. `destroy.yml` uses the same group, so it can't overlap an apply.
- **Apply uses the saved plan:** what you approve is exactly what runs. If anything changed in between, Terraform refuses the stale plan instead of doing something you didn't review.
- **The plan artifact lives 1 day:** plan files can contain sensitive values.
- **Public repo:** no `pull_request_target`; fork PRs don't get the `plan` job, and `checks` runs without AWS access.
- **`persist-credentials: false`** on checkout: the GitHub token isn't left on disk for later steps.

**What happens when you use it**

```
feature branch ─push─▶ PR opened
                        ├─ checks ✔
                        └─ plan ✔  → comment on the PR: "N to add, …"      (no AWS changes)
you merge the PR ─────▶ push to main
                        ├─ checks ✔
                        ├─ plan ✔  → run summary shows the plan, tfplan uploaded
                        └─ apply ⏸ "Waiting for review" → you click Review deployments → Approve
                                   → terraform apply tfplan → summary shows app_url
```

### How a request reaches the web page (Phase 2 design)

```
your browser ──HTTP :80──▶ ALB (public subnets, ALB security group)
                              │ forwards to target group, HTTP :8080
                              ▼
                  EC2 t2.micro (private subnet 10.20.16.0/20, instance security group:
                  only :8080 from the ALB group)  ── python http.server serves index.html
                              │ outbound only (updates, Session Manager)
                              ▼
                  NAT gateway (public subnet) ──▶ internet gateway ──▶ internet
```

The instance has no public IP, so nothing on the internet can reach it directly. The only way in is through the ALB, and the only port open is 8080.

---

## Part A: What was done in Phase 1

### Decision: Terraform 1.8.0 with DynamoDB locking (changes the brief)

You chose to stay on **Terraform 1.8.0** instead of upgrading. The brief assumed Terraform 1.12+ with S3-native locking (`use_lockfile`), which only exists from 1.10. So:

- `required_version = "1.8.0"` exactly, plus a `.terraform-version` file for tfenv. CI (Phase 3) will use 1.8.0 too.
- Bootstrap adds a DynamoDB table `pairing-demo-tflock` for state locks.
- Both CI roles get DynamoDB item access to **only** the infra state's lock and checksum items, and the plan role now has **no S3 write access at all**.
- `bootstrap/` tests use `command = plan`. On 1.8, an `apply` test's clean-up tries to destroy the `prevent_destroy` resources and fails the suite. (`infra/` has no such resources, so its tests use `apply`.)

### Files

See the **File guide** above.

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
| A pull request | `repo:lathar-maddy86@13904256/tf-test@1491819313:pull_request` | plan |
| A push to `main` | `repo:lathar-maddy86@13904256/tf-test@1491819313:ref:refs/heads/main` | plan |
| A job with `environment: production` | `repo:lathar-maddy86@13904256/tf-test@1491819313:environment:production` | apply |
| Any other branch, fork or tag | something else | **none** |

The apply role can only be reached through the `production` environment, and you will make that environment need your approval (step 7). So nothing can change AWS without you clicking **Approve**.

---

## Part C: What you run, step by step

> **Status: completed on 2026-12-11.** Bootstrap is applied (15 resources), its state is in S3, the six variables are set, and the `production` environment has you as required reviewer. The repository was made public so GitHub offers required reviewers. `gh` isn't installed, so the PRs and variables were done in the browser rather than with the `gh` commands below.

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
- `terraform test` suites with a mock provider: 10 passed on Terraform 1.8.0. Checkov 102 passed, 0 failed.
- State uses the bucket's SSE-KMS default (`encrypt = true` removed from every backend).
- **Merging creates nothing in AWS:** no workflow exists yet to deploy it.
- **Built:** see the File guide, Phase 2.

### Phase 3: GitHub Actions (PR 5)

**Built:** see the File guide, Phase 3. Checked locally: actionlint 1.7.12 with shellcheck 0.12.0 (no problems); the `checks` job's exact commands on a clean copy with Terraform 1.8.0 (fmt, validate, 11 + 10 tests, TFLint, Checkov 0 failed); all 8 action SHAs match their tags.

**Your steps**

1. **Open the PR.** Its `checks` and `plan` jobs run. `plan` is the **first real OIDC login** with the plan role. Expect a PR comment with **38 to add, 0 to change, 0 to destroy** (24 network, 14 web service). Nothing changes in AWS yet.
2. **Read the plan comment.** If `plan` fails, paste the error to Claude Code (see Troubleshooting below).
3. **Merge the PR.** On `main`: `checks`, `plan`, then `apply` shows **Waiting for review**.
4. **Approve:** open the run, click **Review deployments**, tick `production`, then **Approve and deploy**. From here the stack costs roughly **$70–90 a month** while it runs (mostly the NAT gateway, the ALB and public IPv4 addresses).
5. **Open the app:** the apply job's summary shows `app_url`. Allow 2–3 minutes for the instance to pass health checks. The page shows the instance ID and AZ.
6. **Protect `main`** (now that the checks have run once): *Settings → Branches → Add branch ruleset* (or classic rule) for `main`: require a pull request, and require the status checks **`checks`** and **`plan`**.
7. **When you've finished practising:** *Actions → destroy → Run workflow*, type `pairing-demo`, then approve. Bootstrap stays (it costs pennies).

### Phase 4: README (PR 4)

- The architecture, the requirement-to-file map, the daily flow, cost, how to destroy, troubleshooting and next steps.

---

## Troubleshooting the pipeline

| Symptom | Cause and fix |
| --- | --- |
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The job's `sub` doesn't match the trust policy. See the exact `sub` GitHub sent in CloudTrail: `aws cloudtrail lookup-events --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRoleWithWebIdentity` (field `userIdentity.userName`, a few minutes' delay). First hit in this repo: GitHub sent `repo:OWNER@ID/REPO@ID:...` while the roles expected `repo:OWNER/REPO:...`. Fixed by setting `github_ids` in `bootstrap/terraform.tfvars` and re-applying bootstrap. Also check the environment is named exactly `production` and the run is on `main` or a PR |
| `Could not load credentials` / `role-to-assume` empty | A repository variable is missing or misspelt (`PLAN_ROLE_ARN`, `APPLY_ROLE_ARN`) |
| `Invalid value for variable "account_id"` | `AWS_ACCOUNT_ID` variable missing |
| `AccessDenied` on `s3:GetObject` / `dynamodb:PutItem` during `init` or `plan` | `TF_STATE_BUCKET` or `TF_LOCK_TABLE` doesn't match bootstrap's outputs |
| `apply` never starts / "deployment rejected" | The `production` environment's branch rule doesn't allow `main`, or nobody approved |
| `Error acquiring the state lock` | Another run holds the lock. Make sure no run is active, then run `terraform force-unlock <LOCK_ID>` locally with the sandbox profile |
| `AccessDenied` for an action during `apply` | The apply role lacks a permission the stack needs. Paste the error to Claude Code; the fix is a bootstrap PR that you apply by hand |
| Target unhealthy, page doesn't load | Wait 3 minutes. Then check: instance security group allows 8080 from the ALB; the user data log `/var/log/cloud-init-output.log` (Session Manager: *EC2 → instance → Connect → Session Manager*) |
| Plan shows the instance being replaced on every run | The `resolve:ssm:` AMI is resolved differently each time. Paste the plan to Claude Code |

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
