#!/bin/sh
# Asserts the per-service ConfigMaps rendered from values.example.yaml.
# Tooling: no YAML parser; helm plus awk/grep.
# Usage: sh templates/helm/orchard/tests/assert-env.sh   (no arguments)
#
# All four services are Spring Boot apps. server.forward-headers-strategy=framework
# (env SERVER_FORWARD_HEADERS_STRATEGY) makes them honour X-Forwarded-* from the Ingress.
# The deprecated server.use-forward-headers and the non-existent
# SERVER_REQUEST_HEADER_FORWARDED_STRATEGY must not appear.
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
render --set fence.standaloneProfile=false > "$tmp/google.yaml"
render --set ingress.tls.secretName= > "$tmp/notls.yaml"
render --set fence.port=7000 > "$tmp/fport.yaml"
render --set fence.clientId=my-ui > "$tmp/clientid.yaml"

dburl=$(awk '/^  database:/ { d = 1; next } d && /^    url:/ { print $2; exit }' "$chart/values.example.yaml")
fwd=SERVER_FORWARD_HEADERS_STRATEGY

t=$(cm_data "$tmp/default.yaml" orchard-trellis)
check trellis "$t" SERVER_PORT 8080
check trellis "$t" SPRING_DATASOURCE_URL "$dburl"
check trellis "$t" SPRING_DATASOURCE_USERNAME orchard
check trellis "$t" $fwd framework
absent trellis "$t" SERVER_REQUEST_HEADER_FORWARDED_STRATEGY
absent trellis "$t" SERVER_USE_FORWARD_HEADERS
check trellis "$t" ORCHARD_SECURITY_OAUTH2_ENABLED true
check trellis "$t" SPRING_SECURITY_OAUTH2_RESOURCESERVER_JWT_ISSUER_URI https://orchard.example.internal/auth
check trellis "$t" SPRING_SECURITY_OAUTH2_RESOURCESERVER_JWT_JWK_SET_URI http://orchard-fence:7779/auth/oauth2/jwks
tp=$(cm_data "$tmp/fport.yaml" orchard-trellis)
check trellis-fport "$tp" SPRING_SECURITY_OAUTH2_RESOURCESERVER_JWT_JWK_SET_URI http://orchard-fence:7000/auth/oauth2/jwks
tn=$(cm_data "$tmp/notls.yaml" orchard-trellis)
check trellis-notls "$tn" SPRING_SECURITY_OAUTH2_RESOURCESERVER_JWT_ISSUER_URI http://orchard.example.internal/auth

c=$(cm_data "$tmp/default.yaml" orchard-canopy)
check canopy "$c" SERVER_PORT 3000
check canopy "$c" ORCHARD_CORE_BASE_URL http://orchard-trellis:8080
check canopy "$c" $fwd framework
absent canopy "$c" SERVER_REQUEST_HEADER_FORWARDED_STRATEGY
absent canopy "$c" SERVER_USE_FORWARD_HEADERS
check canopy "$c" ORCHARD_FENCE_ISSUER_URI https://orchard.example.internal/auth
check canopy "$c" ORCHARD_FENCE_CLIENT_ID orchard-ui
cn=$(cm_data "$tmp/notls.yaml" orchard-canopy)
check canopy-notls "$cn" ORCHARD_FENCE_ISSUER_URI http://orchard.example.internal/auth
check canopy "$c" ORCHARD_SESSION_COOKIE_SECURE true
absent canopy-notls "$cn" ORCHARD_SESSION_COOKIE_SECURE
check canopy-clientid "$(cm_data "$tmp/clientid.yaml" orchard-canopy)" ORCHARD_FENCE_CLIENT_ID my-ui
check fence-clientid "$(cm_data "$tmp/clientid.yaml" orchard-fence)" FENCE_CLIENT_ID my-ui

f=$(cm_data "$tmp/default.yaml" orchard-fence)
check fence "$f" FENCE_PORT 7779
check fence "$f" FENCE_ISSUER https://orchard.example.internal/auth
check fence "$f" FENCE_REDIRECT_URI https://orchard.example.internal/login/oauth2/code/fence
check fence "$f" FENCE_POST_LOGOUT_REDIRECT_URI https://orchard.example.internal/
check fence "$f" SERVER_SERVLET_CONTEXT_PATH /auth
nonempty fence "$f" FENCE_CLIENT_ID
check fence "$f" $fwd framework
absent fence "$f" SERVER_REQUEST_HEADER_FORWARDED_STRATEGY
absent fence "$f" SERVER_USE_FORWARD_HEADERS
# Standalone is the default (no Google login).
check fence "$f" SPRING_PROFILES_ACTIVE standalone

fn=$(cm_data "$tmp/notls.yaml" orchard-fence)
check fence-notls "$fn" FENCE_ISSUER http://orchard.example.internal/auth
check fence-notls "$fn" FENCE_REDIRECT_URI http://orchard.example.internal/login/oauth2/code/fence

