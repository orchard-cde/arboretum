#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out" "$out.log"' EXIT
cd "$here/.."
if ! ansible-playbook -i localhost, tests/render-macos.yml -e "render_out=$out" </dev/null >"$out.log" 2>&1; then
  cat "$out.log" >&2
  exit 1
fi
plist="$out/probe.plist"
plutil -lint "$plist"
expect() {
  local got
  got="$(plutil -extract "$1" raw -o - "$plist")"
  [[ "$got" == "$2" ]] || { echo "FAIL $1: got [$got] want [$2]"; exit 1; }
}
expect Label dev.orchard.probe
expect ProgramArguments.2 "/tmp/a b/app.jar"
expect WorkingDirectory "/tmp/work dir"
expect EnvironmentVariables.PLAIN value
expect EnvironmentVariables.HOSTILE "p\$a ss\`w'o\"rd&<x>"
expect EnvironmentVariables.EMPTY ""
expect RunAtLoad true
expect KeepAlive.SuccessfulExit false
expect StandardOutPath "$out/logs/probe.log"
echo "macOS render checks passed"
