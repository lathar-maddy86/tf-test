#!/usr/bin/env bash
# Builds infra/terraform.tfstate from the last release (v0.1.0), as if dev had
# been deployed from it. Your plan then shows the real difference between that
# release and your working copy.
set -euo pipefail

release="v0.1.0"
repo_root="$(git rev-parse --show-toplevel)"

if [ -f "$repo_root/infra/terraform.tfstate" ]; then
  echo "infra/terraform.tfstate already exists. Delete it first for a fresh one." >&2
  exit 1
fi

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

git -C "$repo_root" archive "$release" infra | tar -x -C "$workdir"

echo "Applying $release in a temporary copy..."
(
  cd "$workdir/infra"
  terraform init -input=false -no-color > /dev/null
  terraform apply -input=false -auto-approve -no-color > /dev/null
)

cp "$workdir/infra/terraform.tfstate" "$repo_root/infra/terraform.tfstate"
mkdir -p "$repo_root/infra/generated"
cp -R "$workdir/infra/generated/." "$repo_root/infra/generated/"

echo "Done: infra/terraform.tfstate now matches $release."