g=$(cm_data "$tmp/default.yaml" orchard-gateway)
check gateway "$g" SERVER_PORT 8081
check gateway "$g" GATEWAY_SSH_PORT 2222
check gateway "$g" GATEWAY_TRELLIS_BASE_URL http://orchard-trellis:8080
check gateway "$g" GATEWAY_FENCE_ISSUER_URI http://orchard-fence:7779/auth
nonempty gateway "$g" GATEWAY_OAUTH2_CLIENT_ID
check gateway "$g" $fwd framework
absent gateway "$g" SERVER_REQUEST_HEADER_FORWARDED_STRATEGY
absent gateway "$g" SERVER_USE_FORWARD_HEADERS

gp=$(cm_data "$tmp/fport.yaml" orchard-gateway)
check gateway-fport "$gp" GATEWAY_FENCE_ISSUER_URI http://orchard-fence:7000/auth

fs=$(cm_data "$tmp/standalone.yaml" orchard-fence)
check fence-standalone "$fs" SPRING_PROFILES_ACTIVE standalone
fg=$(cm_data "$tmp/google.yaml" orchard-fence)
absent fence-google "$fg" SPRING_PROFILES_ACTIVE

# No wrong or deprecated forwarded-headers key anywhere in the output, in env-var or
# property form (any case), not only in ConfigMap data.
for r in default standalone google; do
  if grep -niE 'REQUEST_HEADER_FORWARDED|USE_FORWARD_HEADERS|use-forward-headers|FORWARDHEADERSSTRATEGY' "$tmp/$r.yaml"; then
    echo "FAIL $r output has a wrong or deprecated forwarded-headers key"; fail=1
  else echo "ok   $r output has no wrong or deprecated forwarded-headers key"; fi
done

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
lacks() { # lacks <label> <doc> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then echo "FAIL $1 has '$3'"; fail=1; else echo "ok   $1 lacks '$3'"; fi
}

# blk <doc> <trimmed-start-line> <n>: the n-th line whose trimmed text equals the
# start line, plus every following line indented deeper than it. Empty if absent.
blk() {
  printf '%s\n' "$1" | awk -v start="$2" -v nth="$3" '
    function ind(l) { match(l, /^ */); return RLENGTH }
    { t = $0; sub(/^ +/, "", t) }
    on && ind($0) > base { print; next }
    on { exit }
    t == start && ++seen == nth { on = 1; base = ind($0); print }'
}
inb() { # inb <label> <block> <fixed-string>: block must be non-empty and contain this exact (indent-trimmed) line
  if [ -z "$2" ]; then echo "FAIL $1: block empty, wanted '$3'"; fail=1
  elif printf '%s\n' "$2" | awk -v w="$3" '{ t = $0; sub(/^ +/, "", t) } t == w { f = 1 } END { exit !f }'; then echo "ok   $1 '$3'"
  else echo "FAIL $1 missing '$3'"; fail=1; fi
}
val() { # val <block> <key>: value of "key: value" (first match)
  printf '%s\n' "$1" | awk -v k="$2:" '{ t = $0; sub(/^ +/, "", t) } index(t, k " ") == 1 { sub(/^[^ ]+ /, "", t); print t; exit }'
}
probe() { # probe <label> <doc> <readinessProbe|livenessProbe> <httpGet|tcpSocket> <port> [path]
  pb=$(blk "$2" "$3:" 1)
  hb=$(blk "$pb" "$4:" 1)
  inb "$1 $3 $4" "$hb" "port: $5"
  if [ -n "${6:-}" ]; then inb "$1 $3 path" "$hb" "path: $6"; fi
}
skr() { # skr <label> <doc> <KEY> <secret>: env KEY comes from secretKeyRef <secret>/<KEY>
  eb=$(blk "$2" "- name: $3" 1)
  sk=$(blk "$eb" "secretKeyRef:" 1)
  inb "$1 $3 secretKeyRef" "$sk" "name: $4"
  inb "$1 $3 secretKeyRef" "$sk" "key: $3"
}
pin() { # pin <label> <doc> <block-start> <nth> <exact line in block>
  inb "$1" "$(blk "$2" "$3" "$4")" "$5"
}

ndep=$(grep -c '^kind: Deployment$' "$tmp/default.yaml" || true)
if [ "$ndep" = 4 ]; then echo "ok   4 Deployments"; else echo "FAIL Deployments: want 4 got $ndep"; fail=1; fi

