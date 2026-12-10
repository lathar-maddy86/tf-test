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

## Layout

- `bootstrap/` – applied once by hand (state bucket, GitHub OIDC provider, plan and apply roles).
- `infra/` – the stack CI deploys (`modules/network`, `modules/web-service`, `tests/`).
- `.github/workflows/terraform.yml` – checks, plan on PR, plan then approved apply on `main`.
- `.github/workflows/destroy.yml` – manual teardown only.
