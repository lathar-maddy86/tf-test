# CLAUDE.md

Rules for any Claude Code session in this repository. `BRIEF.md` is the full specification.

## Never

- Never run `terraform apply`, `terraform destroy`, or any AWS command that changes anything.
  Allowed: `terraform fmt`, `terraform init -backend=false`, `terraform validate`, `terraform test`, `tflint`, `checkov`.
- Never ask for, print, store or commit credentials (access keys, tokens, `.tfvars` with secrets).
  If a value only the owner has is needed, stop and ask.
- Never trigger a GitHub Actions workflow, including `destroy.yml`.
- Never push to `main` and never force-push.

## Always

- Work on a feature branch in small commits with clear messages; open a pull request at the end.
- Pin every version: Terraform, providers, modules, TFLint plugins, Checkov, and GitHub Actions (full commit SHA with the tag in a comment).
- Follow `terraform fmt` exactly. Every variable is typed and described, with validation where it makes sense; every output is described.
- Stop at each checkpoint in `BRIEF.md` and summarise what was built, what was run and what passed.
- If something in the brief is wrong, out of date or impossible, say so instead of working around it.

## Decisions that override BRIEF.md

- **Terraform is locked at exactly 1.8.0** (owner's choice, 2026-12-10). Use `required_version = "1.8.0"` everywhere and 1.8.0 in CI.
- Because 1.8 has no `use_lockfile`, state locking uses the DynamoDB table `<project>-tflock` (`dynamodb_table` in the S3 backend), not S3 lock files.
- `bootstrap/` tests use `command = plan` (on 1.8, apply-test clean-up fails on its `prevent_destroy` resources). `infra/` has no `prevent_destroy`, so its tests use `command = apply` where they need mocked computed values (IDs).
- Backends have no `encrypt = true`: it forces SSE-S3 (AES256) and overrides the state bucket's SSE-KMS default.
- The repository is public. Never use `pull_request_target`; fork pull requests must not get AWS credentials.
- GitHub's OIDC `sub` uses `repo:OWNER@OWNER_ID/REPO@REPO_ID:...` (seen in CloudTrail, 2026-12-13), not the brief's `repo:OWNER/REPO:...`. The trust policies build it from `github_ids` in `bootstrap/terraform.tfvars`.
- Each brief phase is its own branch and pull request; the owner merges before the next phase starts.

## Layout

- `bootstrap/` – applied once by hand (state bucket, GitHub OIDC provider, plan and apply roles).
- `infra/` – the stack CI deploys (`modules/network`, `modules/web-service`, `tests/`).
- `.github/workflows/terraform.yml` – checks, plan on PR, plan then approved apply on `main`.
- `.github/workflows/destroy.yml` – manual teardown only.
