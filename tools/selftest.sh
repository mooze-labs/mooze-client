#!/usr/bin/env bash
# Self-test of the counter-proof tools on a known-red case.
#
# Usage: tools/selftest.sh [--no-dart] [--no-rust] [--workdir <dir>]
#
# Builds a throwaway git repository with two commits: "base", where a
# reais-to-cents conversion truncates (0.29 gives 28 cents), and "fix",
# where it rounds and new tests assert 29. Then checks that:
#   - tools/counterproof.sh exits 0 on base (the new test fails there), 1 on
#     fix (it passes there), 5 for a test that needs an API base lacks, 4
#     when the baseline cannot load, and 2 on bad usage; and that it leaves
#     no worktree, temporary directory or change in the repository it reads;
#   - tools/mutate.py kills the mutant that undoes the fix (exit 0), reports
#     an equivalent mutant as a survivor (1), refuses a plan that does not
#     match the code (2), and flags a mutant that does not compile (4);
#   - both report a run of 0 tests as an error (exit 5), never as a result,
#     and neither reuses a newer build that another checkout left in the
#     shared target directory, of the crate under test or of a path
#     dependency;
#   - tools/check_pr_body.py refuses the unfilled pull request template and
#     accepts a filled body.
# The Rust half needs cargo, the Dart half Flutter (FLUTTER, or fvm). The
# Dart half takes a few minutes: each `flutter test` run compiles.
#
# Exit codes: 0 every check passed; 1 a check failed; 2 usage error.

set -uo pipefail

TOOLS=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$TOOLS")
DART=1
RUST=1
WORKDIR=${TMPDIR:-/tmp}
while [ $# -gt 0 ]; do
  case "$1" in
    --no-dart) DART= ;;
    --no-rust) RUST= ;;
    --workdir)
      [ $# -ge 2 ] || {
        echo "selftest: --workdir needs a value" >&2
        exit 2
      }
      WORKDIR=$2
      shift
      ;;
    -h | --help)
      awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
      exit 0
      ;;
    *)
      echo "selftest: unknown argument: $1" >&2
      exit 2
      ;;
  esac
  shift
done

mkdir -p "$WORKDIR" || exit 2
TMP=$(mktemp -d "${WORKDIR%/}/selftest.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
REPO=$TMP/repo
WORK=$TMP/work
mkdir -p "$REPO" "$WORK"
export CARGO_TARGET_DIR=$TMP/target

FAILURES=0
pass() { echo "ok    $*"; }
fail() {
  echo "FAIL  $*"
  FAILURES=$((FAILURES + 1))
}

# expect <exit code> <label> <command...>: runs the command, checks its exit
# code, and keeps its output in OUT.
OUT=
expect() {
  local want=$1 label=$2 rc
  shift 2
  OUT=$("$@" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    pass "$label (exit $rc)"
  else
    fail "$label: exit $rc, expected $want"
    printf '%s\n' "$OUT" | tail -25 | sed 's/^/        /'
  fi
}

# expect_output <label> <text>: the last output contains the text.
expect_output() {
  case "$OUT" in
    *"$2"*) pass "$1" ;;
    *)
      fail "$1: no '$2' in the output"
      printf '%s\n' "$OUT" | tail -25 | sed 's/^/        /'
      ;;
  esac
}

write() { # write <path in the fixture>; content on stdin
  mkdir -p "$(dirname "$REPO/$1")" && cat >"$REPO/$1"
}

# --- The fixture repository --------------------------------------------------

g() { git -C "$REPO" "$@"; }
g init -q
g config user.name selftest
g config user.email selftest@example.invalid
g config commit.gpgsign false
[ -f "$ROOT/.fvmrc" ] && cp "$ROOT/.fvmrc" "$REPO/.fvmrc"

write .gitignore <<'EOF'
*.g.dart
.dart_tool/
.fvm/
build/
target/
EOF
write crates/cents/Cargo.toml <<'EOF'
[package]
name = "cents"
version = "0.1.0"
edition = "2021"

