#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
cd "$here/.."
ansible-playbook -i localhost, tests/render-linux.yml -e "render_out=$out" </dev/null > /tmp/ansible-render.log 2>&1
if [[ "${1:-}" == "--update" ]]; then
  rm -rf "$here/golden/linux"
  mkdir -p "$here/golden/linux"
  cp "$out"/* "$here/golden/linux/"
  echo "golden updated"
  exit 0
fi
diff -ru "$here/golden/linux" "$out"
echo "linux render matches golden"