for svc in trellis canopy fence gateway; do
  d=$(dep_doc "$tmp/default.yaml" "orchard-$svc")
  cnt=$(printf '%s\n' "$d" | grep -c '^kind: Deployment$' || true)
  if [ "$cnt" = 1 ]; then echo "ok   $svc one Deployment"; else echo "FAIL $svc Deployment count $cnt"; fail=1; fi
  if printf '%s\n' "$d" | grep -qx '  replicas: 1'; then echo "ok   $svc replicas 1"; else echo "FAIL $svc replicas line"; fail=1; fi
  # pod-level securityContext is the first, the container's the second.
  psc=$(blk "$d" "securityContext:" 1)
  inb "$svc pod securityContext" "$psc" "runAsNonRoot: true"
  inb "$svc pod seccompProfile" "$(blk "$psc" "seccompProfile:" 1)" "type: RuntimeDefault"
  # Without groves (the default) no service calls the Kubernetes API: no token is mounted.
  inb "$svc pod spec" "$(blk "$(blk "$d" "template:" 1)" "spec:" 1)" "automountServiceAccountToken: false"
  csc=$(blk "$d" "securityContext:" 2)
  inb "$svc container securityContext" "$csc" "allowPrivilegeEscalation: false"
  inb "$svc container securityContext" "$csc" "readOnlyRootFilesystem: true"
  inb "$svc capabilities.drop" "$(blk "$csc" "drop:" 1)" "- ALL"
  inb "$svc image" "$(blk "$d" "- name: $svc" 1)" "image: \"registry.example.com/orchard/$svc:example\""
  inb "$svc tmp mount" "$(blk "$d" "- name: tmp" 1)" "mountPath: /tmp"
  inb "$svc tmp volume" "$(blk "$d" "- name: tmp" 2)" "emptyDir: {}"
  ef=$(blk "$d" "envFrom:" 1)
  inb "$svc envFrom configmap" "$ef" "name: orchard-$svc"
  # No Deployment loads a whole Secret into its environment.
  lacks "$svc envFrom" "$ef" "secretRef"
done
if grep -n 'secretRef:' "$tmp/default.yaml"; then echo "FAIL output has an envFrom secretRef"; fail=1; else echo "ok   no envFrom secretRef in output"; fi

# replicas follows the value
r=$(render --set canopy.replicas=3 | dep_doc /dev/stdin orchard-canopy)
if printf '%s\n' "$r" | grep -qx '  replicas: 3'; then echo "ok   canopy replicas 3"; else echo "FAIL canopy replicas value"; fail=1; fi

# No host-level access anywhere in the output.
for w in hostNetwork hostPath hostPort hostPID hostIPC; do
  if grep -q "$w" "$tmp/default.yaml"; then echo "FAIL output contains $w"; fail=1; else echo "ok   no $w"; fi
done

t=$(dep_doc "$tmp/default.yaml" orchard-trellis)
for p in readinessProbe livenessProbe; do probe trellis "$t" $p httpGet 8080 /actuator/health; done
skr trellis "$t" SPRING_DATASOURCE_PASSWORD orchard-trellis-secrets

# doc <rendered-file> <kind> <name>: prints the document of that kind and name.
doc() {
  awk -v wk="$2" -v want="$3" '
    function flush() { if (kind == wk && name == want) printf "%s", buf; buf = ""; kind = ""; name = "" }
    /^---/ { flush(); next }
    { buf = buf $0 "\n" }
    /^kind: / { kind = $2 }
    /^  name: / && name == "" { name = $2 }
    END { flush() }' "$1"
}

kvault=$(val "$(blk "$t" "- name: ORCHARD_KNOTHOLE_VAULT_PATH" 1)" value)
if [ "$kvault" = /var/lib/orchard/knothole/vault ]; then echo "ok   trellis ORCHARD_KNOTHOLE_VAULT_PATH $kvault"; else echo "FAIL ORCHARD_KNOTHOLE_VAULT_PATH '$kvault'"; fail=1; fi
kkey=$(val "$(blk "$t" "- name: ORCHARD_KNOTHOLE_MASTER_KEY_PATH" 1)" value)
if [ "$kkey" = /var/lib/orchard/knothole/master.key ]; then echo "ok   trellis ORCHARD_KNOTHOLE_MASTER_KEY_PATH $kkey"; else echo "FAIL ORCHARD_KNOTHOLE_MASTER_KEY_PATH '$kkey'"; fail=1; fi
km=$(blk "$t" "- name: knothole" 1)
inb "trellis knothole mount" "$km" "mountPath: /var/lib/orchard"
lacks "trellis knothole mount" "$km" "readOnly: true"
if [ "$(val "$km" mountPath)" = "$(dirname "$(dirname "$kvault")")" ]; then echo "ok   trellis knothole mountPath is two levels above vault path"; else echo "FAIL trellis knothole mountPath != dirname(dirname(vault))"; fail=1; fi
inb "trellis knothole volume" "$(blk "$t" "- name: knothole" 2)" "claimName: orchard-trellis-knothole"

