#!/bin/sh
# Runs every chart test script in order and reports each result. Does not stop at
# the first failure; exits with the number of failed scripts (capped at 255).
# Tooling: helm plus POSIX sh; no YAML parser.
# Usage: sh templates/helm/orchard/tests/run-all.sh   (no arguments)
set -u

here=$(cd "$(dirname "$0")" && pwd)
failed=0
names=""

for t in render assert-env assert-routes signing-key negative; do
  echo "=== $t.sh"
  if sh "$here/$t.sh"; then
    echo "--- PASS $t.sh"
  else
    echo "--- FAIL $t.sh"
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