[workspace]
EOF
write crates/cents/src/lib.rs <<'EOF'
/// Cents of an amount in reais.
pub fn amount_in_cents(reais: f64) -> u64 {
    (reais * 100.0) as u64
}

#[cfg(test)]
mod tests {
    #[test]
    fn whole_reais() {
        assert_eq!(super::amount_in_cents(10.0), 1000);
    }
}
EOF
# A workspace whose crate under test depends on a sibling member: cargo
# shares the build of a member between checkouts of the workspace (a path
# dependency outside the workspace is hashed by its absolute path, so it
# never is).
write crates/shop/Cargo.toml <<'EOF'
[workspace]
members = ["checkout", "rounding"]
resolver = "2"
EOF
write crates/shop/rounding/Cargo.toml <<'EOF'
[package]
name = "rounding"
version = "0.1.0"
edition = "2021"
EOF
write crates/shop/rounding/src/lib.rs <<'EOF'
/// Cents of an amount in reais.
pub fn to_cents(reais: f64) -> u64 {
    (reais * 100.0) as u64
}
EOF
write crates/shop/checkout/Cargo.toml <<'EOF'
[package]
name = "checkout"
version = "0.1.0"
edition = "2021"

[dependencies]
rounding = { path = "../rounding" }
EOF
write crates/shop/checkout/src/lib.rs <<'EOF'
/// Cents of a cart of amounts in reais.
pub fn total_cents(amounts: &[f64]) -> u64 {
    amounts.iter().map(|a| rounding::to_cents(*a)).sum()
}

#[cfg(test)]
mod tests {
    #[test]
    fn empty_cart() {
        assert_eq!(super::total_cents(&[]), 0);
    }
}
EOF
write apps/mobile/pubspec.yaml <<'EOF'
name: fixture_app
publish_to: none
environment:
  sdk: ^3.0.0
dev_dependencies:
  flutter_test:
    sdk: flutter
EOF
write apps/mobile/lib/cents.dart <<'EOF'
/// Cents of an amount in reais.
int amountInCents(double reais) => (reais * 100).toInt();
EOF
write apps/mobile/test/known_good_test.dart <<'EOF'
import 'package:fixture_app/cents.dart';
import 'package:fixture_app/version.g.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('whole reais', () {
    expect(fixtureVersion, 1);
    expect(amountInCents(10), 1000);
  });
}
EOF
g add -A
g commit -q -m base
BASE=$(g rev-parse HEAD)

write crates/cents/src/lib.rs <<'EOF'
/// How amounts are rounded to the cent.
pub const ROUNDING: &str = "half away from zero";

/// Cents of an amount in reais.
pub fn amount_in_cents(reais: f64) -> u64 {
    (reais * 100.0).round() as u64
}

#[cfg(test)]
mod tests {
    #[test]
    fn whole_reais() {
        assert_eq!(super::amount_in_cents(10.0), 1000);
    }
}
EOF
write crates/cents/tests/cents.rs <<'EOF'
#[test]
fn rounds_to_the_nearest_cent() {
    assert_eq!(cents::amount_in_cents(0.29), 29);
}
EOF
write crates/shop/rounding/src/lib.rs <<'EOF'
/// Cents of an amount in reais.
pub fn to_cents(reais: f64) -> u64 {
    (reais * 100.0).round() as u64
}
EOF
write crates/shop/checkout/tests/total.rs <<'EOF'
#[test]
fn totals_exact_cents() {
    assert_eq!(checkout::total_cents(&[0.29, 10.0]), 1029);
}
EOF
write crates/cents/tests/rounding.rs <<'EOF'
#[test]
fn names_its_rounding() {
    assert_eq!(cents::ROUNDING, "half away from zero");
}
EOF
write apps/mobile/lib/cents.dart <<'EOF'
/// Cents of an amount in reais.
int amountInCents(double reais) => (reais * 100).round();
EOF
write apps/mobile/test/cents_test.dart <<'EOF'
import 'package:fixture_app/cents.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rounds to the nearest cent', () {
    expect(amountInCents(0.29), 29);
  });
}
EOF
g add -A
g commit -q -m fix
FIX=$(g rev-parse HEAD)
# Generated, gitignored: only the working tree has it.
write apps/mobile/lib/version.g.dart <<'EOF'
const fixtureVersion = 1;
EOF
git init -q "$TMP/no-generated"