pvc=$(doc "$tmp/default.yaml" PersistentVolumeClaim orchard-trellis-knothole)
inb "trellis pvc accessModes" "$(blk "$pvc" "accessModes:" 1)" "- ReadWriteOnce"
inb "trellis pvc storage" "$(blk "$pvc" "requests:" 1)" "storage: 1Gi"
lacks "trellis pvc default" "$pvc" "storageClassName"
npvc=$(grep -c '^kind: PersistentVolumeClaim$' "$tmp/default.yaml" || true)
if [ "$npvc" = 1 ]; then echo "ok   1 PersistentVolumeClaim"; else echo "FAIL PersistentVolumeClaim count $npvc"; fail=1; fi
pvc=$(render --set trellis.knothole.storageClassName=fast | doc /dev/stdin PersistentVolumeClaim orchard-trellis-knothole)
inb "trellis pvc storageClassName" "$pvc" "storageClassName: fast"
pvc=$(render --set trellis.knothole.storage=5Gi | doc /dev/stdin PersistentVolumeClaim orchard-trellis-knothole)
inb "trellis pvc storage override" "$(blk "$pvc" "requests:" 1)" "storage: 5Gi"
psc=$(blk "$t" "securityContext:" 1)
inb "trellis pod securityContext default" "$psc" "runAsNonRoot: true"
lacks "trellis pod securityContext default" "$psc" "fsGroup"
lacks "trellis pod securityContext default" "$psc" "fsGroupChangePolicy"
inb "trellis pod securityContext default uid" "$psc" "runAsUser: 1000"
inb "trellis pod securityContext default gid" "$psc" "runAsGroup: 1000"
psc=$(render --set trellis.podSecurityContext.runAsUser=2000 | dep_doc /dev/stdin orchard-trellis | { d=$(cat); blk "$d" "securityContext:" 1; })
inb "trellis pod securityContext runAsUser override" "$psc" "runAsUser: 2000"
lacks "trellis pod securityContext runAsUser override" "$psc" "runAsUser: 1000"
psc=$(render --set trellis.podSecurityContext.fsGroup=1000 | dep_doc /dev/stdin orchard-trellis | { d=$(cat); blk "$d" "securityContext:" 1; })
inb "trellis pod securityContext fsGroup" "$psc" "fsGroup: 1000"
inb "trellis pod securityContext fsGroup" "$psc" "fsGroupChangePolicy: OnRootMismatch"
inb "trellis pod securityContext fsGroup" "$psc" "runAsNonRoot: true"
psc=$(render --set trellis.podSecurityContext.fsGroup=1000 --set trellis.podSecurityContext.fsGroupChangePolicy=Always | dep_doc /dev/stdin orchard-trellis | { d=$(cat); blk "$d" "securityContext:" 1; })
inb "trellis pod securityContext explicit policy" "$psc" "fsGroupChangePolicy: Always"
lacks "trellis pod securityContext explicit policy" "$psc" "OnRootMismatch"
psc=$(render --set trellis.podSecurityContext.runAsNonRoot=false | dep_doc /dev/stdin orchard-trellis | { d=$(cat); blk "$d" "securityContext:" 1; })
nr=$(printf '%s\n' "$psc" | grep -c 'runAsNonRoot:' || true)
if [ "$nr" = 1 ]; then echo "ok   trellis pod securityContext one runAsNonRoot"; else echo "FAIL trellis pod securityContext runAsNonRoot count $nr"; fail=1; fi
inb "trellis pod securityContext runAsNonRoot stays" "$psc" "runAsNonRoot: true"
psc=$(render --set trellis.podSecurityContext=null | dep_doc /dev/stdin orchard-trellis | { d=$(cat); blk "$d" "securityContext:" 1; })
inb "trellis pod securityContext null value" "$psc" "runAsNonRoot: true"
inb "trellis strategy" "$(blk "$t" "strategy:" 1)" "type: Recreate"
inb "trellis pvc keep" "$(blk "$(doc "$tmp/default.yaml" PersistentVolumeClaim orchard-trellis-knothole)" "annotations:" 1)" "helm.sh/resource-policy: keep"

k=$(dep_doc "$tmp/default.yaml" orchard-canopy)
for p in readinessProbe livenessProbe; do
  probe canopy "$k" $p httpGet 3000 /actuator/health
  if [ -n "$(blk "$(blk "$k" "$p:" 1)" "tcpSocket:" 1)" ]; then echo "FAIL canopy $p uses tcpSocket"; fail=1; fi
done
lacks canopy "$k" "secretRef"
lacks canopy "$k" "secretName"
lacks canopy "$k" "orchard-trellis-secrets"
sec=$(blk "$(blk "$k" "- name: ORCHARD_FENCE_CLIENT_SECRET" 1)" "secretKeyRef:" 1)
inb "canopy client secret" "$sec" "name: orchard-fence-secrets"
inb "canopy client secret" "$sec" "key: FENCE_CLIENT_SECRET"
lacks canopy "$k" "FENCE_GATEWAY_CLIENT_SECRET"
lacks canopy "$k" "orchard-gateway-secrets"

f=$(dep_doc "$tmp/default.yaml" orchard-fence)
for p in readinessProbe livenessProbe; do probe fence "$f" $p httpGet 7779 /auth/actuator/health; done
for key in FENCE_CLIENT_SECRET FENCE_GATEWAY_CLIENT_SECRET GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET; do
  skr fence "$f" "$key" orchard-fence-secrets
