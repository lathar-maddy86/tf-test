# Brief for Claude Code: AWS network and web service, deployed by GitHub Actions with OIDC

## How to use this brief

1. Create an empty GitHub repository (private is fine) and clone it.
2. Copy this file into the repository root as `BRIEF.md` and fill in section 0.
3. Open Claude Code in the repository and say:

   > Read BRIEF.md. Build it phase by phase on a feature branch. Stop at each checkpoint, show me what you did, and wait for me before continuing.

4. Do the manual steps in section 9 when Claude Code reaches them.

---

## 0. Fill in before starting

| Setting | Value | Notes |
| --- | --- | --- |
| GitHub repository | `<OWNER>/<REPO>` | Used in the OIDC trust policies. Must match exactly |
| AWS account ID | `<123456789012>` | A sandbox account, not production |
| AWS region | `eu-west-2` | London |
| Project name | `pairing-demo` | Prefix for every resource name and IAM role |
| Approver | `<your GitHub username>` | Required reviewer on the `production` environment |
| Allowed client CIDRs | `["0.0.0.0/0"]` | Who can reach the load balancer. Narrow it to your IP if you like |
| NAT gateways | `single` | `single` (cheaper) or `per_az` |

---

## 1. Goal

Build a repository that does all five of these. Section 8 has the acceptance checks for each one.

1. **Creates a stack in my AWS account** with Terraform.
2. **Uses OIDC**: GitHub Actions gets short-lived AWS credentials. No access keys anywhere, ever.
3. **When a branch is merged to `main`, it first plans the changes, then applies them.** Pull requests get a plan only. The apply job runs in a GitHub Environment so a reviewer can approve it.
4. **Creates a VPC and a complete network**: public and private subnets in two availability zones, internet gateway, NAT, route tables, a locked-down default security group, an S3 gateway endpoint and VPC flow logs.
5. **Runs a service behind a load balancer**: an internet-facing Application Load Balancer, a target group, and one `t2.micro` EC2 instance in a private subnet serving a web page.

---

## 2. Rules you must follow

- **Never run `terraform apply`, `terraform destroy`, or any AWS command that changes anything.** You may run `terraform fmt`, `terraform init -backend=false`, `terraform validate`, `terraform test`, `tflint` and `checkov`. I run the one-time bootstrap myself; GitHub Actions does everything after that.
- **Never ask for, print, store or commit credentials.** No access keys, no tokens, no `.tfvars` with secrets. If you need a value only I have, stop and ask.
- **Don't trigger any workflow**, including the destroy workflow.
- Work on a feature branch, in small commits with clear messages. Open a pull request at the end. Never push to `main` and never force-push.
- Pin every version: Terraform, providers, modules, TFLint plugins, Checkov and GitHub Actions (to full commit SHAs, see section 6.4).
- Follow `terraform fmt` exactly. Every module needs typed and described variables, validation where it makes sense, and described outputs.
- Stop at each **checkpoint** and summarise what you built, what you ran and what passed.
- If anything in this brief is wrong, out of date or impossible, tell me instead of working around it.
- Create a `CLAUDE.md` in the repository root that repeats these rules for future sessions.

---

## 3. Architecture

```
                         Internet
                            |
                     ALB (HTTP :80)            public subnets, 2 AZs
                            |
                  Target group (HTTP :8080)
                            |
             EC2 t2.micro, Amazon Linux 2023      private subnet, AZ a
             IMDSv2 only, no public IP, SSM access
                            |
                 NAT gateway -> internet gateway     (outbound only)

GitHub Actions --OIDC--> plan role  (pull requests, and main before apply)
               --OIDC--> apply role (only the "production" environment)
Terraform state: S3 bucket, versioned and encrypted, native locking (use_lockfile)
```

Defaults: VPC `10.20.0.0/16`, two zones (`eu-west-2a`, `eu-west-2b`), public subnets `/24`, private subnets `/20`.

---

## 4. Repository layout

```
.github/
  workflows/
    terraform.yml        checks, plan on PR, plan then apply on merge to main
    destroy.yml          manual teardown with typed confirmation and approval
  dependabot.yml         GitHub Actions and Terraform updates
bootstrap/               run once from my laptop: state bucket, OIDC provider, CI roles
infra/                   the stack that CI deploys
  backend.tf             partial S3 backend (bucket passed by CI)
  versions.tf
  providers.tf
  main.tf                calls the two modules
  variables.tf
  outputs.tf
  modules/
    network/             VPC and everything in it
    web-service/         ALB, target group, EC2 instance, security groups, instance role
  tests/                 terraform test files (mock_provider, no AWS needed)
.tflint.hcl
.checkov.yaml            every skip listed with a reason
.gitignore
CLAUDE.md
README.md
```

