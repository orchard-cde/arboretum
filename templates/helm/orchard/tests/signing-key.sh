#!/bin/sh
# Asserts the Fence signing-key generator objects (hook Job, ServiceAccount, Role,
# RoleBinding). Tooling: no YAML parser; helm plus awk/grep.
# Usage: sh templates/helm/orchard/tests/signing-key.sh   (no arguments)
# The generator image is owner-supplied and is not checked here: only the chart's
# side of the contract is asserted (see templates/_signing.tpl).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
chart=$(dirname "$here")
fail=0

render() { helm template orchard "$chart" -f "$chart/values.example.yaml" "$@"; }

# doc <file> <kind> <name>: prints the document with that kind and metadata.name.
doc() {
  awk -v wk="$2" -v wn="$3" '
    function flush() { if (kind == wk && name == wn) printf "%s", buf; buf = ""; kind = ""; name = "" }
    /^---/ { flush(); next }
    { buf = buf $0 "\n" }
    /^kind: / { kind = $2 }
    /^  name: / && name == "" { name = $2 }
    END { flush() }' "$1"
}

# blk <doc> <trimmed-start-line> <n>: n-th line whose trimmed text equals the start
# line, plus every following line indented deeper. Empty if absent.
blk() {
  printf '%s\n' "$1" | awk -v start="$2" -v nth="$3" '
    function ind(l) { match(l, /^ */); return RLENGTH }
    { t = $0; sub(/^ +/, "", t) }
    on && ind($0) > base { print; next }
    on { exit }
    t == start && ++seen == nth { on = 1; base = ind($0); print }'
}
inb() { # inb <label> <block> <line>: block non-empty and has this exact trimmed line
  if [ -z "$2" ]; then echo "FAIL $1: block empty, wanted '$3'"; fail=1
  elif printf '%s\n' "$2" | awk -v w="$3" '{ t = $0; sub(/^ +/, "", t) } t == w { f = 1 } END { exit !f }'; then echo "ok   $1 '$3'"
  else echo "FAIL $1 missing '$3'"; fail=1; fi
}
notin() { # notin <label> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then echo "FAIL $1 has '$3'"; fail=1; else echo "ok   $1 lacks '$3'"; fi
}
val() { # val <block> <key>: value of the first "key: value" line
  printf '%s\n' "$1" | awk -v k="$2:" '{ t = $0; sub(/^ +/, "", t) } index(t, k " ") == 1 { sub(/^[^ ]+ /, "", t); gsub(/^"|"$/, "", t); print t; exit }'
}
count() { printf '%s\n' "$1" | grep -c "$2" || true; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/orchard-sign.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# ---- 1. existingSecret set: nothing generated ------------------------------
render --set fence.signingKey.existingSecret=my-jwk > "$tmp/existing.yaml"
for k in Job ServiceAccount Role RoleBinding; do
  n=$(count "$(cat "$tmp/existing.yaml")" "^kind: $k\$")
  if [ "$n" = 0 ]; then echo "ok   existingSecret: no $k"; else echo "FAIL existingSecret: $n $k rendered"; fail=1; fi
done
fe=$(doc "$tmp/existing.yaml" Deployment orchard-fence)
inb existing-fence-volume "$(blk "$fe" "- name: signing-key" 2)" "secretName: my-jwk"

# ---- 2. generating with a generator image ----------------------------------
render > "$tmp/gen.yaml"
for k in Job ServiceAccount Role RoleBinding; do
  n=$(count "$(cat "$tmp/gen.yaml")" "^kind: $k\$")
  if [ "$n" = 1 ]; then echo "ok   generating: one $k"; else echo "FAIL generating: $k count $n"; fail=1; fi
done
j=$(doc "$tmp/gen.yaml" Job orchard-fence-signing-key)
if [ -z "$j" ]; then echo "FAIL Job orchard-fence-signing-key not found"; fail=1; fi
ann=$(blk "$j" "annotations:" 1)
inb job-hook "$ann" '"helm.sh/hook": pre-install,pre-upgrade'
inb job-hook-delete "$ann" '"helm.sh/hook-delete-policy": before-hook-creation,hook-succeeded'
inb job-backoff "$j" "backoffLimit: 2"
inb job-restart "$j" "restartPolicy: Never"
jps=$(blk "$(blk "$j" "template:" 1)" "spec:" 1)
inb job-pod-seccompProfile "$(blk "$(blk "$jps" "securityContext:" 1)" "seccompProfile:" 1)" "type: RuntimeDefault"
# The generator calls the Kubernetes API with its ServiceAccount token: it must stay mounted.
if [ -z "$jps" ]; then echo "FAIL job pod spec not found"; fail=1; fi
notin job-pod-spec "$jps" "automountServiceAccountToken: false"
sa=$(val "$j" serviceAccountName)
if [ -n "$sa" ]; then echo "ok   job serviceAccountName '$sa'"; else echo "FAIL job serviceAccountName empty"; fail=1; fi
c=$(blk "$j" "containers:" 1)
inb job-image "$c" 'image: "registry.example.com/orchard/key-generator:example"'
nm=$(blk "$c" "- name: SIGNING_KEY_SECRET_NAME" 1)
if [ "$(val "$nm" value)" = orchard-fence-signing-key ]; then echo "ok   SIGNING_KEY_SECRET_NAME orchard-fence-signing-key"; else echo "FAIL SIGNING_KEY_SECRET_NAME '$(val "$nm" value)'"; fail=1; fi
ns=$(blk "$c" "- name: POD_NAMESPACE" 1)
inb ns-fieldRef "$(blk "$ns" "fieldRef:" 1)" "fieldPath: metadata.namespace"
notin ns "$ns" "value:"

r=$(doc "$tmp/gen.yaml" Role orchard-fence-signing-key)
# Two rules: create on secrets with no resourceNames (Kubernetes cannot
# name-scope create), and get on the signing Secret only. Comment lines are ignored.
rules=$(blk "$r" "rules:" 1 | grep -v '^ *#' || true)
n=$(count "$rules" '^ *- apiGroups:')
if [ "$n" = 2 ]; then echo "ok   role has two rules"; else echo "FAIL role rules $n, want 2"; fail=1; fi
n=$(count "$rules" "verbs:")
if [ "$n" = 2 ]; then echo "ok   role has two verbs lines"; else echo "FAIL role verbs lines $n, want 2"; fail=1; fi
cr=""; gr=""; i=1
while [ "$i" -le "$n" ]; do
  rb=$(blk "$rules" '- apiGroups: [""]' "$i")
  case "$(val "$rb" verbs)" in
    '["create"]') cr=$rb ;;
    '["get"]') gr=$rb ;;
  esac
  i=$((i + 1))