# A base-compatible variant of the Rust test, kept outside the repository.
cat >"$TMP/cents_cp.rs" <<'EOF'
use super::amount_in_cents;

#[test]
fn rounds_to_the_nearest_cent() {
    assert_eq!(amount_in_cents(0.29), 29);
}
EOF

snapshot() {
  (cd "$REPO" && find . -path ./.git -prune -o -type f -print | LC_ALL=C sort | xargs shasum)
  g status --porcelain --ignored
}
BEFORE=$(snapshot)

CP=(bash "$TOOLS/counterproof.sh" -C "$REPO" --workdir "$WORK")
MUT=(python3 "$TOOLS/mutate.py" -C "$REPO" --workdir "$WORK")

# --- counterproof.sh ---------------------------------------------------------

expect 2 "counterproof: an unknown commit is a usage error" "${CP[@]}" no-such-commit crates/cents/tests/cents.rs
expect 2 "counterproof: no test is a usage error" "${CP[@]}" "$BASE"
expect 2 "counterproof: a missing test is a usage error" "${CP[@]}" "$BASE" crates/cents/tests/missing.rs

if [ -n "$RUST" ]; then
  expect 0 "counterproof: the Rust test fails on base" "${CP[@]}" "$BASE" crates/cents/tests/cents.rs
  expect_output "counterproof: names the failing Rust test" "rounds_to_the_nearest_cent"
  expect_output "counterproof: shows the Rust assertion" "right: 29"
  expect 1 "counterproof: the Rust test passes on fix" "${CP[@]}" "$FIX" crates/cents/tests/cents.rs
  expect 5 "counterproof: a test that needs a new API does not compile on base" \
    "${CP[@]}" "$BASE" crates/cents/tests/rounding.rs
  expect 0 "counterproof: a Rust unit-test variant fails on base" \
    "${CP[@]}" "$BASE" --rust-unit "$TMP/cents_cp.rs=crates/cents/src/lib.rs"
  expect_output "counterproof: runs the variant as a child module" "counterproof_cents_cp"
  expect 5 "counterproof: a run of 0 tests is an error, not a failure" \
    "${CP[@]}" "$BASE" --name no_such_test --target-dir "$TMP/own-target" crates/cents/tests/cents.rs
  expect_output "counterproof: says that 0 tests ran" "ran 0 tests"
  if [ -d "$TMP/own-target/debug" ]; then
    pass "counterproof: builds in the --target-dir it is given"
  else
    fail "counterproof: nothing was built in --target-dir"
  fi
fi

if [ -n "$DART" ]; then
  expect 0 "counterproof: the Dart test fails on base" \
    "${CP[@]}" "$BASE" --baseline apps/mobile/test/known_good_test.dart apps/mobile/test/cents_test.dart
  expect_output "counterproof: shows the Dart assertion" "Actual: <28>"
  expect 1 "counterproof: the Dart test passes on fix" \
    "${CP[@]}" "$FIX" --baseline apps/mobile/test/known_good_test.dart apps/mobile/test/cents_test.dart
  expect 4 "counterproof: a baseline that cannot load stops the run" \
    "${CP[@]}" "$BASE" --baseline apps/mobile/test/known_good_test.dart \
    --generated-from "$TMP/no-generated" apps/mobile/test/cents_test.dart
fi

# --- mutate.py ---------------------------------------------------------------