done
# The Google keys may be absent from the Secret: the pod must still start.
for key in GOOGLE_CLIENT_ID GOOGLE_CLIENT_SECRET; do
  inb "fence $key secretKeyRef" "$(blk "$(blk "$f" "- name: $key" 1)" "secretKeyRef:" 1)" "optional: true"
done
for key in FENCE_CLIENT_SECRET FENCE_GATEWAY_CLIENT_SECRET; do
  lacks "fence $key secretKeyRef" "$(blk "$(blk "$f" "- name: $key" 1)" "secretKeyRef:" 1)" "optional:"
done
fenv=$(val "$(blk "$f" "- name: FENCE_SIGNING_KEY_PATH" 1)" value)
if [ "$fenv" = /opt/orchard/fence/signing-key.jwk ]; then echo "ok   fence FENCE_SIGNING_KEY_PATH $fenv"; else echo "FAIL FENCE_SIGNING_KEY_PATH '$fenv'"; fail=1; fi
fm=$(blk "$f" "- name: signing-key" 1)
inb "fence signing-key mount" "$fm" "mountPath: /opt/orchard/fence"
inb "fence signing-key mount" "$fm" "readOnly: true"
if [ "$(val "$fm" mountPath)" = "$(dirname "$fenv")" ]; then echo "ok   fence mountPath is dirname of env path"; else echo "FAIL fence mountPath != dirname(env)"; fail=1; fi
fv=$(blk "$f" "- name: signing-key" 2)
inb "fence signing-key volume" "$fv" "secretName: orchard-fence-signing-key"
inb "fence signing-key items" "$(blk "$fv" "items:" 1)" "- key: signing-key.jwk"
inb "fence signing-key items" "$(blk "$fv" "items:" 1)" "path: $(basename "$fenv")"

g=$(dep_doc "$tmp/default.yaml" orchard-gateway)
for p in readinessProbe livenessProbe; do probe gateway "$g" $p httpGet 8081 /actuator/health; done
skr gateway "$g" GATEWAY_OAUTH2_CLIENT_SECRET orchard-gateway-secrets
inb "gateway ssh port" "$(blk "$g" "- name: ssh" 1)" "containerPort: 2222"
inb "gateway http port" "$(blk "$g" "- name: http" 1)" "containerPort: 8081"
genv=$(val "$(blk "$g" "- name: GATEWAY_HOST_KEY_PATH" 1)" value)
if [ "$genv" = /opt/orchard/gateway/gateway-host-key ]; then echo "ok   gateway GATEWAY_HOST_KEY_PATH $genv"; else echo "FAIL GATEWAY_HOST_KEY_PATH '$genv'"; fail=1; fi
gm=$(blk "$g" "- name: host-key" 1)
inb "gateway host-key mount" "$gm" "mountPath: /opt/orchard/gateway"
inb "gateway host-key mount" "$gm" "readOnly: true"
if [ "$(val "$gm" mountPath)" = "$(dirname "$genv")" ]; then echo "ok   gateway mountPath is dirname of env path"; else echo "FAIL gateway mountPath != dirname(env)"; fail=1; fi
gv=$(blk "$g" "- name: host-key" 2)
inb "gateway host-key volume" "$gv" "secretName: orchard-gateway-secrets"
inb "gateway host-key items" "$(blk "$gv" "items:" 1)" "- key: gateway-host-key"
inb "gateway host-key items" "$(blk "$gv" "items:" 1)" "path: $(basename "$genv")"
lacks gateway "$g" "internal"
lacks gateway "$g" "INTERNAL_SSH"

# Signing-key secret name: existing wins.
fe=$(render --set fence.signingKey.existingSecret=my-jwk | dep_doc /dev/stdin orchard-fence)
inb fence-existing-key "$(blk "$fe" "- name: signing-key" 2)" "secretName: my-jwk"

# Pod template checksum/config rolls pods when the ConfigMaps change.
sums=""
for svc in trellis canopy fence gateway; do
  cs=$(val "$(blk "$(dep_doc "$tmp/default.yaml" "orchard-$svc")" "annotations:" 1)" checksum/config)
  if printf '%s\n' "$cs" | grep -Eq '^[0-9a-f]{64}$'; then echo "ok   $svc checksum/config"; else echo "FAIL $svc checksum/config '$cs'"; fail=1; fi
  sums="$sums $cs"
done
if [ "$(printf '%s\n' $sums | sort -u | wc -l | tr -d ' ')" = 1 ]; then echo "ok   checksum/config identical across Deployments"; else echo "FAIL checksum/config differs across Deployments"; fail=1; fi
cs2=$(val "$(blk "$(dep_doc "$tmp/clientid.yaml" orchard-canopy)" "annotations:" 1)" checksum/config)
if [ -n "$cs2" ] && [ "$cs2" != "${sums# }" ] && [ "$cs2" != "$(printf '%s\n' $sums | head -1)" ]; then echo "ok   checksum/config changes with config"; else echo "FAIL checksum/config unchanged by fence.clientId"; fail=1; fi

