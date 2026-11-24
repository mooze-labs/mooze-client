#!/usr/bin/env bash
# Line coverage of the money paths of the Flutter app.
#
# Runs the apps/mobile suite with `flutter test --coverage` and prints the
# line coverage of each money directory and their total, then the files
# with the most uncovered lines when the total is under the target.
# Coverage is a signal, never a substitute for a counter-proof: by default
# the script exits 0 whatever the number.
#
# Directories (relative to apps/mobile; generated *.g.dart and *.freezed.dart
# files are left out):
#   lib/features/wallet  lib/features/swap  lib/features/pix
#   lib/shared/concurrency  lib/shared/formatters  lib/shared/prices
#
# lcov.info only lists libraries some test loaded, so a money file no test
# imports would drop out of the total. The run adds a test that imports
# every library of these directories (under .dart_tool, removed on exit),
# so such a file counts with 0 lines hit.
#
# Usage: tools/money_coverage.sh [options] [-- <flutter test options>]
#
#   --lcov <file>    read this lcov file (paths relative to apps/mobile)
#                    instead of running the tests.
#   --out <file>     where the run writes lcov.info, relative to apps/mobile
#                    (default: .dart_tool/money_coverage/lcov.info, which git
#                    ignores).
#   --target <pct>   the target (default 80).
#   --top <n>        how many files to list under the target (default 15).
#   --fail-under     exit 1 when the total is under the target.
#   --self-test      checks the computation on a small lcov file.
#   -h, --help       this text.
#
# Options after -- go to `flutter test` (for example --no-pub, --timeout
# 120s). When GITHUB_STEP_SUMMARY is set, the table is added to the job
# summary, and a total under the target is a workflow warning.
#
# Environment:
#   FLUTTER  the Flutter command (default: "fvm flutter" when fvm is
#            installed, else "flutter").
#
# Exit codes: 0 report printed (or the self-test passed); 1 --fail-under
# and the total is under the target (or the self-test failed); 2 usage
# error; 3 the test run failed, wrote no lcov file, or the file has no
# line of these directories.

set -uo pipefail

DIRS=(lib/features/wallet lib/features/swap lib/features/pix lib/shared/concurrency lib/shared/formatters lib/shared/prices)

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

die_usage() {
  echo "usage: tools/money_coverage.sh [--lcov <file>] [--out <file>] [--target <pct>] [--top <n>] [--fail-under] [--self-test] [-- <flutter test options>]" >&2
  exit 2
}

TOOLS=$(cd "$(dirname "$0")" && pwd)
APP=$(dirname "$TOOLS")/apps/mobile
LCOV=
OUT=
TARGET=80
TOP=15
FAIL_UNDER=
SELF_TEST=
FLUTTER_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --lcov | --out | --target | --top)
      [ $# -ge 2 ] || die_usage
      case "$1" in
        --lcov) LCOV=$2 ;;
        --out) OUT=$2 ;;
        --target) TARGET=$2 ;;
        --top) TOP=$2 ;;
      esac
      shift
      ;;
    --fail-under) FAIL_UNDER=1 ;;
    --self-test) SELF_TEST=1 ;;
    --)
      shift
      FLUTTER_ARGS=("$@")
      break
      ;;
    *) die_usage ;;
  esac
  shift
done
[[ "$TARGET" =~ ^[0-9]+([.][0-9]+)?$ ]] || die_usage
[[ "$TOP" =~ ^[0-9]+$ ]] || die_usage

