#!/bin/sh
# Runs every chart test script in order. Does not stop at the first failure.
# guide-check.sh runs against guides/helm-orchard.md, resolved from the repo root.
# Default output: one line per script (pass count) and the full output of any
# script that failed. -v prints every script's full output.
# Exits with the number of failed scripts (capped at 255).
# Tooling: helm plus POSIX sh; no YAML parser.
# Usage: sh templates/helm/orchard/tests/run-all.sh [-v]
set -u

verbose=0
[ "${1:-}" = "-v" ] && verbose=1

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../../.." && pwd)
failed=0
names=""

for t in render assert-env assert-routes assert-policy signing-key negative guide-check; do
  set --
  [ "$t" = guide-check ] && set -- "$repo/guides/helm-orchard.md"
  if out=$(sh "$here/$t.sh" "$@" 2>&1); then
    status=0
  else
    status=$?
  fi
  # Passing checks are "ok ..." lines; negative controls print "... FAILED AS EXPECTED".
  oks=$(printf '%s\n' "$out" | grep -c -E '^ok |FAILED AS EXPECTED$')
  if [ "$status" -eq 0 ]; then
    if [ "$verbose" -eq 1 ]; then
      printf '%s\n' "$out"
    fi
    if [ "$oks" -gt 0 ]; then
      printf 'PASS %-16s %s checks\n' "$t.sh" "$oks"
    else
      printf 'PASS %-16s\n' "$t.sh"
    fi
  else
    printf 'FAIL %-16s (exit %s)\n' "$t.sh" "$status"
    printf '%s\n' "$out"
    failed=$((failed + 1))
    names="$names $t.sh"
  fi
done

if [ "$failed" -eq 0 ]; then
  echo "run-all: all scripts passed"
else
  echo "run-all: $failed failed:$names"
  [ "$failed" -gt 255 ] && failed=255
fi
exit "$failed"
