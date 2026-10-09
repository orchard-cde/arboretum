#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
logfile="$out.log"
trap 'rm -rf "$out" "$logfile"' EXIT
cd "$here/.."
for role in trellis canopy fence gateway proxy; do
  if ! ansible-playbook -i localhost, tests/render-linux.yml -e "render_out=$out render_role=$role" </dev/null >"$logfile" 2>&1; then
    cat "$logfile" >&2
    exit 1
  fi
done
if [[ "${1:-}" == "--update" ]]; then
  rm -rf "$here/golden/linux"
  mkdir -p "$here/golden/linux"
  cp "$out"/* "$here/golden/linux/"
  echo "golden updated"
  exit 0
fi
diff -ru "$here/golden/linux" "$out"
echo "linux render matches golden"