# report <lcov file> <dir>...: prints the coverage of each <dir> and the
# total. Returns 1 under the target with --fail-under, 3 when no line of
# <dir>... is in the file.
report() {
  local lcov=$1
  shift
  awk -v dirs="$*" -v target="$TARGET" -v top="$TOP" -v fail_under="$FAIL_UNDER" \
    -v summary="${GITHUB_STEP_SUMMARY:-}" -v actions="${GITHUB_ACTIONS:-}" '
    function pct(h, f) { return f ? sprintf("%.1f%%", 100 * h / f) : "n/a" }
    function dir_of(path,    i) {
      for (i = 1; i <= nd; i++) if (index(path, d[i] "/") == 1) return i
      return 0
    }
    BEGIN { nd = split(dirs, d, " ") }
    /^SF:/ {
      file = substr($0, 4)
      sub(/^\.\//, "", file)
      di = dir_of(file)
      if (file ~ /\.(g|freezed)\.dart$/) di = 0
      next
    }
    /^DA:/ && di {
      split(substr($0, 4), a, ",")
      key = file SUBSEP a[1]
      # A file can appear in several records: a line counts once, hit if any record hit it.
      if (!(key in seen)) { seen[key] = 1; found[file]++; fdir[file] = di }
      if (a[2] > 0 && !(key in hitline)) { hitline[key] = 1; hit[file]++ }
      next
    }
    END {
      for (f in found) { df[fdir[f]] += found[f]; dh[fdir[f]] += hit[f]; tf += found[f]; th += hit[f]; nfiles++ }
      if (!tf) { print "money coverage: no line of the money directories in the lcov file"; exit 3 }
      printf "%-26s %8s %8s %8s\n", "directory", "lines", "hit", "cover"
      line = "| Directory | Lines | Hit | Coverage |\n|---|--:|--:|--:|\n"
      for (i = 1; i <= nd; i++) {
        printf "%-26s %8d %8d %8s\n", d[i], df[i], dh[i], pct(dh[i], df[i])
        line = line sprintf("| `%s` | %d | %d | %s |\n", d[i], df[i], dh[i], pct(dh[i], df[i]))
      }
      printf "%-26s %8d %8d %8s\n", "total", tf, th, pct(th, tf)
      line = line sprintf("| **total** | %d | %d | **%s** |\n", tf, th, pct(th, tf))
      under = (100 * th / tf) < target
      printf "\nmoney coverage: %s of %d lines in %d files (target %s%%)\n", pct(th, tf), tf, nfiles, target
      if (under && top > 0) {
        printf "\nfiles with the most uncovered lines:\n"
        for (f in found) miss[f] = found[f] - hit[f]
        for (k = 1; k <= top; k++) {
          best = ""
          for (f in miss) if (best == "" || miss[f] > miss[best] || (miss[f] == miss[best] && f < best)) best = f
          if (best == "" || miss[best] == 0) break
          printf "  %5d uncovered of %5d (%s)  %s\n", miss[best], found[best], pct(hit[best], found[best]), best
          listed = listed sprintf("| `%s` | %d | %d | %s |\n", best, miss[best], found[best], pct(hit[best], found[best]))
          delete miss[best]
        }
      }
      if (summary != "") {
        printf "### Money-path line coverage\n\n%s\nTarget: %s%%. Coverage is a signal, never a substitute for a counter-proof.\n", line, target >> summary
        if (listed != "") printf "\n| Most uncovered files | Uncovered | Lines | Coverage |\n|---|--:|--:|--:|\n%s", listed >> summary
      }
      if (under && actions == "true")
        printf "::warning title=Money-path coverage::%s is under the %s%% target\n", pct(th, tf), target
      exit (under && fail_under) ? 1 : 0
    }' "$lcov"
}

self_test() {
  local tmp rc failures=0 out
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/money-coverage.XXXXXX") || return 2
  # Wallet: 3 of 5 lines (b.dart line 1 is in two records, hit in the
  # second); swap: 0 of 2; generated, look-alike and outside files do not
  # count.
  cat >"$tmp/lcov.info" <<'EOF'
SF:lib/features/wallet/a.dart
DA:1,1
DA:2,0
DA:3,4
end_of_record
SF:lib/features/wallet/b.dart
DA:1,0
end_of_record
SF:lib/features/wallet/b.dart
DA:1,2
DA:2,0
end_of_record
SF:lib/features/swap/c.dart
DA:5,0
DA:6,0
end_of_record
SF:lib/features/wallet/a.g.dart
DA:1,0
end_of_record
SF:lib/features/wallets/x.dart
DA:1,0
end_of_record
SF:lib/features/home/d.dart
DA:1,0
end_of_record
EOF
  check() {
    if eval "$2"; then echo "ok    $1"; else
      echo "FAIL  $1"
      failures=$((failures + 1))
    fi
  }
  local two=(lib/features/wallet lib/features/swap)
  out=$(report "$tmp/lcov.info" "${two[@]}")
  rc=$?
  check "exits 0 under target without --fail-under" '[ "$rc" -eq 0 ]'
  check "wallet: 5 lines, 3 hit (a line in two records counts once, hit if one hit it)" \
    'grep -Eq "^lib/features/wallet +5 +3 +60.0%" <<<"$out"'
  check "swap: 2 lines, 0 hit" 'grep -Eq "^lib/features/swap +2 +0 +0.0%" <<<"$out"'
  check "total: 7 lines, 3 hit; generated, look-alike and outside files left out" \
    'grep -Eq "^total +7 +3 +42.9%" <<<"$out"'
  check "under target: lists the most uncovered file first" \
    'grep -A1 "most uncovered" <<<"$out" | grep -q "lib/features/swap/c.dart"'
  out=$(FAIL_UNDER=1 report "$tmp/lcov.info" "${two[@]}")
  rc=$?
  check "--fail-under exits 1 under target" '[ "$rc" -eq 1 ]'
  out=$(TARGET=40 FAIL_UNDER=1 report "$tmp/lcov.info" "${two[@]}")
  rc=$?
  check "--fail-under exits 0 at or over target, without the file list" \
    '[ "$rc" -eq 0 ] && ! grep -q "most uncovered" <<<"$out"'
  out=$(GITHUB_STEP_SUMMARY="$tmp/summary.md" GITHUB_ACTIONS=true report "$tmp/lcov.info" "${two[@]}")
  check "in GitHub Actions: job summary table and a warning under target" \
    'grep -q "| \*\*total\*\* | 7 | 3 | \*\*42.9%\*\* |" "$tmp/summary.md" && grep -q "^::warning" <<<"$out"'
  out=$(report "$tmp/lcov.info" lib/shared/prices)
  rc=$?
  check "no money line in the file: exit 3" '[ "$rc" -eq 3 ]'
  rm -rf "$tmp"
  if [ "$failures" -eq 0 ]; then
    echo "money coverage self-test: every check passed"
    return 0
  fi
  echo "money coverage self-test: $failures check(s) failed"
  return 1
}

if [ -n "$SELF_TEST" ]; then
  self_test
  exit $?
fi

if [ -n "$LCOV" ]; then
  [ -f "$LCOV" ] || {
    echo "money coverage: no such file: $LCOV" >&2
    exit 2
  }
  report "$LCOV" "${DIRS[@]}"
  exit $?
fi

if [ -n "${FLUTTER:-}" ]; then
  read -r -a FLUTTER_CMD <<<"$FLUTTER"
elif command -v fvm >/dev/null 2>&1; then
  FLUTTER_CMD=(fvm flutter)
else
  FLUTTER_CMD=(flutter)
fi

cd "$APP" || exit 2
HELPER_DIR=.dart_tool/money_coverage
HELPER=$HELPER_DIR/all_money_libraries_test.dart
OUT=${OUT:-$HELPER_DIR/lcov.info}
mkdir -p "$HELPER_DIR" "$(dirname "$OUT")" || exit 2
trap 'rm -f "$APP/$HELPER"' EXIT
{
  echo "// Written by tools/money_coverage.sh: loads every money library, so"
  echo "// one that no test imports still counts in the coverage."
  echo "// ignore_for_file: unused_import"
  echo "import 'package:flutter_test/flutter_test.dart';"
  find "${DIRS[@]}" -name '*.dart' ! -name '*.g.dart' ! -name '*.freezed.dart' | LC_ALL=C sort |
    while IFS= read -r f; do
      grep -q '^part of' "$f" || echo "import 'package:mooze_mobile/${f#lib/}';"
    done
  echo "void main() => test('every money library loads', () {});"
} >"$HELPER"
rm -f "$OUT"
echo "money coverage: ${FLUTTER_CMD[*]} test --coverage ${FLUTTER_ARGS[*]:-}"
"${FLUTTER_CMD[@]}" test --coverage --coverage-path "$OUT" ${FLUTTER_ARGS[@]+"${FLUTTER_ARGS[@]}"} test "$HELPER"
rc=$?
if [ "$rc" -ne 0 ] || [ ! -s "$OUT" ]; then
  echo "money coverage: the test run failed (exit $rc) or wrote no lcov file; no coverage computed" >&2
  exit 3
fi
echo
report "$OUT" "${DIRS[@]}"