# Negative control: the extractor must find nothing for a nonexistent Deployment.
n=$(dep_doc "$tmp/default.yaml" orchard-nonexistent)
if [ -z "$n" ]; then echo "ok   deployment extractor negative control"; else echo "FAIL deployment extractor matched nonexistent"; fail=1; fi

# ---- Kubernetes groves ----------------------------------------------------
# The default render keeps the signing-key Job's Role; naming an existing Secret
# removes it, so any Role left would be a groves one.
render --set fence.signingKey.existingSecret=my-jwk > "$tmp/nogroves.yaml"
for k in Role RoleBinding ClusterRole ClusterRoleBinding ServiceAccount Namespace NetworkPolicy \
  ValidatingAdmissionPolicy ValidatingAdmissionPolicyBinding; do
  n=$(grep -c "^kind: $k\$" "$tmp/nogroves.yaml" || true)
  if [ "$n" = 0 ]; then echo "ok   groves off: no $k"; else echo "FAIL groves off: $n $k"; fail=1; fi
done
lacks "groves off" "$(cat "$tmp/nogroves.yaml")" "serviceAccountName"
render --set groves=null > "$tmp/nullgroves.yaml"
lacks "groves null" "$(cat "$tmp/nullgroves.yaml")" "automountServiceAccountToken: true"

# Negative control for the boolean guard in negative.sh: a real false renders, without grants.
r=$(render --set fence.signingKey.existingSecret=my-jwk --set groves.enabled=false)
lacks "groves.enabled=false" "$r" "kind: Role"

# A release name without "orchard" in it, so <release>-orchard-<svc> is exercised.
helm template dev "$chart" -n control -f "$chart/values.example.yaml" \
  --set fence.signingKey.existingSecret=my-jwk \
  --set groves.enabled=true --set 'groves.namespaces[0].name=my-groves' > "$tmp/groves.yaml"

# rules <role-doc>: the rules section, to compare as a whole (an extra rule or verb fails).
rules() { printf '%s\n' "$1" | awk '/^rules:/ { on = 1; next } /^[^ ]/ { on = 0 } on && NF'; }
same() { # same <label> <expected> <got>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else printf 'FAIL %s: want\n%s\ngot\n%s\n' "$1" "$2" "$3"; fail=1; fi
}
rule() { # rule <resource> <verb>...: one rule as toYaml renders it
  r=$1; shift
  printf -- '  - apiGroups:\n    - ""\n    resources:\n    - %s\n    verbs:' "$r"
  for v in "$@"; do printf '\n    - %s' "$v"; done
}
pods=$(rule pods create get list delete)
claims=$(rule persistentvolumeclaims create get update delete)
events=$(rule events list)
exec_=$(rule pods/exec create get)
# role <component> <rules>
role() {
  name=dev-orchard-$1
  role=$(doc "$tmp/groves.yaml" ClusterRole "$name-groves")
  lacks "$1 ClusterRole" "$role" "namespace:"
  lacks "$1 ClusterRole" "$role" "aggregationRule"
  same "$1 ClusterRole rules" "$2" "$(rules "$role")"
  rb=$(doc "$tmp/groves.yaml" RoleBinding "$name-groves")
  inb "$1 RoleBinding namespace" "$rb" "namespace: my-groves"
  inb "$1 roleRef" "$(blk "$rb" "roleRef:" 1)" "kind: ClusterRole"
  inb "$1 roleRef" "$(blk "$rb" "roleRef:" 1)" "name: $name-groves"
  same "$1 RoleBinding subject" "  - kind: ServiceAccount
    name: $name
    namespace: control" "$(printf '%s\n' "$rb" | awk '/^subjects:/ { on = 1; next } /^[^ ]/ { on = 0 } on && NF')"
}
role trellis "$pods
$claims
$events
$exec_"
role gateway "$exec_"
for svc in trellis gateway; do
  name=dev-orchard-$svc
  d=$(dep_doc "$tmp/groves.yaml" "$name")
  sa=$(val "$d" serviceAccountName)
  if [ "$sa" = "$name" ]; then echo "ok   $svc serviceAccountName $sa"; else echo "FAIL $svc serviceAccountName '$sa'"; fail=1; fi
  inb "$svc ServiceAccount" "$(doc "$tmp/groves.yaml" ServiceAccount "$name")" "name: $name"
  inb "$svc token mounted" "$d" "automountServiceAccountToken: true"
done

d=$(doc "$tmp/groves.yaml" Namespace my-groves)
inb "Namespace" "$d" 'orchard.org/groves: "true"'
inb "Namespace" "$d" "pod-security.kubernetes.io/enforce: privileged"
inb "Namespace" "$d" "helm.sh/resource-policy: keep"

# The admission policy: the chart's copy of orchard's file, with only the keep annotation
# added to each object. Helm's document separators, source comments and blank lines are
# not compared.
plain() { grep -v -e '^---$' -e '^# Source: ' -e '^$' "$@"; }
helm template dev "$chart" -n control -f "$chart/values.example.yaml" \
  --set groves.enabled=true -s templates/groves-admission-policy.yaml > "$tmp/vap.yaml"
