#!/bin/sh
# Compares the chart's copy of the grove admission policy with orchard's.
# Usage: sh templates/helm/orchard/tests/policy-drift.sh [<orchard-policy-file>]
# Without an argument it fetches the file from orchard's main branch.
# Not part of run-all.sh: it needs the orchard repository or the network.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
copy=$(dirname "$here")/files/grove-admission-policy.yaml
upstream=${1:-}
if [ -z "$upstream" ]; then
  upstream=$(mktemp)
  trap 'rm -f "$upstream"' EXIT
  curl -fsSL -o "$upstream" \
    https://raw.githubusercontent.com/orchard-cde/orchard/main/deploy/kubernetes/grove-admission-policy.yaml
fi

if diff -u "$upstream" "$copy"; then
  echo "ok   the admission policy matches orchard's"
else
  echo "FAIL the admission policy differs from orchard's: copy orchard's file over $copy"
  exit 1
fi