plan() { # plan <name>; JSON on stdin
  cat >"$TMP/$1.json"
  echo "$TMP/$1.json"
}
rust_entry() { # rust_entry <name> <old> <new>
  printf '{"name": "%s", "file": "crates/cents/src/lib.rs", "old": "%s", "new": "%s", "filter": "rounds", "cargo_args": ["--test", "cents"]}' "$1" "$2" "$3"
}

expect 2 "mutate: a missing plan is a usage error" "${MUT[@]}" "$TMP/missing.json"
expect 2 "mutate: an 'old' that is not in the file is a plan error" \
  "${MUT[@]}" --commit "$FIX" "$(plan absent <<<"[$(rust_entry absent 'floor()' 'ceil()')]")"

if [ -n "$RUST" ]; then
  expect 0 "mutate: undoing the Rust fix is killed" \
    "${MUT[@]}" --commit "$FIX" --report "$TMP/report.md" "$(plan kill <<<"[$(rust_entry 'no rounding' '.round()' '')]")"
  OUT=$(cat "$TMP/report.md" 2>&1)
  expect_output "mutate: the report counts the kill" "1/1 killed"
  expect_output "mutate: the report names the failing test" "rounds_to_the_nearest_cent"
  expect 1 "mutate: an equivalent mutant survives" \
    "${MUT[@]}" --commit "$FIX" "$(plan survive <<<"[$(rust_entry 'no rounding' '.round()' ''), $(rust_entry 'factors swapped' '(reais * 100.0)' '(100.0 * reais)')]")"
  expect_output "mutate: names the survivor" "survivor: factors swapped"
  expect 4 "mutate: a mutant that does not compile proves nothing" \
    "${MUT[@]}" --commit "$FIX" "$(plan compile <<<"[$(rust_entry 'no such method' '.round()' '.round_to_cent()')]")"
  expect 5 "mutate: a run of 0 tests is an error" "${MUT[@]}" --commit "$FIX" "$(plan no-tests <<'EOF'
[{"name": "the test is no longer a test", "file": "crates/cents/tests/cents.rs", "old": "#[test]",
  "new": "#[allow(dead_code)]", "filter": "rounds", "cargo_args": ["--test", "cents"]}]
EOF
)"
  expect_output "mutate: reports the 0-test run as NO TESTS" "NO TESTS"
  case "$OUT" in
    *KILLED* | *SURVIVED*) fail "mutate: a run of 0 tests was counted as killed or survived" ;;
    *) pass "mutate: a run of 0 tests is neither killed nor survived" ;;
  esac
fi

# --- A shared target directory -----------------------------------------------

# Another checkout of the fix builds its test binaries into the same target
# directory, dated a day ahead: what a build of another worktree leaves
# there while a run waits for cargo's lock. Cargo must not take them for
# the code under test.
OTHER=$TMP/other
stale_binaries() {
  [ -d "$OTHER" ] || git clone -q "$REPO" "$OTHER"
  find "$OTHER/crates" -name '*.rs' -exec touch {} +
  for crate in cents shop; do
    (cd "$OTHER/crates/$crate" && CARGO_INCREMENTAL=0 cargo test --offline --all-features --no-run) >/dev/null 2>&1
  done
  python3 - "$CARGO_TARGET_DIR" <<'PY'
import os, sys, time
ahead = time.time() + 86400
for d, _, files in os.walk(sys.argv[1]):
    for f in files:
        os.utime(os.path.join(d, f), (ahead, ahead))
PY
}