same "admission policy matches the file" "$(plain "$chart/files/grove-admission-policy.yaml")" \
  "$(plain "$tmp/vap.yaml" | grep -v -e '^  annotations:$' -e '^    helm.sh/resource-policy: keep$')"
n=$(grep -c '^    helm.sh/resource-policy: keep$' "$tmp/vap.yaml" || true)
if [ "$n" = 2 ]; then echo "ok   admission policy and binding kept"; else echo "FAIL keep annotations: $n"; fail=1; fi
r=$(render --set groves.enabled=true --set groves.createAdmissionPolicy=false)
lacks "createAdmissionPolicy=false" "$r" "kind: ValidatingAdmissionPolicy"

np=$(doc "$tmp/groves.yaml" NetworkPolicy dev-orchard-plant-pods)
inb "policy" "$np" "namespace: my-groves"
inb "policy selects plant pods" "$(blk "$np" "podSelector:" 1)" "orchard.org/role: plant"
inb "policy types" "$np" 'policyTypes: ["Ingress", "Egress"]'
# Ingress is restricted and has no rule: plant pods accept no connections.
lacks "policy ingress" "$np" "ingress:"
# The whole of egress, so that an extra peer or port fails.
same "policy egress" '    - ports:
        - protocol: UDP
          port: 53
        - protocol: TCP
          port: 53
    - to:
        - ipBlock:
            cidr: 0.0.0.0/0
            except:
              - 10.0.0.0/8
              - 172.16.0.0/12
              - 192.168.0.0/16
              - 100.64.0.0/10
              - 169.254.0.0/16
        - ipBlock:
            cidr: "::/0"
            except:
              - fc00::/7
              - fe80::/10' "$(printf '%s\n' "$np" | awk 'on && NF; /^  egress:/ { on = 1 }')"

over=$(helm template dev "$chart" -n control -f "$chart/values.example.yaml" \
  --set groves.enabled=true --set 'groves.namespaces[0].name=my-groves' \
  --set groves.createNamespaces=false --set 'groves.networkPolicy.blockedCIDRs={203.0.113.0/24}')
np=$(printf '%s\n' "$over" | doc /dev/stdin NetworkPolicy dev-orchard-plant-pods)
inb "policy CIDR override" "$np" "- 203.0.113.0/24"
lacks "policy CIDR override" "$np" "10.0.0.0/8"
lacks "createNamespaces=false" "$over" "kind: Namespace"
for svc in canopy fence; do
  d=$(dep_doc "$tmp/groves.yaml" "dev-orchard-$svc")
  inb "$svc groves on, no token" "$d" "automountServiceAccountToken: false"
  lacks "$svc groves on" "$d" "serviceAccountName"
done
count() { # count <label> <rendered-file> <kind:n>...
  label=$1 file=$2; shift 2
  for kn in "$@"; do
    n=$(grep -c "^kind: ${kn%:*}\$" "$file" || true)
    if [ "$n" = "${kn#*:}" ]; then echo "ok   $label: $n ${kn%:*}"; else echo "FAIL $label: ${kn%:*} want ${kn#*:} got $n"; fail=1; fi
  done
}
count "one namespace" "$tmp/groves.yaml" Role:0 RoleBinding:2 ServiceAccount:2 ClusterRole:2 ClusterRoleBinding:0 Namespace:1 NetworkPolicy:1 \
  ValidatingAdmissionPolicy:1 ValidatingAdmissionPolicyBinding:1

# An empty list is valid: the ClusterRoles, bound nowhere.
helm template dev "$chart" -n control -f "$chart/values.example.yaml" \
  --set fence.signingKey.existingSecret=my-jwk \
  --set groves.enabled=true --set-json 'groves.namespaces=[]' > "$tmp/nons.yaml"
count "no namespaces" "$tmp/nons.yaml" Role:0 RoleBinding:0 ServiceAccount:2 ClusterRole:2 ClusterRoleBinding:0 Namespace:0 NetworkPolicy:0 \
  ValidatingAdmissionPolicy:1 ValidatingAdmissionPolicyBinding:1

# Two entries: everything per entry, the admission policy once.
helm template dev "$chart" -n control -f "$chart/values.example.yaml" \
  --set fence.signingKey.existingSecret=my-jwk --set groves.enabled=true \
  --set-json 'groves.namespaces=[{"name":"a"},{"name":"b"}]' > "$tmp/two.yaml"
count "two namespaces" "$tmp/two.yaml" RoleBinding:4 ClusterRole:2 ClusterRoleBinding:0 Namespace:2 NetworkPolicy:2 \
  ValidatingAdmissionPolicy:1 ValidatingAdmissionPolicyBinding:1
