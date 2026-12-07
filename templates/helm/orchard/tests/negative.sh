#!/bin/sh
# Negative controls: every required value, removed from a copy of
# values.example.yaml, must make `helm template` fail; so must the defaults.
# Tooling: no YAML parser; helm plus awk. Exits non-zero if any render succeeds.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
chart=$(dirname "$here")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/orchard-neg.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

paths="
trellis.image.repository trellis.image.tag
canopy.image.repository canopy.image.tag
fence.image.repository fence.image.tag
gateway.image.repository gateway.image.tag
trellis.database.url ingress.host
trellis.existingSecret fence.existingSecret gateway.existingSecret
"

# Drop the line at dotted path $1 from stdin (2-space-indented nested maps).
drop() {
  awk -v target="$1" '
    /^[ ]*#/ || /^[ ]*$/ { print; next }
    {
      match($0, /^ */); depth = RLENGTH / 2
      key = $0; sub(/^ */, "", key); sub(/:.*/, "", key)
      path[depth] = key
      full = path[0]; for (i = 1; i <= depth; i++) full = full "." path[i]
      if (full == target) next
      print
    }'
}

fail=0
for p in $paths; do
  drop "$p" < "$chart/values.example.yaml" > "$tmp/values.yaml"
  if cmp -s "$tmp/values.yaml" "$chart/values.example.yaml"; then
    echo "$p: control BROKEN (path not found in example)"; fail=1; continue
  fi
  if helm template orchard "$chart" -f "$tmp/values.yaml" >/dev/null 2>"$tmp/err"; then
    echo "$p: SUCCEEDED (expected failure)"; fail=1
  elif ! grep -qF "$p is required" "$tmp/err"; then
    echo "$p: failed for the WRONG reason: $(cat "$tmp/err")"; fail=1
  else
    echo "$p: FAILED AS EXPECTED"
  fi
done

if helm template orchard "$chart" >/dev/null 2>&1; then
  echo "defaults: SUCCEEDED (expected failure)"; fail=1
else
  echo "defaults: FAILED AS EXPECTED"
fi

exit "$fail"
