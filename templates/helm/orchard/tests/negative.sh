#!/bin/sh
# Negative controls: every required value, removed from a copy of
# values.example.yaml, must make `helm template` fail; so must the defaults.
# Tooling: no YAML parser; helm plus awk. Exits non-zero if any render succeeds.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
chart=$(dirname "$here")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/orchard-neg.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Keep in sync with the required-value list in templates/_helpers.tpl
# (define "orchard.validate"). Keys with a default in values.yaml (trellis.knothole.storage,
# trellis.replicas) are absent from values.example.yaml and are covered by the --set cases
# after the loop instead.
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

# Override cases: layer an override file over the example values; the render
# must fail with the expected message. Args: name, expected message, override.
override() {
  printf '%s\n' "$3" > "$tmp/override.yaml"
  if helm template orchard "$chart" -f "$chart/values.example.yaml" -f "$tmp/override.yaml" >/dev/null 2>"$tmp/err"; then
    echo "$1: SUCCEEDED (expected failure)"; fail=1
  elif ! grep -qF "$2" "$tmp/err"; then
    echo "$1: failed for the WRONG reason: $(cat "$tmp/err")"; fail=1
  else
    echo "$1: FAILED AS EXPECTED"
  fi
}

override "database.url bad scheme" "must start with jdbc:postgresql://" "trellis: {database: {url: 'postgresql://db/orchard'}}"
ns_override() { # ns_override <name> <expected message> <groves.namespaces>
  override "$1" "$2" "groves: {enabled: true, namespaces: $3}"
}
ns_override "namespaces not a list" "groves.namespaces must be a list" "g"
ns_override "entry not a map" "must be a map with a name" "[g]"
ns_override "entry without name" "needs a name" "[{other: b}]"
ns_override "namespace listed twice" "g is used more than once" "[{name: g}, {name: g}]"
ns_override "groves in the release namespace" "default is the release namespace" "[{name: default}]"
override "createNamespaces string" "groves.createNamespaces must be true or false" "groves: {enabled: true, createNamespaces: 'false'}"
override "createAdmissionPolicy string" "groves.createAdmissionPolicy must be true or false" "groves: {enabled: true, createAdmissionPolicy: 'false'}"
override "blockedCIDRs null" "blockedCIDRs must be a list" "groves: {enabled: true, namespaces: [], networkPolicy: {blockedCIDRs: null}}"
long=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa # 63, the longest name
bad_name="is not a valid namespace name"
ns_override "namespace with capitals and underscore" "$bad_name" "[{name: Bad_NS}]"
ns_override "namespace blank" "$bad_name" "[{name: '  '}]"
ns_override "namespace with a trailing hyphen" "$bad_name" "[{name: g-}]"
ns_override "namespace of 64 characters" "$bad_name" "[{name: a$long}]"
ns_override "namespace not a string" "$bad_name" "[{name: 123}]"
for c in nonsense 10.0.0.0 10.0.0.0/33 300.0.0.0/8 fc00::/129 cafe/8 8; do
  override "blockedCIDRs entry $c" "is not a CIDR" "groves: {enabled: true, networkPolicy: {blockedCIDRs: ['10.0.0.0/8', $c]}}"
done
# Positive control: the edges of what validation accepts must still render.
printf '%s\n' "groves: {enabled: true, namespaces: [{name: a-1}, {name: $long}], networkPolicy: {blockedCIDRs: ['0.0.0.0/0', '192.168.0.38/32', '::/0', '2001:DB8::1/128', '::ffff:10.0.0.0/104']}}" > "$tmp/override.yaml"
if helm template orchard "$chart" -f "$chart/values.example.yaml" -f "$tmp/override.yaml" >/dev/null 2>"$tmp/err"; then
  echo "ok   valid namespace names and CIDRs render"
else
  echo "valid namespace names and CIDRs: FAILED to render: $(cat "$tmp/err")"; fail=1
fi
# Enabling groves grants privileges, so only a real boolean may decide it. A string
# "false" (as --set-string gives) is truthy to a template.
for v in "'false'" "'true'" 0 1; do
  override "groves.enabled=$v" "groves.enabled must be true or false" "groves: {enabled: $v}"
done
if helm template orchard "$chart" -f "$chart/values.example.yaml" --set-string groves.enabled=false >/dev/null 2>"$tmp/err"; then
  echo "--set-string groves.enabled=false: SUCCEEDED (expected failure)"; fail=1
elif ! grep -qF "groves.enabled must be true or false" "$tmp/err"; then
  echo "--set-string groves.enabled=false: failed for the WRONG reason: $(cat "$tmp/err")"; fail=1
else
  echo "--set-string groves.enabled=false: FAILED AS EXPECTED"
fi
for svc in trellis canopy fence gateway; do
  override "$svc: null" "$svc.image.repository is required" "$svc: null"
done
override "ingress: null" "ingress.host is required" "ingress: null"

if helm template orchard "$chart" >/dev/null 2>&1; then
  echo "defaults: SUCCEEDED (expected failure)"; fail=1
else
  echo "defaults: FAILED AS EXPECTED"
fi

if helm template orchard "$chart" -f "$chart/values.example.yaml" --set trellis.knothole.storage= >/dev/null 2>"$tmp/err"; then
  echo "trellis.knothole.storage empty: SUCCEEDED (expected failure)"; fail=1
elif ! grep -qF "trellis.knothole.storage is required" "$tmp/err"; then
  echo "trellis.knothole.storage empty: failed for the WRONG reason: $(cat "$tmp/err")"; fail=1
else
  echo "trellis.knothole.storage empty: FAILED AS EXPECTED"
fi

if helm template orchard "$chart" -f "$chart/values.example.yaml" --set trellis.replicas=2 >/dev/null 2>"$tmp/err"; then
  echo "trellis.replicas=2: SUCCEEDED (expected failure)"; fail=1
elif ! grep -qF "trellis.replicas must be 1 (the knothole volume is ReadWriteOnce)" "$tmp/err"; then
  echo "trellis.replicas=2: failed for the WRONG reason: $(cat "$tmp/err")"; fail=1
else
  echo "trellis.replicas=2: FAILED AS EXPECTED"
fi

exit "$fail"
