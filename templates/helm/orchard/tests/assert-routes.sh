#!/bin/sh
# Asserts the Services and Ingress rendered from values.example.yaml.
# Tooling: no YAML parser; helm plus awk/grep. Assertions are scoped to the
# block they concern (one path entry, one Service), not whole-file greps.
# Usage: sh templates/helm/orchard/tests/assert-routes.sh   (no arguments)
set -eu

here=$(cd "$(dirname "$0")" && pwd)
chart=$(dirname "$here")
fail=0

render() { helm template orchard "$chart" -f "$chart/values.example.yaml" "$@"; }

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
inb() { # inb <label> <block> <fixed-string>
  if [ -z "$2" ]; then echo "FAIL $1: block empty, wanted '$3'"; fail=1
  elif printf '%s\n' "$2" | awk -v w="$3" '{ t = $0; sub(/^ +/, "", t) } t == w { f = 1 } END { exit !f }'; then echo "ok   $1 '$3'"
  else echo "FAIL $1 missing '$3'"; fail=1; fi
}
val() { # val <block> <key>: value of "key: value" (first match)
  printf '%s\n' "$1" | awk -v k="$2:" '{ t = $0; sub(/^ +/, "", t) } index(t, k " ") == 1 { sub(/^[^ ]+ /, "", t); print t; exit }'
}
eq() { # eq <label> <want> <got>
  if [ "$2" = "$3" ]; then echo "ok   $1 '$3'"; else echo "FAIL $1: want '$2' got '$3'"; fail=1; fi
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/orchard-routes.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
render > "$tmp/default.yaml"
render --set ingress.tls.secretName= > "$tmp/notls.yaml"
render --set ingress.className=nginx > "$tmp/class.yaml"
render --set gateway.service.type=NodePort > "$tmp/nodeport.yaml"

# ---- Ingress rules --------------------------------------------------------
ing=$(doc "$tmp/default.yaml" Ingress orchard)
if [ -z "$ing" ]; then echo "FAIL no Ingress named orchard"; fail=1; fi
inb "ingress host" "$(blk "$ing" "rules:" 1)" '- host: "orchard.example.internal"'

# path_entry <doc> <path> <pathType> <service> <port>
path_entry() {
  e=$(blk "$1" "- path: $2" 1)
  inb "route $2" "$e" "pathType: $3"
  inb "route $2" "$e" "name: $4"
  inb "route $2" "$e" "number: $5"
}
path_entry "$ing" /api Prefix orchard-trellis 8080
path_entry "$ing" /auth/session Exact orchard-canopy 3000
path_entry "$ing" /auth Prefix orchard-fence 7779
path_entry "$ing" / Prefix orchard-canopy 3000

# Order matters: the Exact /auth/session entry precedes /auth, and / is last.
order=$(printf '%s\n' "$ing" | awk '/- path: / { print $3 }' | tr '\n' ' ')
eq "route order" "/api /auth/session /auth / " "$order"

# ---- TLS ------------------------------------------------------------------
tls=$(blk "$ing" "tls:" 1)
inb "tls secret" "$(blk "$tls" "- hosts:" 1)" '- "orchard.example.internal"'
inb "tls secret" "$tls" "secretName: orchard-tls-example"

nt=$(doc "$tmp/notls.yaml" Ingress orchard)
if [ -z "$nt" ]; then echo "FAIL notls render has no Ingress"; fail=1; fi
if printf '%s\n' "$nt" | grep -q 'tls:'; then echo "FAIL empty tls.secretName still renders tls:"; fail=1; else echo "ok   no tls: key when secretName empty"; fi
if printf '%s\n' "$nt" | grep -q 'secretName'; then echo "FAIL empty tls.secretName still renders secretName"; fail=1; else echo "ok   no secretName when empty"; fi
inb "notls still routes" "$(blk "$nt" "- path: /api" 1)" "pathType: Prefix"

# ---- ingressClassName -----------------------------------------------------
if printf '%s\n' "$ing" | grep -q 'ingressClassName'; then echo "FAIL ingressClassName rendered with empty className"; fail=1; else echo "ok   no ingressClassName by default"; fi
ic=$(doc "$tmp/class.yaml" Ingress orchard)
inb "ingressClassName set" "$(blk "$ic" "spec:" 1)" "ingressClassName: nginx"

# ---- Services -------------------------------------------------------------
svc_check() { # svc_check <file> <component> <port> <name> <targetPort>
  s=$(doc "$1" Service "orchard-$2")
  if [ -z "$s" ]; then echo "FAIL no Service orchard-$2"; fail=1; return; fi
  eq "$2 service type" "$6" "$(val "$(blk "$s" "spec:" 1)" type)"
  p=$(blk "$s" "ports:" 1)
  inb "$2 service port" "$p" "port: $3"
  inb "$2 service port" "$p" "- name: $4"
  inb "$2 service port" "$p" "targetPort: $4"
  inb "$2 service selector" "$(blk "$s" "selector:" 1)" "app.kubernetes.io/component: $2"
}
svc_check "$tmp/default.yaml" trellis 8080 http http ClusterIP
svc_check "$tmp/default.yaml" canopy 3000 http http ClusterIP
svc_check "$tmp/default.yaml" fence 7779 http http ClusterIP
svc_check "$tmp/default.yaml" gateway 2222 ssh ssh ClusterIP
gw=$(doc "$tmp/nodeport.yaml" Service orchard-gateway)
eq "gateway service type follows value" NodePort "$(val "$(blk "$gw" "spec:" 1)" type)"

nsvc=$(grep -c '^kind: Service$' "$tmp/default.yaml" || true)
eq "Service count" 4 "$nsvc"

# No Service exposes 8081 (port or targetPort), in any rendering.
for f in default notls class nodeport; do
  if awk '/^kind: Service$/ { s = 1 } /^---/ { s = 0 } s && /(port|targetPort): 8081$/ { f = 1 } END { exit !f }' "$tmp/$f.yaml"; then
    echo "FAIL a Service exposes 8081 ($f)"; fail=1
  else echo "ok   no Service exposes 8081 ($f)"; fi
done

# Negative controls: extractor finds nothing for nonexistent objects.
eq "doc negative control (Service)" "" "$(doc "$tmp/default.yaml" Service orchard-nonexistent)"
eq "blk negative control" "" "$(blk "$ing" "- path: /nope" 1)"

exit "$fail"
