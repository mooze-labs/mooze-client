#!/usr/bin/env bash
# Fails when a test that asserted a known defect comes back.
#
# Before their fixes, six tests asserted the wrong behaviour as expected:
# an unknown asset read as L-BTC, a timed-out Liquid spend that still ran,
# Pix cents truncated, a subtract-fee send that drained the wallet, the old
# Rust payment URI parser, and a SideSwap PSET signed without being
# checked. Each fix inverted or replaced its test. This gate searches the
# test code for the exact old assertions, so none can return unnoticed.
#
# Usage: tools/defect_assertions_gate.sh [--self-test] [<root>]
#
#   <root>       the tree to search (default: this repository). Searched:
#                apps/mobile/test, crates/*/src, crates/*/tests and
#                packages/mooze_core_bridge; *.dart and *.rs files, outside
#                target, build and .dart_tool.
#   --self-test  plants each old assertion in a throwaway tree and checks
#                that the gate finds it, and that a clean tree passes.
#
# Exit codes: 0 no old assertion found (or the self-test passed); 1 an old
# assertion is back, each printed with its file and line (or the self-test
# failed); 2 usage error.

set -uo pipefail

# One old assertion per line: the exact text, a tab, what it asserted.
patterns() {
  cat <<'EOF'
should default to L-BTC for unknown asset IDs	a payment request with an unknown asset id is paid as L-BTC
expect(result.asset, Asset.lbtc); // Default to L-BTC	a payment request with an unknown asset id is paid as L-BTC
assetid=unknown")).asset, Some(Asset::Lbtc)	the Rust payment URI parser reads an unknown asset id as L-BTC
detect_amount("lnbc25000001pxyz").amount_sats, Some(2_500)	the Rust payment URI parser accepts Lightning and reads a bare BOLT11 amount as millisats
queued section should still execute	a Liquid spend that timed out waiting for the lock still runs
expect(queuedRan, isTrue	a Liquid spend that timed out waiting for the lock still runs
amount_in_cents(0.29), 28	a Pix amount is truncated to the cent (R$ 0,29 charged as 28 cents)
drain.subtract_fee_from_amount = true	a send that subtracts its fee drains the whole wallet
signed.lock().unwrap().as_slice(), ["cHNldA=="]	a SideSwap PSET is signed without being checked against the quote (the dummy "cHNldA==" is signed)
"signed:cHNldA=="	a SideSwap PSET is signed without being checked against the quote (the dummy's signature is submitted)
EOF
}

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

# Searches $1; prints every hit once; returns 1 when there is one.
scan() {
  local root=$1 dirs=() d pattern what hit records= count=0
  for d in "$root"/apps/mobile/test "$root"/crates/*/src "$root"/crates/*/tests "$root"/packages/mooze_core_bridge; do
    [ -d "$d" ] && dirs+=("$d")
  done
  if [ ${#dirs[@]} -eq 0 ]; then
    echo "defect-assertion gate: nothing to search under $root" >&2
    return 2
  fi
  while IFS=$'\t' read -r pattern what; do
    [ -n "$pattern" ] || continue
    count=$((count + 1))
    while IFS= read -r hit; do
      [ -n "$hit" ] && records+="${hit#"$root"/}"$'\t'"$what"$'\n'
    done < <(grep -rnF --include='*.dart' --include='*.rs' \
      --exclude-dir=target --exclude-dir=build --exclude-dir=.dart_tool \
      -e "$pattern" -- "${dirs[@]}")
  done < <(patterns)
  if [ -n "$records" ]; then
    # Two patterns can match one line: report it once.
    printf '%s' "$records" | awk -F '\t' '!seen[$1]++ { print "old defect assertion: " $1; print "  it asserted: " $2 }'
    echo "defect-assertion gate: an old assertion is back; assert the fixed behaviour instead"
    return 1
  fi
  echo "defect-assertion gate: none of the $count old assertions is back"
  return 0
}

SELF_TEST_DIR=
self_test() {
  local tmp failures=0 pattern what file rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/defect-gate.XXXXXX") || return 2
  SELF_TEST_DIR=$tmp
  trap 'rm -rf "$SELF_TEST_DIR"' EXIT
  mkdir -p "$tmp/apps/mobile/test" "$tmp/crates/core/src" "$tmp/crates/core/tests" \
    "$tmp/packages/mooze_core_bridge/rust/src" "$tmp/crates/core/target" "$tmp/docs"
  echo "void main() {}" >"$tmp/apps/mobile/test/clean_test.dart"

  if scan "$tmp" >/dev/null; then
    echo "ok    a clean tree passes"
  else
    echo "FAIL  a clean tree fails"
    failures=$((failures + 1))
  fi

  while IFS=$'\t' read -r pattern what; do
    [ -n "$pattern" ] || continue
    for file in apps/mobile/test/planted_test.dart crates/core/src/planted.rs crates/core/tests/planted.rs \
      packages/mooze_core_bridge/rust/src/planted.rs; do
      printf '  %s\n' "$pattern" >"$tmp/$file"
      scan "$tmp" >"$tmp/out" 2>&1
      rc=$?
      if [ "$rc" -eq 1 ] && grep -qF "$file:1:" "$tmp/out"; then
        :
      else
        echo "FAIL  not found in $file: $pattern"
        failures=$((failures + 1))
      fi
      rm -f "$tmp/$file"
    done
    echo "ok    found everywhere it is searched: $pattern"
  done < <(patterns)

  # Build output and files outside the searched trees are not test code.
  patterns | head -1 | cut -f1 >"$tmp/crates/core/target/planted.rs"
  patterns | head -1 | cut -f1 >"$tmp/docs/planted.dart"
  patterns | head -1 | cut -f1 >"$tmp/apps/mobile/test/notes.md"
  if scan "$tmp" >/dev/null; then
    echo "ok    target/, docs/ and non-source files are not searched"
  else
    echo "FAIL  a file outside the searched sources was flagged"
    failures=$((failures + 1))
  fi

  if [ "$failures" -eq 0 ]; then
    echo "defect-assertion gate self-test: every check passed"
    return 0
  fi
  echo "defect-assertion gate self-test: $failures check(s) failed"
  return 1
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  --self-test)
    [ $# -eq 1 ] || {
      echo "usage: tools/defect_assertions_gate.sh [--self-test] [<root>]" >&2
      exit 2
    }
    self_test
    exit $?
    ;;
  -*)
    echo "usage: tools/defect_assertions_gate.sh [--self-test] [<root>]" >&2
    exit 2
    ;;
esac
[ $# -le 1 ] || {
  echo "usage: tools/defect_assertions_gate.sh [--self-test] [<root>]" >&2
  exit 2
}
ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
[ -d "$ROOT" ] || {
  echo "defect-assertion gate: no such directory: $ROOT" >&2
  exit 2
}
ROOT=$(cd "$ROOT" && pwd)
scan "$ROOT"
exit $?