---

## 5. Build phases

### Phase 1: `bootstrap/` (I apply it once, locally)

This creates what the pipeline needs before it can run. Use local state for the first apply, and add instructions to migrate it into the new bucket afterwards (`terraform init -migrate-state`).

**State bucket**

- Name `<project>-tfstate-<account id>`.
- Versioning on, SSE-KMS (AWS managed key is fine), all four public access block settings on, `BucketOwnerEnforced`, a bucket policy that denies non-TLS requests, and `prevent_destroy`.

**GitHub OIDC provider**

- URL `https://token.actions.githubusercontent.com`, audience `sts.amazonaws.com`, no thumbprint.
- An `existing_oidc_provider_arn` variable: when set, reuse that provider instead of creating one (an account can only have one per URL).

**Plan role** `<project>-github-plan`

- Trust: `sts:AssumeRoleWithWebIdentity` from the provider, `StringEquals` on `aud = sts.amazonaws.com` and `sub` in:
  - `repo:<OWNER>/<REPO>:pull_request`
  - `repo:<OWNER>/<REPO>:ref:refs/heads/main`
- Permissions:
  - AWS managed `ReadOnlyAccess`, so `plan` can refresh everything.
  - On the state bucket: `s3:ListBucket`, `s3:GetObject` on the state key, and `s3:PutObject` and `s3:DeleteObject` on the lock file (`<state key>.tflock`) only.
  - `ssm:GetParameters` on `arn:aws:ssm:<region>::parameter/aws/service/ami-amazon-linux-latest/*`.

**Apply role** `<project>-github-apply`

- Trust: as above, but `sub` must equal `repo:<OWNER>/<REPO>:environment:production`. Nothing else may assume it.
- Permissions (least privilege for this stack, not `AdministratorAccess`):
  - `ReadOnlyAccess`.
  - `ec2:*` and `elasticloadbalancing:*`, with a condition that `aws:RequestedRegion` equals the region.
  - IAM role and instance profile management limited to `arn:aws:iam::<account>:role/<project>-*` and `arn:aws:iam::<account>:instance-profile/<project>-*`: create, delete, get, tag, untag, update, put, delete and get role policy, attach and detach role policy, list policies, and add or remove a role from an instance profile.
  - `iam:PassRole` on `role/<project>-*` only, with `iam:PassedToService` in `ec2.amazonaws.com` and `vpc-flow-logs.amazonaws.com`.
  - `iam:CreateServiceLinkedRole` where `iam:AWSServiceName` is `elasticloadbalancing.amazonaws.com` (the first load balancer in an account creates it).
  - CloudWatch Logs actions on `log-group:/<project>/*`, plus `logs:DescribeLogGroups`.
  - `ssm:GetParameters` on the Amazon Linux parameters above (needed to launch an instance from a `resolve:ssm:` AMI).
  - Read and write on the state object and its lock file.

**Outputs:** both role ARNs and the bucket name, plus the exact `gh variable set` commands for section 9.

**Checkpoint 1.** Show the trust policies and the apply role's permissions. Explain each permission in one line.

### Phase 2: `infra/` stack and modules

**Versions:** Terraform `>= 1.12` (CI uses 1.17.3); `hashicorp/aws` `~> 6.0` (6.75.0 is current).

**Backend:** `backend "s3" {}` with `key = "infra/terraform.tfstate"`, `region`, `encrypt = true` and `use_lockfile = true`. The bucket name comes from `-backend-config` in CI.

**Provider:** `allowed_account_ids = [var.account_id]` so it can never touch the wrong account, and `default_tags` with `Project`, `Environment = "sandbox"`, `ManagedBy = "terraform"` and `Repository`.

**`modules/network`**