done
if [ -n "$cr" ]; then echo "ok   create rule found"; else echo "FAIL no rule with verbs [\"create\"] only"; fail=1; fi
if [ -n "$gr" ]; then echo "ok   get rule found"; else echo "FAIL no rule with verbs [\"get\"] only"; fail=1; fi
inb create-rule-resources "$cr" 'resources: ["secrets"]'
notin create-rule "$cr" resourceNames
inb get-rule-resources "$gr" 'resources: ["secrets"]'
inb get-rule-resourceNames "$gr" 'resourceNames: ["orchard-fence-signing-key"]'
for v in delete update patch list watch '*'; do notin role "$rules" "\"$v\""; done

rb=$(doc "$tmp/gen.yaml" RoleBinding orchard-fence-signing-key)
inb rb-roleRef "$(blk "$rb" "roleRef:" 1)" "kind: Role"
inb rb-roleRef "$(blk "$rb" "roleRef:" 1)" "name: orchard-fence-signing-key"
sub=$(blk "$rb" "subjects:" 1)
inb rb-subject "$sub" "- kind: ServiceAccount"
inb rb-subject "$sub" "name: $sa"
sad=$(doc "$tmp/gen.yaml" ServiceAccount "$sa")
if [ -n "$sad" ]; then echo "ok   ServiceAccount $sa exists"; else echo "FAIL ServiceAccount '$sa' not rendered"; fail=1; fi

# Hook ordering: RBAC (weight -5) must exist before the Job (weight 0) runs.
inb job-hook-weight "$ann" '"helm.sh/hook-weight": "0"'
for pair in "ServiceAccount:$sa" "Role:orchard-fence-signing-key" "RoleBinding:orchard-fence-signing-key"; do
  hk=${pair%%:*}; hn=${pair#*:}
  hd=$(doc "$tmp/gen.yaml" "$hk" "$hn")
  ha=$(blk "$hd" "annotations:" 1)
  inb "$hk hook" "$ha" '"helm.sh/hook": pre-install,pre-upgrade'
  inb "$hk hook-weight" "$ha" '"helm.sh/hook-weight": "-5"'
done
inb rb-subject-namespace "$sub" "namespace: default"
render --namespace team-a > "$tmp/ns.yaml"
inb rb-subject-namespace-follows "$(blk "$(doc "$tmp/ns.yaml" RoleBinding orchard-fence-signing-key)" "subjects:" 1)" "namespace: team-a"

# The Secret itself is never rendered by a template.
n=$(count "$(cat "$tmp/gen.yaml")" "^kind: Secret\$")
if [ "$n" = 0 ]; then echo "ok   no Secret rendered"; else echo "FAIL $n Secret rendered"; fail=1; fi

# ---- 3. generating without a generator image -------------------------------
if render --set fence.signingKey.generator.image.repository= --set fence.signingKey.generator.image.tag= >/dev/null 2>"$tmp/err"; then echo "FAIL no generator image: render succeeded"; fail=1
elif grep -qF "fence.signingKey.generator.image" "$tmp/err"; then echo "ok   no generator image: fails naming fence.signingKey.generator.image"
else echo "FAIL no generator image: wrong error: $(cat "$tmp/err")"; fail=1; fi
if render --set fence.signingKey.generator.image.tag= >/dev/null 2>"$tmp/err"; then echo "FAIL tag unset: render succeeded"; fail=1
elif grep -qF "fence.signingKey.generator.image" "$tmp/err"; then echo "ok   tag unset: fails naming the image"
else echo "FAIL tag unset: wrong error: $(cat "$tmp/err")"; fail=1; fi

# ---- 4. replicas guard (Fence only) ----------------------------------------
if render --set fence.replicas=2 >/dev/null 2>"$tmp/err"; then echo "FAIL replicas 2 while generating: render succeeded"; fail=1
elif grep -qF "fence.replicas" "$tmp/err"; then echo "ok   replicas 2 while generating: fails naming fence.replicas"
else echo "FAIL replicas 2: wrong error: $(cat "$tmp/err")"; fail=1; fi
# Control: with an existing Secret, replicas 2 is allowed.
if render --set fence.signingKey.existingSecret=my-jwk --set fence.replicas=2 >/dev/null 2>"$tmp/err"; then echo "ok   replicas 2 with existingSecret renders"; else echo "FAIL replicas 2 with existingSecret failed: $(cat "$tmp/err")"; fail=1; fi

# ---- Extractor negative control --------------------------------------------
n=$(doc "$tmp/gen.yaml" Job orchard-nonexistent)
if [ -z "$n" ]; then echo "ok   extractor negative control"; else echo "FAIL extractor matched a nonexistent Job"; fail=1; fi

exit "$fail"
