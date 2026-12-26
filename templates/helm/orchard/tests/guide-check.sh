#!/bin/sh
# Checks the commands shown in a guide.
#   - Every line with "kubectl <word>" must use a verb on the allowlist: get, wait,
#     port-forward, apply, scale, delete, "create secret", "create namespace",
#     "create rolebinding" or "label namespace". Leading flags (-n NS, --namespace NS)
#     are skipped.
#   - Every flag on a "helm" line (continuation lines joined) must appear in
#     `helm upgrade --help`.
# Covers command and flag names only, not arguments or whether the commands succeed.
# Tooling: helm plus POSIX sh/awk/grep.
# Usage: sh templates/helm/orchard/tests/guide-check.sh <guide.md>
set -u

[ $# -eq 1 ] && [ -f "$1" ] || { echo "usage: guide-check.sh <guide.md>" >&2; exit 2; }
guide=$1
fail=0

helphelp=$(helm upgrade --help 2>&1) || { echo "FAIL: helm upgrade --help did not run" >&2; exit 2; }
[ -n "$helphelp" ] || { echo "FAIL: empty helm help" >&2; exit 2; }

# kubectl: print "verb[ subject]" for each kubectl invocation.
pairs=$(awk '
  {
    i = index($0, "kubectl")
    while (i > 0) {
      rest = substr($0, i + 7)
      if (rest ~ /^[ \t]+[-a-z]/) {
        n = split(rest, t, /[ \t]+/)
        verb = ""; sub_ = ""; skip = 0
        for (k = 1; k <= n; k++) {
          w = t[k]
          if (w == "") continue
          if (skip) { skip = 0; continue }
          if (w == "-n" || w == "--namespace" || w == "--context" || w == "--kubeconfig") { skip = 1; continue }
          if (w ~ /^-/) continue
          if (verb == "") { verb = w; if (verb != "create" && verb != "label") break; continue }
          sub_ = w; break
        }
        print (sub_ == "" ? verb : verb " " sub_)
      }
      rest2 = substr($0, i + 7)
      j = index(rest2, "kubectl")
      i = (j > 0) ? i + 7 + j - 1 : 0
    }
  }' "$guide")

for p in $(printf '%s\n' "$pairs" | tr ' ' '_'); do
  case "$p" in
    get|wait|port-forward|apply|scale|delete|create_secret|create_namespace|create_rolebinding|label_namespace) echo "ok   kubectl $(printf '%s' "$p" | tr '_' ' ')" ;;
    *) echo "FAIL kubectl $(printf '%s' "$p" | tr '_' ' ') is not on the allowlist"; fail=1 ;;
  esac
done

# helm: join backslash continuations, keep lines that invoke helm, check each flag.
flags=$(awk '
  { line = $0; while (line ~ /\\[ \t]*$/ && (getline nxt) > 0) { sub(/\\[ \t]*$/, "", line); line = line " " nxt }
    if (line ~ /(^|[^A-Za-z0-9_.\/-])helm[ \t]/) {
      n = split(line, t, /[ \t]+/)
      for (k = 1; k <= n; k++) if (t[k] ~ /^--?[A-Za-z]/) { f = t[k]; sub(/=.*/, "", f); sub(/[`.,;)]+$/, "", f); print f }
    } }' "$guide" | sort -u)

for f in $flags; do
  case "$f" in
    --*) re="(^|[ ,])$f([ =,]|\$)" ;;
    *)   re="(^|[ ])$f,"  ;;
  esac
  if printf '%s\n' "$helphelp" | grep -Eq -- "$re"; then echo "ok   helm $f"
  else echo "FAIL helm flag $f not in 'helm upgrade --help'"; fail=1; fi
done

[ -n "$pairs" ] || { echo "FAIL: no kubectl commands found (extractor matched nothing)"; fail=1; }
[ -n "$flags" ] || { echo "FAIL: no helm flags found (extractor matched nothing)"; fail=1; }
exit "$fail"