- Inputs: `name`, `cidr_block` (validated: /16 to /20), `azs` (validated: exactly 2 to 3 distinct), `nat_gateway_mode` (`single` or `per_az`), `flow_log_retention_days` (default 30).
- Resources, all keyed by AZ name with `for_each` (no `count` for anything that varies):
  - VPC with DNS support and hostnames on.
  - Internet gateway.
  - Public subnets (`cidrsubnet(cidr, 8, i)`, `map_public_ip_on_launch = false`) and private subnets (`cidrsubnet(cidr, 4, i + 1)`).
  - Elastic IPs (`domain = "vpc"`) and NAT gateways: one, or one per AZ.
  - Public route table with `0.0.0.0/0` to the internet gateway; one private route table per AZ with `0.0.0.0/0` to its NAT gateway (or the single one); associations for every subnet.
  - `aws_default_security_group` with no rules.
  - S3 gateway endpoint attached to the private route tables.
  - VPC flow logs to a CloudWatch log group `/<project>/vpc-flow-logs`, with its own IAM role.
- Outputs: `vpc_id`, `public_subnet_ids`, `private_subnet_ids` (in `azs` order), `nat_public_ips`.

**`modules/web-service`**

- Inputs: `name`, `vpc_id`, `public_subnet_ids`, `private_subnet_id`, `instance_type` (default `"t2.micro"`), `app_port` (default `8080`), `allowed_cidrs`, `certificate_arn` (default `null`).
- Security groups, with rules as separate `aws_vpc_security_group_*_rule` resources, each with a description:
  - ALB: inbound 80 (and 443 when a certificate is given) from `allowed_cidrs`; outbound only `app_port` to the instance's group.
  - Instance: inbound `app_port` from the ALB's group only; outbound 443 to `0.0.0.0/0` (updates and Session Manager). No port 22.
