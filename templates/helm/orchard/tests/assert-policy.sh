#!/bin/sh
# Asserts the grove admission policy still enforces: its rendered enforcement fields, and
# that the chart's copy is the one last reviewed here. policy-drift.sh compares that copy
# with orchard's, but needs the network and is not part of run-all.sh.
# Tooling: no YAML parser; helm plus POSIX sh/grep/cksum.
# Usage: sh templates/helm/orchard/tests/assert-policy.sh   (no arguments)
set -eu

here=$(cd "$(dirname "$0")" && pwd)
chart=$(dirname "$here")
fail=0

out=$(helm template orchard "$chart" -f "$chart/values.example.yaml" \
  --set groves.enabled=true -s templates/groves-admission-policy.yaml)

# want <count> <line>: the render holds exactly <count> lines equal to <line>.
want() {
  got=$(printf '%s\n' "$out" | grep -c -x -F -- "$2" || true)
  if [ "$got" -eq "$1" ]; then echo "ok   $1 x '$2'"
  else echo "FAIL want $1 x '$2', got $got"; fail=1; fi
}

want 1 "kind: ValidatingAdmissionPolicy"
want 1 "kind: ValidatingAdmissionPolicyBinding"
want 1 "  failurePolicy: Fail"
want 1 "        operations: [CREATE, UPDATE]"
want 1 "        resources: [pods, pods/ephemeralcontainers]"
want 1 "  policyName: orchard-grove-baseline"
want 1 "  validationActions: [Deny]"
want 1 '        orchard.org/groves: "true"'
want 2 "    helm.sh/resource-policy: keep"

# Any other edit, such as to a validation expression. After copying a new policy from
# orchard, review the difference and set this to: cksum < files/grove-admission-policy.yaml
reviewed="52997106 5516"
sum=$(cksum < "$chart/files/grove-admission-policy.yaml")
if [ "$sum" = "$reviewed" ]; then echo "ok   the policy file is the reviewed one"
else echo "FAIL the policy file changed (cksum '$sum', reviewed '$reviewed'): see the comment in $0"; fail=1; fi

exit "$fail"
