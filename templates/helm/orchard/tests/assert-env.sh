#!/bin/sh
# Asserts the per-service ConfigMaps rendered from values.example.yaml.
# Tooling: no YAML parser; helm plus awk/grep.
# Usage: sh templates/helm/orchard/tests/assert-env.sh   (no arguments)
#
# Task 0 findings (forwarded-header strategy):
#   - Trellis ships as a native binary; its strings contain both forwarded-header
#     property names and a 4.2.0 marker (evidence for Spring Boot 4.2.0, not proof).
#   - Canopy ships as a native binary with Spring classes and one forwarded-header
#     property name.
#   - Fence and Gateway are Spring Boot 4.2.0 (from their jars).
#   So all four get SERVER_REQUEST_HEADER_FORWARDED_STRATEGY=FRAMEWORK; the
#   deprecated SERVER_FORWARDHEADERSSTRATEGY must not appear.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
chart=$(dirname "$here")
fail=0

render() { helm template orchard "$chart" -f "$chart/values.example.yaml" "$@"; }

# cm_data <rendered-file> <configmap-name>: prints "KEY=VALUE" lines of its data.
cm_data() {
  awk -v want="$2" '
    /^---/ { indoc = 0; indata = 0; next }
    /^kind: ConfigMap$/ { iscm = 1 }
    /^  name: / && !indoc { if ($2 == want) indoc = 1 }
    /^data:/ { if (indoc) indata = 1; next }
    /^[^ ]/ { indata = 0 }
    indata && /^  [A-Za-z0-9_]+:/ {
      k = $0; sub(/^  /, "", k); sub(/:.*/, "", k)
      v = $0; sub(/^  [A-Za-z0-9_]+: ?/, "", v)
      gsub(/^"|"$/, "", v)
      print k "=" v
    }' "$1"
}