- ALB: internet-facing, in both public subnets, `drop_invalid_header_fields = true`, deletion protection off (it's a sandbox; make it a variable).
- Target group: HTTP on `app_port`, target type `instance`, health check on `/` expecting 200, deregistration delay 30 seconds.
- Listener on 80 forwarding to the target group. If `certificate_arn` is set, add a 443 listener with a modern TLS policy and make 80 redirect to 443.
- EC2 instance:
  - `ami = "resolve:ssm:/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"`.
  - `instance_type = var.instance_type`, in the private subnet, `associate_public_ip_address = false`.
  - `metadata_options`: `http_tokens = "required"`, `http_put_response_hop_limit = 1`.
  - Encrypted gp3 root volume.
  - Instance profile with `AmazonSSMManagedInstanceCore` only.
  - `user_data_replace_on_change = true`.
  - User data: write `/opt/app/index.html` showing the instance ID and AZ (read from IMDSv2 with a token), then run `python3 -m http.server <app_port>` from that folder as a systemd service with `DynamicUser=yes`. Python is already on Amazon Linux 2023, so nothing is installed and no secrets are needed.
- Target group attachment for the instance.
- Outputs: `alb_dns_name`, `app_url`, `instance_id`, `target_group_arn`.

**`infra/` root:** calls both modules and outputs `app_url`, `alb_dns_name`, `vpc_id` and `instance_id`.

**Tests** (`infra/tests/*.tftest.hcl`, using `mock_provider "aws" {}` so they need no account):

- network: two public and two private subnets keyed by AZ; private subnets are /20; one NAT in `single` mode and two in `per_az`; each private route uses the right NAT; the default security group has no rules; validation rejects a /8 CIDR and a single AZ (`expect_failures`).
- web-service: the instance has no public IP, IMDSv2 is required and the root volume is encrypted; the instance's group only admits `app_port` from the ALB's group; the listener forwards to the target group; the 443 listener exists only when `certificate_arn` is set.

**Checkpoint 2.** Run `fmt -check`, `init -backend=false`, `validate`, `tflint` and `terraform test` for `bootstrap/` and `infra/`, and show the results.

### Phase 3: GitHub Actions

#### `terraform.yml`

**Triggers**

- `pull_request` on `infra/**` and the workflow file.
- `push` to `main` on the same paths.
- `workflow_dispatch`.

**Top level**

- `permissions: contents: read`.
- `concurrency` group `terraform-${{ github.ref }}`, with `cancel-in-progress` true for pull requests and false for `main`, so an apply is never cancelled halfway.
- `env`: `TF_IN_AUTOMATION=true`, `TF_INPUT=false`, the region, and Terraform 1.17.3.

**Job `checks` (no AWS access)**

`terraform fmt -check -recursive`, `init -backend=false`, `validate`, `tflint` (with the AWS ruleset, pinned), `terraform test`, and Checkov (pinned) with `.checkov.yaml`.

**Job `plan` (needs `checks`)**

- Permissions: `contents: read`, `id-token: write`, plus `pull-requests: write` on pull requests.
- Log in with `aws-actions/configure-aws-credentials` using `vars.PLAN_ROLE_ARN`.
- `terraform init -backend-config="bucket=${{ vars.TF_STATE_BUCKET }}"`.
- Run `terraform plan -out=tfplan -detailed-exitcode`. Exit code 2 means changes, so capture it instead of letting the step fail:

  ```bash
  set +e
  terraform plan -input=false -no-color -out=tfplan -detailed-exitcode
  code=$?
  set -e
  if [ "$code" -eq 1 ]; then exit 1; fi
  if [ "$code" -eq 2 ]; then echo "has_changes=true" >> "$GITHUB_OUTPUT"; else echo "has_changes=false" >> "$GITHUB_OUTPUT"; fi
  ```

- Write `terraform show -no-color tfplan` to the job summary, and count adds, changes and destroys from `terraform show -json tfplan`.
- On pull requests: post or update one PR comment with the plan, using `actions/github-script`. Truncate it safely, because comments are limited to 65,536 characters.
- On `main`: upload `tfplan` as an artifact with `retention-days: 1`, because plan files can contain sensitive values.
- Expose `has_changes` as a job output.

**Job `apply` (push to `main` only)**

- `needs: plan`, and only if `needs.plan.outputs.has_changes == 'true'`.
- `environment: production`, so the required reviewer approves after reading the plan in the plan job's summary.
- Log in with `vars.APPLY_ROLE_ARN`, download the artifact, `init` with the same backend config, then `terraform apply -input=false tfplan`.
- Write `app_url` to the job summary.

This gives requirement 3 exactly: **merge, then plan, then approve, then apply the reviewed plan.**

#### `destroy.yml`

- `workflow_dispatch` with a required input `confirm`. The job fails unless it equals the project name.
- `environment: production`, apply role.
- `terraform plan -destroy -out=destroy.tfplan`, show it in the summary, then `terraform apply destroy.tfplan`.
- It must never run automatically. You (Claude Code) must never trigger it.

#### Pinned action versions

These are the latest releases at the time of writing. Check each SHA still matches its tag (`git ls-remote https://github.com/<action> refs/tags/<tag>`) and use the SHA with the tag in a comment, for example `uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`.

| Action | Tag | Commit SHA |
| --- | --- | --- |
| `actions/checkout` | v7.0.1 | `3d3c42e5aac5ba805825da76410c181273ba90b1` |
| `hashicorp/setup-terraform` | v4.0.1 | `dfe3c3f87815947d99a8997f908cb6525fc44e9e` |
| `aws-actions/configure-aws-credentials` | v6.3.2 | `dc15517bef6b1d2dbba9c6871a971c61ecfbc08e` |
| `actions/upload-artifact` | v7.0.2 | `cf430e030ddbb5b0abf93d22962f4752f3646cd9` |
| `actions/download-artifact` | v8.0.2 | `9000827ccba6bdab643e8b6fd33ac0654aef8333` |
| `actions/github-script` | v9.0.0 | `3a2844b7e9c422d3c10d287c895573f7108da1b3` |
| `terraform-linters/setup-tflint` | v6.3.2 | `6ffdbaa3be476b3431f7275c26966ef32ff60337` |
| `actions/setup-python` | v7.1.0 | `6d4fd22b20465ccc0f7354476588e8df7c9ca0e0` |

Use `terraform_wrapper: false` on `setup-terraform` so exit codes and output aren't altered. TFLint v0.66.0; Checkov 3.4.14.

#### Other files

- `dependabot.yml`: monthly updates for `github-actions` and for Terraform in `/bootstrap` and `/infra`.
- `.checkov.yaml`: list every skipped check with a one-line reason. Expected candidates are an HTTP-only listener when no certificate is given, no ALB access logs, no WAF, ALB deletion protection off, no detailed EC2 monitoring, and flow logs with 30-day retention and no customer managed key. Each is a sandbox cost or scope decision.

**Checkpoint 3.** Show both workflows. Explain how the OIDC `sub` claim for each job matches the trust policies from phase 1. If `actionlint` is available, run it.

### Phase 4: README and handover

The README must include:

- The architecture diagram, and the five requirements with where each is implemented.
- One-time setup (section 9 below) as copy-paste commands.
- The daily flow: branch, pull request (plan comment), merge, plan, approve, apply, open `app_url`.
- **Cost:** roughly $70 to $90 a month if left running in `eu-west-2`. The biggest items are the NAT gateway, the load balancer and public IPv4 addresses; the `t2.micro` may be covered by the free tier. Point to the AWS Pricing Calculator and say: destroy it after each practice session.
- How to destroy (the destroy workflow, then optionally `bootstrap/` by hand).
- Troubleshooting:
  - `Not authorized to perform sts:AssumeRoleWithWebIdentity` means the `sub` doesn't match the trust policy.
  - A stuck state lock: check no run is active, then `terraform force-unlock`.
  - Unhealthy targets: check the instance security group, the app port and the user data log (`/var/log/cloud-init-output.log` via Session Manager).

**Checkpoint 4.** Open a pull request from the feature branch with a description that maps every requirement to files. Don't merge it.

---

## 6. Non-negotiables (review these before the pull request)

- No AWS keys, tokens or account secrets anywhere in the repository or the workflow logs.
- The apply role can only be assumed from the `production` environment.
- The plan role can't change anything except the state lock file.
- Every action is pinned to a commit SHA; every Terraform provider and module is version-pinned.
- No `0.0.0.0/0` inbound except HTTP or HTTPS to the load balancer from `allowed_cidrs`.
- The instance has no public IP, no SSH and IMDSv2 only.
- `terraform fmt`, `validate`, `tflint`, `terraform test` and Checkov all pass in CI.

---

## 7. Out of scope (mention as next steps in the README)

- HTTPS with a real domain (Route 53 and ACM).
- An Auto Scaling group instead of a single instance.
- Separate accounts per environment; promotion from dev to prod.
- ALB access logs and WAF.
- Permissions boundaries on the roles the stack creates.

---

## 8. Acceptance checks

| # | Requirement | How to prove it |
| --- | --- | --- |
| 1 | Stack in my AWS account | After the first approved apply, `terraform state list` shows the VPC, subnets, NAT, ALB, target group and instance; resources carry the project tags; `allowed_account_ids` matches my account |
| 2 | OIDC | No AWS secrets in the repository's Actions secrets; the logs show `Assuming role with OIDC`; CloudTrail shows `AssumeRoleWithWebIdentity` from `token.actions.githubusercontent.com` |
| 3 | Merge, then plan, then apply | A pull request shows a plan comment and no apply; after merge the run shows `checks`, then `plan`, then `apply` waiting for approval, then applying the uploaded plan |
| 4 | VPC and complete network | 2 public and 2 private subnets in 2 AZs, internet gateway, NAT with an Elastic IP, routes as specified, locked-down default security group, S3 gateway endpoint, flow logs arriving in CloudWatch |
| 5 | ALB, target group and `t2.micro` | `curl http://<alb_dns_name>` returns the page with the instance ID; the target shows healthy; the instance type is `t2.micro`, in a private subnet with no public IP |

---

## 9. What I (Maddy) do by hand

1. Log in to the sandbox account with an admin role (`aws sso login --profile <sandbox>`).
2. Bootstrap:

   ```bash
   cd bootstrap
   terraform init
   terraform apply
   ```

   Then migrate its state into the new bucket, as the README explains.
3. Set the repository variables printed by the bootstrap outputs, for example:

   ```bash
   gh variable set PLAN_ROLE_ARN --body "<plan role arn>"
   gh variable set APPLY_ROLE_ARN --body "<apply role arn>"
   gh variable set TF_STATE_BUCKET --body "<bucket name>"
   gh variable set AWS_REGION --body "eu-west-2"
   ```

4. In GitHub, go to Settings > Environments and create `production`. Add myself as a required reviewer and allow deployments from `main` only.
5. Protect `main`: require a pull request and the `checks` and `plan` jobs to pass.
6. Merge the pull request. Watch the plan, approve, and open `app_url`.
7. When I've finished practising, run the destroy workflow.

---

## 10. Interview talking points this repo gives me

- Why OIDC with two roles, and how the `sub` claim ties each role to a pull request, a branch or an environment.
- Why apply the saved plan rather than re-planning, and why the artifact has a 1-day retention.
- Why `concurrency` with `cancel-in-progress: false` on `main`.
- Why `for_each` keyed by AZ, /20 private subnets, and one NAT versus one per AZ.
- Why the instance is private with IMDSv2, SSM instead of SSH, and runs as a non-root user on 8080.
- Why `allowed_account_ids`, `use_lockfile`, versioned state and `prevent_destroy` on the state bucket.
- What I'd add for production: HTTPS, WAF, access logs, an Auto Scaling group, separate accounts and permissions boundaries.