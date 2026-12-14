# checkout-platform

Terraform for the checkout service's supporting configuration, plus a small AWS sandbox stack.

| Folder | What it is |
| --- | --- |
| `infra/` | Application config, naming and API keys. Uses only the `random`, `null`, `time` and `local` providers, so it plans without a cloud account. |
| `aws/` | Sandbox stack (S3, IAM, EC2). Checked in CI only: it isn't applied from laptops. |
| `scripts/setup.sh` | Recreates the dev state locally from the last release, so your plan shows real changes. |

## Getting started

```bash
./scripts/setup.sh
cd infra
terraform init
terraform plan
```

You need Terraform 1.7.2 or later and TFLint (`tflint --init` once, from the repo root).

## Ticket PLAT-318: CI is red and fresh clones don't init

**Reported by:** Priya (platform on-call)
**Priority:** High

CI has been red on `fresh-start` (our trunk) since last week's refactor, and a few people have said `terraform init` fails on a fresh clone.

Please:

1. Get `terraform init`, `terraform fmt -check -recursive`, `terraform validate`, `tflint --recursive` and `terraform plan` passing in `infra/`. In `aws/` we only need init, fmt, validate and TFLint (there are no credentials in CI).
2. The refactor renamed and moved a couple of resources. Dev's API keys and config file are in use, so **the plan must not destroy or replace anything**.
3. We want to drop the `staging` API key soon without touching `dev` or `prod`. Please change `api_key` so that will be possible. This PR itself should still plan with no changes.
4. The workflow must be valid and green on your PR.
5. Sam started on `fix/terraform-checks` before going on leave. Carry on from that branch and tidy its history before you raise the PR.
6. Ali's `feature/tags` branch has fallen behind `fresh-start`. Please rebase it onto `fresh-start` (separately from your PR) and push it.

Work on a branch, keep commits small and clear, and raise a PR against `fresh-start` with `gh pr create --base fresh-start`.

## Starting again

To reset your clone to the state described in the ticket:

```bash
git switch fresh-start && git reset --hard broken-v1 && git clean -fdx && ./scripts/setup.sh
```