check() { # check <label> <data> <key> <expected>
  got=$(printf '%s\n' "$2" | awk -F= -v k="$3" '$1 == k { sub(/^[^=]*=/, ""); print; exit }')
  if [ "$got" = "$4" ]; then echo "ok   $1 $3"; else echo "FAIL $1 $3: want '$4' got '$got'"; fail=1; fi
}
nonempty() {
  got=$(printf '%s\n' "$2" | awk -F= -v k="$3" '$1 == k { sub(/^[^=]*=/, ""); print; exit }')
  if [ -n "$got" ]; then echo "ok   $1 $3 non-empty"; else echo "FAIL $1 $3 empty or absent"; fail=1; fi
}
absent() {
  if printf '%s\n' "$2" | awk -F= -v k="$3" '$1 == k { f = 1 } END { exit !f }'; then
    echo "FAIL $1 $3 present"; fail=1
  else echo "ok   $1 $3 absent"; fi
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/orchard-env.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
render > "$tmp/default.yaml"
render --set fence.standaloneProfile=true > "$tmp/standalone.yaml"

dburl=$(awk '/^  database:/ { d = 1; next } d && /^    url:/ { print $2; exit }' "$chart/values.example.yaml")
fwd=SERVER_REQUEST_HEADER_FORWARDED_STRATEGY

t=$(cm_data "$tmp/default.yaml" orchard-trellis)
check trellis "$t" SERVER_PORT 8080
check trellis "$t" SPRING_DATASOURCE_URL "$dburl"
check trellis "$t" SPRING_DATASOURCE_USERNAME orchard
check trellis "$t" $fwd FRAMEWORK
absent trellis "$t" SERVER_FORWARDHEADERSSTRATEGY

c=$(cm_data "$tmp/default.yaml" orchard-canopy)
check canopy "$c" SERVER_PORT 3000
check canopy "$c" ORCHARD_CORE_BASE_URL http://orchard-trellis:8080
check canopy "$c" $fwd FRAMEWORK
absent canopy "$c" SERVER_FORWARDHEADERSSTRATEGY

f=$(cm_data "$tmp/default.yaml" orchard-fence)
check fence "$f" FENCE_PORT 7779
check fence "$f" FENCE_ISSUER https://orchard.example.internal/auth
check fence "$f" FENCE_REDIRECT_URI https://orchard.example.internal/callback
nonempty fence "$f" FENCE_CLIENT_ID
check fence "$f" $fwd FRAMEWORK
absent fence "$f" SERVER_FORWARDHEADERSSTRATEGY
absent fence "$f" SPRING_PROFILES_ACTIVE

g=$(cm_data "$tmp/default.yaml" orchard-gateway)
check gateway "$g" SERVER_PORT 8081
check gateway "$g" GATEWAY_SSH_PORT 2222
check gateway "$g" GATEWAY_TRELLIS_BASE_URL http://orchard-trellis:8080
check gateway "$g" GATEWAY_FENCE_ISSUER_URI http://orchard-fence:7779
nonempty gateway "$g" GATEWAY_OAUTH2_CLIENT_ID
check gateway "$g" $fwd FRAMEWORK
absent gateway "$g" SERVER_FORWARDHEADERSSTRATEGY

fs=$(cm_data "$tmp/standalone.yaml" orchard-fence)
check fence-standalone "$fs" SPRING_PROFILES_ACTIVE standalone

# Negative control: the extractor must find nothing for a ConfigMap that does not exist.
n=$(cm_data "$tmp/default.yaml" orchard-nonexistent)
if [ -z "$n" ]; then echo "ok   extractor negative control"; else echo "FAIL extractor matched a nonexistent ConfigMap"; fail=1; fi

# ---- Deployments ----------------------------------------------------------
# dep_doc <rendered-file> <name>: prints the Deployment document with that name.
dep_doc() {
  awk -v want="$2" '
    function flush() { if (kind == "Deployment" && name == want) printf "%s", buf; buf = ""; kind = ""; name = "" }
    /^---/ { flush(); next }
    { buf = buf $0 "\n" }
    /^kind: / { kind = $2 }
    /^  name: / && name == "" { name = $2 }
    END { flush() }' "$1"
}
has() { # has <label> <doc> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then echo "ok   $1 has '$3'"; else echo "FAIL $1 missing '$3'"; fail=1; fi
}
lacks() { # lacks <label> <doc> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then echo "FAIL $1 has '$3'"; fail=1; else echo "ok   $1 lacks '$3'"; fi
}

ndep=$(grep -c '^kind: Deployment$' "$tmp/default.yaml" || true)
if [ "$ndep" = 4 ]; then echo "ok   4 Deployments"; else echo "FAIL Deployments: want 4 got $ndep"; fail=1; fi

for svc in trellis canopy fence gateway; do
  d=$(dep_doc "$tmp/default.yaml" "orchard-$svc")
  cnt=$(printf '%s\n' "$d" | grep -c '^kind: Deployment$' || true)
  if [ "$cnt" = 1 ]; then echo "ok   $svc one Deployment"; else echo "FAIL $svc Deployment count $cnt"; fail=1; fi
  has "$svc" "$d" "replicas: 1"
  has "$svc" "$d" "runAsNonRoot: true"
  has "$svc" "$d" "allowPrivilegeEscalation: false"
  has "$svc" "$d" "readOnlyRootFilesystem: true"
  has "$svc" "$d" "- ALL"
  has "$svc" "$d" "image: \"registry.example.com/orchard/$svc:example\""
  has "$svc" "$d" "mountPath: /tmp"
  has "$svc" "$d" "name: orchard-$svc"
done

# replicas follows the value
r=$(render --set trellis.replicas=3 | dep_doc /dev/stdin orchard-trellis)
has trellis-replicas "$r" "replicas: 3"

# No host-level access anywhere in the output.
for w in hostNetwork hostPath hostPort hostPID hostIPC; do
  if grep -q "$w" "$tmp/default.yaml"; then echo "FAIL output contains $w"; fail=1; else echo "ok   no $w"; fi
done

t=$(dep_doc "$tmp/default.yaml" orchard-trellis)
has trellis "$t" "path: /actuator/health"
has trellis "$t" "port: 8080"
has trellis "$t" "name: orchard-trellis-secrets"

k=$(dep_doc "$tmp/default.yaml" orchard-canopy)
has canopy "$k" "tcpSocket:"
has canopy "$k" "port: 3000"
lacks canopy "$k" "httpGet"
lacks canopy "$k" "secretRef"
lacks canopy "$k" "secretName"
lacks canopy "$k" "orchard-trellis-secrets"
lacks canopy "$k" "orchard-fence-secrets"
lacks canopy "$k" "orchard-gateway-secrets"

f=$(dep_doc "$tmp/default.yaml" orchard-fence)
has fence "$f" "path: /actuator/health"
has fence "$f" "port: 7779"
has fence "$f" "name: orchard-fence-secrets"
has fence "$f" "FENCE_SIGNING_KEY_PATH"
has fence "$f" "secretName: orchard-fence-signing-key"
has fence "$f" "readOnly: true"

g=$(dep_doc "$tmp/default.yaml" orchard-gateway)
has gateway "$g" "path: /actuator/health"
has gateway "$g" "port: 8081"
has gateway "$g" "containerPort: 2222"
has gateway "$g" "name: ssh"
has gateway "$g" "name: orchard-gateway-secrets"
has gateway "$g" "GATEWAY_HOST_KEY_PATH"
has gateway "$g" "readOnly: true"
lacks gateway "$g" "internal"
lacks gateway "$g" "INTERNAL_SSH"

# Signing-key secret name: existing wins.
fe=$(render --set fence.signingKey.existingSecret=my-jwk | dep_doc /dev/stdin orchard-fence)
has fence-existing-key "$fe" "secretName: my-jwk"

# Negative control: the extractor must find nothing for a nonexistent Deployment.
n=$(dep_doc "$tmp/default.yaml" orchard-nonexistent)
if [ -z "$n" ]; then echo "ok   deployment extractor negative control"; else echo "FAIL deployment extractor matched nonexistent"; fail=1; fi

exit "$fail"