if [ -n "$RUST" ]; then
  stale_binaries
  expect 0 "counterproof: a newer test binary of the fix in the shared target is not reused" \
    "${CP[@]}" "$BASE" crates/cents/tests/cents.rs
  stale_binaries
  expect 0 "mutate: a newer unmutated test binary in the shared target is not reused" \
    "${MUT[@]}" --commit "$FIX" "$(plan stale <<<"[$(rust_entry 'no rounding' '.round()' '')]")"
  # The code under test sits in a sibling member of the crate whose tests run.
  stale_binaries
  expect 0 "counterproof: a newer build of a path dependency is not reused" \
    "${CP[@]}" "$BASE" crates/shop/checkout/tests/total.rs
  stale_binaries
  expect 0 "mutate: a mutant in a path dependency is built, not taken from the shared target" \
    "${MUT[@]}" --commit "$FIX" "$(plan stale-dependency <<'EOF'
[{"name": "no rounding", "file": "crates/shop/rounding/src/lib.rs", "old": ".round()", "new": "",
  "crate": "crates/shop/checkout", "filter": "totals", "cargo_args": ["--test", "total"]}]
EOF
)"
fi

if [ -n "$DART" ]; then
  expect 0 "mutate: undoing the Dart fix is killed" "${MUT[@]}" --commit "$FIX" "$(plan dart <<'EOF'
[{"name": "no rounding", "file": "apps/mobile/lib/cents.dart", "old": ".round()", "new": ".toInt()",
  "tests": ["apps/mobile/test/cents_test.dart"]}]
EOF
)"
  expect_output "mutate: names the failing Dart test" "rounds to the nearest cent"
fi

# --- Nothing left behind -----------------------------------------------------

if [ "$(snapshot)" = "$BEFORE" ]; then
  pass "the fixture's working tree is unchanged"
else
  fail "the fixture's working tree changed"
fi
if [ "$(g worktree list | wc -l | tr -d ' ')" = 1 ]; then
  pass "no worktree is left registered"
else
  fail "a worktree is left: $(g worktree list)"
fi
left=$(find "$WORK" -mindepth 1 -maxdepth 1 -type d)
if [ -z "$left" ]; then
  pass "no temporary directory is left"
else
  fail "temporary directories are left: $left"
fi

# --- check_pr_body.py --------------------------------------------------------

CHECK=(python3 "$TOOLS/check_pr_body.py")
expect 1 "check_pr_body: the unfilled template is refused" "${CHECK[@]}" "$ROOT/.github/pull_request_template.md"
body() { printf '%b' "$1" >"$TMP/body.md"; }
body '## Summary\n\nx\n\n## Counter-proof\n\n```\nFAILED on base: rounds_to_the_nearest_cent\n```\n\n## Mutations\n\n5/5 killed\n'
expect 0 "check_pr_body: a filled body passes" "${CHECK[@]}" "$TMP/body.md"
body '## Counter-proof\r\n\r\nNot applicable: docs only\r\n\r\n## Mutations\r\n\r\nNot applicable: no guard\r\n'
expect 0 "check_pr_body: not applicable with a reason passes (CRLF body)" "${CHECK[@]}" "$TMP/body.md"
body '## Counter-proof\n\nN/A\n\n## Mutations\n\n3/3 killed\n'
expect 1 "check_pr_body: not applicable without a reason is refused" "${CHECK[@]}" "$TMP/body.md"
body '## Counter-proof\n\nfailed on base\n'
expect 1 "check_pr_body: a missing section is refused" "${CHECK[@]}" "$TMP/body.md"
body '## Counter-proof\n\n<!-- the hint -->\n\n## Mutations\n\n```\n## not a heading\n```\n'
expect 1 "check_pr_body: a section with only a comment is refused" "${CHECK[@]}" "$TMP/body.md"
expect_output "check_pr_body: says which section is empty" "empty section: ## Counter-proof"
printf '## Counter-proof\n\nfailed on base\n\n## Mutations\n\n2/2 killed\n' >"$TMP/body.md"
expect 0 "check_pr_body: reads standard input" bash -c "python3 '$TOOLS/check_pr_body.py' < '$TMP/body.md'"

echo
if [ "$FAILURES" -eq 0 ]; then
  echo "selftest: every check passed"
  exit 0
fi
echo "selftest: $FAILURES check(s) failed"
exit 1