# bindings <rendered-file>: "namespace role" for each RoleBinding.
bindings() {
  awk '
    function flush() { if (kind == "RoleBinding") print ns, name; kind = ""; name = ""; ns = "" }
    /^---/ { flush(); next }
    /^kind: / { kind = $2 }
    /^  name: / && name == "" { name = $2 }
    /^  namespace: / && ns == "" { ns = $2 }
    END { flush() }' "$1" | LC_ALL=C sort
}
same "two namespaces bindings" "a dev-orchard-gateway-groves
a dev-orchard-trellis-groves
b dev-orchard-gateway-groves
b dev-orchard-trellis-groves" "$(bindings "$tmp/two.yaml")"
same "two namespaces policies" "a
b" "$(awk '/^kind: NetworkPolicy$/ { on = 1 } on && /^  namespace: / { print $2; on = 0 }' "$tmp/two.yaml" | LC_ALL=C sort)"

# NOTES are printed by install only; a client dry run needs no cluster.
notes() { helm install dev "$chart" --dry-run=client -n control -f "$chart/values.example.yaml" "$@" | sed -n '/^NOTES:/,$p'; }
has() { # has <label> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then echo "ok   $1 '$3'"; else echo "FAIL $1 missing '$3'"; fail=1; fi
}
on=$(notes --set groves.enabled=true --set-json 'groves.namespaces=[{"name":"a"},{"name":"b"}]')
has NOTES "$on" 'trowel provider add kubernetes --name a --namespace a'
has NOTES "$on" 'trowel provider add kubernetes --name b --namespace b'
has NOTES "$on" 'trowel provider default a'
has NOTES "$on" '--storage-class'
has NOTES "$on" 'installed the admission policy'
lacks "NOTES createNamespaces" "$on" 'did not create'
on=$(notes --set groves.enabled=true --set groves.createNamespaces=false --set groves.createAdmissionPolicy=false \
  --set-json 'groves.namespaces=[{"name":"a"}]')
has "NOTES createNamespaces=false" "$on" 'kubectl label namespace a orchard.org/groves=true pod-security.kubernetes.io/enforce=privileged'
has "NOTES createAdmissionPolicy=false" "$on" 'did not install the admission policy'
on=$(notes --set groves.enabled=true --set-json 'groves.namespaces=[]')
has "NOTES no namespaces" "$on" 'groves.namespaces is empty'
has "NOTES no namespaces" "$on" 'trowel provider add kubernetes --name my-groves --namespace my-groves'

# The by-hand commands, for the guide's release name and namespace. They must build what
# the chart renders for the same namespace.
manual() { sed -n "/^kubectl create namespace my-groves\$/,/^EOF\$/p"; }
hand=$(helm install orchard "$chart" --dry-run=client -n orchard -f "$chart/values.example.yaml" \
  --set groves.enabled=true --set-json 'groves.namespaces=[]' | manual)
helm template orchard "$chart" -n orchard -f "$chart/values.example.yaml" \
  --set fence.signingKey.existingSecret=my-jwk \
  --set groves.enabled=true --set 'groves.namespaces[0].name=my-groves' > "$tmp/hand.yaml"
has "by hand" "$hand" "kubectl create namespace my-groves"
has "by hand" "$hand" "kubectl label namespace my-groves orchard.org/groves=true pod-security.kubernetes.io/enforce=privileged"
# One command per rendered RoleBinding: namespace, name, ClusterRole and subject.
wanted=$(awk '
  function flush() {
    if (kind == "RoleBinding") printf "kubectl create rolebinding %s -n %s --clusterrole=%s --serviceaccount=%s:%s\n", name, ns, ref, sns, sa
    kind = ""; name = ""; ns = ""; sect = ""
  }
  /^---/ { flush(); next }
  /^[^ ]/ { sect = $1 }
  /^kind: / { kind = $2 }
  sect == "metadata:" && /^  name: / { name = $2 }
  sect == "metadata:" && /^  namespace: / { ns = $2 }
  sect == "roleRef:" && /^  name: / { ref = $2 }
  sect == "subjects:" && /^    name: / { sa = $2 }
  sect == "subjects:" && /^    namespace: / { sns = $2 }
  END { flush() }' "$tmp/hand.yaml" | LC_ALL=C sort)
same "by hand rolebindings" "$wanted" "$(printf '%s\n' "$hand" | grep '^kubectl create rolebinding' | LC_ALL=C sort)"
# The NetworkPolicy, apart from the chart's labels.
rendered=$(doc "$tmp/hand.yaml" NetworkPolicy orchard-plant-pods | awk '/^  labels:/ { skip = 1; next } skip && /^    / { next } { skip = 0 } /^#/ { next } NF')
same "by hand NetworkPolicy" "$rendered" "$(printf '%s\n' "$hand" | sed -n "/<<'EOF'\$/,/^EOF\$/p" | sed '1d;$d')"
same "guide by-hand commands match NOTES" "$hand" "$(manual < "$chart/../../../guides/helm-orchard.md")"

off=$(notes)
if [ -n "$off" ]; then lacks "NOTES groves off" "$off" "grove"; else echo "FAIL NOTES empty"; fail=1; fi

exit "$fail"
