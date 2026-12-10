#!/bin/sh
# Render harness: helm lint + helm template with values.example.yaml.
# Tooling: no YAML parser; helm plus grep/awk (no yq, no PyYAML).
# Usage: sh templates/helm/orchard/tests/render.sh   (no arguments)
# Writes rendered output to a scratch file and exits non-zero on any failure.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
chart=$(dirname "$here")
out=${RENDER_OUT:-$(mktemp "${TMPDIR:-/tmp}/orchard-render.XXXXXX")}

helm lint "$chart" -f "$chart/values.example.yaml"
helm template orchard "$chart" -f "$chart/values.example.yaml" > "$out"
echo "rendered to $out"
