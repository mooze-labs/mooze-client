#!/usr/bin/env bash
# Counter-proof: run a fix's tests on the commit before the fix and show that
# they fail there. A passing test proves nothing until it has been seen
# failing on the code it guards.
#
# Usage:
#   tools/counterproof.sh [options] <base> <test>...
#
#   <base>  the commit before the fix (anything `git rev-parse` reads).
#   <test>  a test file, relative to the repository root, as it is in the
#           working tree:
#             <flutter package>/test/**_test.dart  runs with `flutter test`
#             <crate>/tests/<name>.rs               runs with `cargo test --test <name>`
#
# The script adds a detached worktree of <base> in a new temporary directory,
# copies the tests and the gitignored generated Dart files into it, resolves
# dependencies, runs the baselines, then runs each test file on its own. It
# only reads the working tree, and it removes its worktree when it exits,
# also after an error or Ctrl-C.
#
# Options:
#   --baseline <test>         a Dart test that exists on <base> and must pass
#                             there first: a suite that does not load makes
#                             every test look caught. Repeatable. Default for
#                             apps/mobile: the sats input formatter test. Each
#                             crate gets its own baseline: its lib tests must
#                             compile on <base> and list at least one test.
#   --copy <path>             also copy <path> from the working tree, without
#                             running it (a test helper the tests import).
#   --variant <src>=<dest>    copy <src>, a base-compatible variant of a test
#                             kept outside the repository, to <dest> and run
#                             it. For a test that needs an API <base> lacks.
#   --rust-unit <src>=<file>  add the Rust test module <src> as a child module
#                             of the source file <file> (for example
#                             crates/mooze-core/src/pix/rules.rs) and run it.
#                             Unit tests live in src/, so the fix's own test
#                             module cannot be copied without the fix.
#   --name <pattern>          run only matching tests of the <test> files: a
#                             regular expression for `flutter test --name`, a
#                             substring for cargo.
#   --generated-from <dir>    the working tree that holds the generated Dart
#                             files (default: the repository).
#   --cargo-features <flags>  cargo feature flags (default: --all-features).
#   --target-dir <dir>        cargo's target directory for this run (default:
#                             $CARGO_TARGET_DIR, else one inside the temporary
#                             worktree, built from scratch).
#   --online                  let cargo use the network (default: --offline).
#   --workdir <dir>           where the temporary worktree goes (default:
#                             $TMPDIR, else /tmp).
#   --log <file>              where the full output goes (default: a new file
#                             in the work directory, named at the end).
#   -C <dir>                  the repository (default: the current directory).
#   -h, --help                this text.
#
# <src> paths are absolute or relative to the current directory. Every other
# path is relative to the repository root.
#
# Environment:
#   FLUTTER           the Flutter command (default: "fvm flutter" when fvm is
#                     installed, else "flutter").
#   CARGO_TARGET_DIR  reuse a target directory so dependencies are not
#                     rebuilt. Before every cargo run the worktree's Rust
#                     sources are dated a year ahead, so a test binary built
#                     from another worktree into the same directory is never
#                     reused.
#
# Exit codes:
#   0  the counter-proof holds: every baseline passed on <base>, and every
#      target ran at least one test there and failed
#   1  a target passed on <base>: it does not catch what the fix fixes
#   2  usage error: bad option, unknown commit, missing file
#   3  setup failed: temporary directory, worktree, copy, dependencies
#   4  a baseline failed on <base>, so a failing target proves nothing
#   5  a target did not load or compile on <base>, or ran no test: write a
#      base-compatible variant (--variant, --rust-unit)
#
# Example:
#   tools/counterproof.sh d890e3011 \
#     apps/mobile/test/shared/concurrency/liquid_spend_coordinator_test.dart

set -uo pipefail

DEFAULT_DART_BASELINE=apps/mobile/test/shared/formatters/sats_input_formatter_test.dart

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

die() {
  echo "counterproof: $*" >&2
  exit 2
}

setup_failed() {
  echo "counterproof: $*" >&2
  exit 3
}

REPO=.
BASE=
TARGETS=()
BASELINES=()
COPIES=()
VARIANTS=()
UNITS=()
NAME=
GEN_FROM=
FEATURES=--all-features
OFFLINE=--offline
WORKDIR=${TMPDIR:-/tmp}
LOG=

positional() {
  if [ -z "$BASE" ]; then BASE=$1; else TARGETS+=("$1"); fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    -C | --baseline | --copy | --variant | --rust-unit | --name | --generated-from | --cargo-features | --target-dir | --workdir | --log)
      [ $# -ge 2 ] || die "$1 needs a value"
      case "$1" in
        -C) REPO=$2 ;;
        --target-dir) CARGO_TARGET_DIR=$2 ;;
        --baseline) BASELINES+=("$2") ;;
        --copy) COPIES+=("$2") ;;
        --variant) VARIANTS+=("$2") ;;
        --rust-unit) UNITS+=("$2") ;;
        --name) NAME=$2 ;;
        --generated-from) GEN_FROM=$2 ;;
        --cargo-features) FEATURES=$2 ;;
        --workdir) WORKDIR=$2 ;;
        --log) LOG=$2 ;;
      esac
      shift 2
      ;;
    --online)
      OFFLINE=
      shift
      ;;
    --)
      shift
      while [ $# -gt 0 ]; do
        positional "$1"
        shift
      done
      ;;
    -*) die "unknown option: $1 (see --help)" ;;
    *)
      positional "$1"
      shift
      ;;
  esac
done

# --- Validation (exit 2) -----------------------------------------------------

[ -n "$BASE" ] || die "no base commit (see --help)"
REPO=$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null) || die "not a git repository: $REPO"
BASE_SHA=$(git -C "$REPO" rev-parse --verify --quiet "$BASE^{commit}") || die "unknown commit: $BASE"
GEN_FROM=${GEN_FROM:-$REPO}
[ -d "$GEN_FROM" ] || die "no such directory: $GEN_FROM"
WORKDIR=${WORKDIR%/}

if [ ${#TARGETS[@]} -eq 0 ] && [ ${#VARIANTS[@]} -eq 0 ] && [ ${#UNITS[@]} -eq 0 ]; then
  die "no test to run (see --help)"
fi

# A path relative to the repository root that stays inside it.
check_relative() {
  case "$1" in
    "" | /* | .. | ../* | */.. | */../*) die "$2 must be a path relative to the repository root: '$1'" ;;
  esac
}

# The kind of test file $1 is, by its path: dart or rust.
kind_of() {
  case "$1" in
    *_test.dart) echo dart ;;
    */tests/*.rs | tests/*.rs) echo rust ;;
    *) die "not a Dart test (*_test.dart) or a Rust integration test (<crate>/tests/<name>.rs): $1" ;;
  esac
}

# Absolute path of a <src> argument: absolute, or relative to the current
# directory.
absolute() {
  case "$1" in
    /*) echo "$1" ;;
    *) echo "$PWD/$1" ;;
  esac
}

for t in ${TARGETS[@]+"${TARGETS[@]}"}; do
  check_relative "$t" "a test"
  kind_of "$t" >/dev/null
  [ -f "$REPO/$t" ] || die "no such test in the working tree: $t"
done
for c in ${COPIES[@]+"${COPIES[@]}"}; do
  check_relative "$c" "--copy"
  [ -f "$REPO/$c" ] || die "no such file in the working tree: $c"
done
for v in ${VARIANTS[@]+"${VARIANTS[@]}"}; do
  case "$v" in *=*) ;; *) die "--variant takes <src>=<dest>: $v" ;; esac
  [ -f "$(absolute "${v%%=*}")" ] || die "no such file: ${v%%=*}"
  check_relative "${v#*=}" "a --variant destination"
  kind_of "${v#*=}" >/dev/null
done
for u in ${UNITS[@]+"${UNITS[@]}"}; do
  case "$u" in *=*) ;; *) die "--rust-unit takes <src>=<file>: $u" ;; esac
  [ -f "$(absolute "${u%%=*}")" ] || die "no such file: ${u%%=*}"
  check_relative "${u#*=}" "a --rust-unit source file"
  case "${u#*=}" in */src/*.rs | src/*.rs) ;; *) die "--rust-unit needs a source file under src/: ${u#*=}" ;; esac
done
for b in ${BASELINES[@]+"${BASELINES[@]}"}; do
  check_relative "$b" "--baseline"
  case "$b" in *_test.dart) ;; *) die "--baseline takes a Dart test file: $b" ;; esac
done

# cargo runs from inside the worktree: a relative target directory would
# land there and be rebuilt from scratch.
if [ -n "${CARGO_TARGET_DIR:-}" ]; then
  case "$CARGO_TARGET_DIR" in /*) ;; *) CARGO_TARGET_DIR=$PWD/$CARGO_TARGET_DIR ;; esac
  export CARGO_TARGET_DIR
fi

if [ -n "${FLUTTER:-}" ]; then
  read -r -a FLUTTER_CMD <<<"$FLUTTER"
elif command -v fvm >/dev/null 2>&1; then
  FLUTTER_CMD=(fvm flutter)
else
  FLUTTER_CMD=(flutter)
fi

# --- Worktree (exit 3) -------------------------------------------------------

mkdir -p "$WORKDIR" || setup_failed "cannot create $WORKDIR"
TMPROOT=$(mktemp -d "$WORKDIR/counterproof.XXXXXX") || setup_failed "cannot create a temporary directory in $WORKDIR"
WT=$TMPROOT/wt
WT_ADDED=

cleanup() {
  local rc=$?
  trap - EXIT
  if [ -n "$WT_ADDED" ]; then
    git -C "$REPO" worktree remove --force "$WT" >/dev/null 2>&1 ||
      echo "counterproof: could not remove the worktree $WT; run: git worktree remove --force $WT" >&2
  fi
  rm -rf "$TMPROOT"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [ -z "$LOG" ]; then
  LOG=$(mktemp "$WORKDIR/counterproof-${BASE_SHA:0:9}.XXXXXX") || setup_failed "cannot create a log file in $WORKDIR"
fi
: >"$LOG" || setup_failed "cannot write $LOG"

say() {
  echo "$*"
  echo "$*" >>"$LOG"
}

git -C "$REPO" worktree add --detach "$WT" "$BASE_SHA" >>"$LOG" 2>&1 || setup_failed "git worktree add failed (see $LOG)"
WT_ADDED=1
[ -d "$WT" ] || setup_failed "the worktree $WT is missing"
say "counterproof: base $(git -C "$REPO" log -1 --format='%h %s' "$BASE_SHA")"
say "worktree: $WT"

# Nearest ancestor directory of $2 (relative to $1) that holds the file $3.
owner_dir() {
  local d
  d=$(dirname "$2")
  while [ "$d" != "." ] && [ "$d" != "/" ]; do
    if [ -f "$1/$d/$3" ]; then
      echo "$d"
      return 0
    fi
    d=$(dirname "$d")
  done
  if [ -f "$1/$3" ]; then
    echo "."
    return 0
  fi
  return 1
}

copy_in() {
  mkdir -p "$(dirname "$WT/$2")" && cp "$1" "$WT/$2" || setup_failed "cannot copy $1 to the worktree"
}

# Copies the gitignored generated Dart files of package $1 that <base> lacks.
copy_generated() {
  local f n=0
  while IFS= read -r f; do
    case "$f" in *.dart) ;; *) continue ;; esac
    [ -e "$WT/$f" ] && continue
    copy_in "$GEN_FROM/$f" "$f"
    n=$((n + 1))
  done < <(git -C "$GEN_FROM" ls-files --others --ignored --exclude-standard -- "$1/lib" 2>/dev/null)
  say "$1: $n generated Dart file(s) copied from $GEN_FROM"
}

# Every test file to run: "kind|path".
RUNS=()
for t in ${TARGETS[@]+"${TARGETS[@]}"}; do RUNS+=("$(kind_of "$t")|$t"); done
for v in ${VARIANTS[@]+"${VARIANTS[@]}"}; do RUNS+=("$(kind_of "${v#*=}")|${v#*=}"); done

# Dart packages and crates involved, owners looked up in the working tree.
DART_PKGS=()
CRATES=()
contains() { # $1 value, then the list
  local x=$1 item
  shift
  for item in "$@"; do [ "$item" = "$x" ] && return 0; done
  return 1
}
for r in ${RUNS[@]+"${RUNS[@]}"}; do
  path=${r#*|}
  if [ "${r%%|*}" = dart ]; then
    pkg=$(owner_dir "$REPO" "$path" pubspec.yaml) || pkg=$(owner_dir "$WT" "$path" pubspec.yaml) ||
      die "no Flutter package (pubspec.yaml) holds $path"
    contains "$pkg" ${DART_PKGS[@]+"${DART_PKGS[@]}"} || DART_PKGS+=("$pkg")
  else
    crate=$(owner_dir "$REPO" "$path" Cargo.toml) || crate=$(owner_dir "$WT" "$path" Cargo.toml) ||
      die "no crate (Cargo.toml) holds $path"
    case "$path" in "$crate"/tests/*/* | tests/*/*) die "a Rust test target is a file directly in <crate>/tests/: $path" ;; esac
    contains "$crate" ${CRATES[@]+"${CRATES[@]}"} || CRATES+=("$crate")
  fi
done
for u in ${UNITS[@]+"${UNITS[@]}"}; do
  [ -f "$WT/${u#*=}" ] || die "${u#*=} does not exist on $BASE"
  crate=$(owner_dir "$WT" "${u#*=}" Cargo.toml) || die "no crate (Cargo.toml) holds ${u#*=}"
  contains "$crate" ${CRATES[@]+"${CRATES[@]}"} || CRATES+=("$crate")
done
for b in ${BASELINES[@]+"${BASELINES[@]}"}; do
  pkg=$(owner_dir "$WT" "$b" pubspec.yaml) || pkg=$(owner_dir "$REPO" "$b" pubspec.yaml) ||
    die "no Flutter package (pubspec.yaml) holds $b"
  contains "$pkg" ${DART_PKGS[@]+"${DART_PKGS[@]}"} || DART_PKGS+=("$pkg")
done
if [ ${#BASELINES[@]} -eq 0 ]; then
  for pkg in ${DART_PKGS[@]+"${DART_PKGS[@]}"}; do
    case "$DEFAULT_DART_BASELINE" in
      "$pkg"/test/*) BASELINES+=("$DEFAULT_DART_BASELINE") ;;
      *) die "give --baseline: there is no default baseline test for the package $pkg" ;;
    esac
  done
fi

for pkg in ${DART_PKGS[@]+"${DART_PKGS[@]}"}; do
  copy_generated "$pkg"
  say "$pkg: flutter pub get"
  (cd "$WT/$pkg" && { "${FLUTTER_CMD[@]}" pub get --offline || "${FLUTTER_CMD[@]}" pub get; }) >>"$LOG" 2>&1 ||
    setup_failed "flutter pub get failed in $pkg (see $LOG)"
done

# --- Running tests -----------------------------------------------------------

# Each run sets RESULT (failed, passed, load or empty) and DETAIL.
RESULT=
DETAIL=

log_run() {
  {
    echo
    echo "===== $1"
    echo "$2"
  } >>"$LOG"
}

# Runs the Dart test file $2 (relative to the package $1). $3 is a label; a
# non-empty $4 applies --name.
run_dart() {
  local out rc args=(test --no-pub --reporter expanded)
  if [ -n "$4" ] && [ -n "$NAME" ]; then args+=(--name "$NAME"); fi
  out=$(cd "$WT/$1" && "${FLUTTER_CMD[@]}" "${args[@]}" "$2" 2>&1)
  rc=$?
  log_run "$3" "$out"
  if printf '%s\n' "$out" | grep -qE 'loading .*\[E\]$|Failed to load|Compilation failed'; then
    RESULT=load
  elif printf '%s\n' "$out" | grep -qE '^No tests ran|No tests match'; then
    RESULT=empty
  elif [ "$rc" -eq 0 ]; then
    RESULT=passed
  elif printf '%s\n' "$out" | grep -qE ' \[E\]$'; then
    RESULT=failed
  else
    RESULT=load
  fi
  if [ "$RESULT" = load ]; then
    DETAIL=$(printf '%s\n' "$out" | grep -E 'Error: ' | head -5)
  else
    DETAIL=$(printf '%s\n' "$out" | grep -E ' \[E\]$|^ *(Expected|Actual|Which): ' |
      sed -E 's/^[0-9]+:[0-9]+ \+[0-9]+( ~[0-9]+)?( -[0-9]+)?: //' | head -40)
  fi
}

# Dates every Rust source of the worktree a year ahead (31 December of
# next year), other workspace members included. In a target directory that other
# worktrees share, cargo takes a test binary as up to date when it is newer
# than the sources, also one built from another worktree while this run
# waited for the build lock. Sources from the future are newer than any
# such binary, so cargo always rebuilds them.
touch_sources() {
  find "$WT" -name target -prune -o -name '*.rs' -type f \
    -exec touch -t "$(($(date +%Y) + 1))12312359.59" {} +
}

# Runs `cargo test` in the crate $1 with the arguments after $2 (a label).
run_cargo() {
  local crate=$1 label=$2 out rc line p=0 f=0 a b seen=
  shift 2
  touch_sources
  # $OFFLINE and $FEATURES are word lists on purpose.
  # shellcheck disable=SC2086
  out=$(cd "$WT/$crate" && CARGO_INCREMENTAL=0 cargo test $OFFLINE $FEATURES "$@" 2>&1)
  rc=$?
  log_run "$label" "$out"
  while IFS= read -r line; do
    case "$line" in
      "test result: "*)
        seen=1
        read -r a b <<<"$(printf '%s\n' "$line" | sed -E 's/.* ([0-9]+) passed; ([0-9]+) failed.*/\1 \2/')"
        p=$((p + a))
        f=$((f + b))
        ;;
    esac
  done <<<"$out"
  if [ -z "$seen" ]; then
    RESULT=load
    DETAIL=$(printf '%s\n' "$out" | grep -E '^error' | head -5)
  elif [ $((p + f)) -eq 0 ]; then
    RESULT=empty
    DETAIL=
  elif [ "$rc" -eq 0 ]; then
    RESULT=passed
    DETAIL="$p passed"
  elif [ "$f" -gt 0 ]; then
    RESULT=failed
    DETAIL=$(printf '%s\n' "$out" | grep -E '^test .* \.\.\. FAILED$|panicked at|^ *(left|right): |^assertion' | head -40)
  else
    RESULT=load
    DETAIL=$(printf '%s\n' "$out" | tail -5)
  fi
}

# Baseline of a crate: its lib tests compile on <base> and list at least one.
crate_baseline() {
  local out rc n
  touch_sources
  # shellcheck disable=SC2086
  out=$(cd "$WT/$1" && CARGO_INCREMENTAL=0 cargo test $OFFLINE $FEATURES --lib -- --list 2>&1)
  rc=$?
  log_run "baseline: $1 lib tests (--list)" "$out"
  n=$(printf '%s\n' "$out" | grep -c ': test$')
  if [ "$rc" -eq 0 ] && [ "$n" -gt 0 ]; then
    RESULT=passed
    DETAIL="$n tests listed"
  else
    RESULT=load
    DETAIL=$(printf '%s\n' "$out" | grep -E '^error' | head -5)
  fi
}

indent() {
  [ -n "$1" ] && printf '%s\n' "$1" | sed 's/^/      /'
  return 0
}

baseline_failed=
for b in ${BASELINES[@]+"${BASELINES[@]}"}; do
  if [ ! -f "$WT/$b" ]; then
    say "baseline  $b: not on the base commit"
    baseline_failed=1
    continue
  fi
  pkg=$(owner_dir "$WT" "$b" pubspec.yaml)
  run_dart "$pkg" "${b#"$pkg"/}" "baseline: $b" ""
  say "baseline  $b: $RESULT"
  [ "$RESULT" = passed ] || {
    baseline_failed=1
    indent "$DETAIL" | tee -a "$LOG"
  }
done
for crate in ${CRATES[@]+"${CRATES[@]}"}; do
  crate_baseline "$crate"
  say "baseline  $crate lib tests: ${DETAIL:-$RESULT}"
  [ "$RESULT" = passed ] || baseline_failed=1
done
if [ -n "$baseline_failed" ]; then
  say "verdict: a baseline failed on the base commit; nothing can be concluded (exit 4)"
  say "full output: $LOG"
  exit 4
fi

# Copy and inject only now, so the baselines ran on the untouched base.
for t in ${TARGETS[@]+"${TARGETS[@]}"}; do copy_in "$REPO/$t" "$t"; done
for c in ${COPIES[@]+"${COPIES[@]}"}; do copy_in "$REPO/$c" "$c"; done
for v in ${VARIANTS[@]+"${VARIANTS[@]}"}; do copy_in "$(absolute "${v%%=*}")" "${v#*=}"; done

# Adds $1 as a #[cfg(test)] child module of the source file $2. Sets
# UNIT_CRATE and UNIT_FILTER, the test path prefix of the new module.
inject_unit() {
  local src=$1 file=$2 crate rel stem mod dir modpath
  crate=$(owner_dir "$WT" "$file" Cargo.toml)
  if [ "$crate" = . ]; then rel=${file#src/}; else rel=${file#"$crate"/src/}; fi
  stem=$(basename "$src" .rs | tr -c 'A-Za-z0-9_\n' '_' | tr 'A-Z' 'a-z')
  mod=counterproof_$stem
  case "$(basename "$rel")" in
    mod.rs | lib.rs | main.rs) dir=$(dirname "$WT/$file") ;;
    *) dir=$WT/${file%.rs} ;;
  esac
  modpath=${rel%.rs}
  modpath=${modpath%/mod}
  case "$modpath" in lib | main) modpath= ;; esac
  modpath=$(printf '%s' "$modpath" | sed 's#/#::#g')
  mkdir -p "$dir" && cp "$src" "$dir/$mod.rs" || setup_failed "cannot copy $src to the worktree"
  printf '\n#[cfg(test)]\nmod %s;\n' "$mod" >>"$WT/$file" || setup_failed "cannot edit $file in the worktree"
  UNIT_CRATE=$crate
  UNIT_FILTER=${modpath:+$modpath::}$mod::
}

passed_any=
load_any=
report_target() { # $1 label
  case "$RESULT" in
    failed)
      say "target    $1: FAILED on the base commit, as it should"
      indent "$DETAIL" | tee -a "$LOG"
      ;;
    passed)
      say "target    $1: PASSED on the base commit: it does not catch the defect"
      passed_any=1
      ;;
    empty)
      say "target    $1: ran 0 tests, so it proves nothing"
      load_any=1
      ;;
    load)
      say "target    $1: did not load or compile on the base commit"
      indent "$DETAIL" | tee -a "$LOG"
      load_any=1
      ;;
  esac
}

for r in ${RUNS[@]+"${RUNS[@]}"}; do
  path=${r#*|}
  if [ "${r%%|*}" = dart ]; then
    pkg=$(owner_dir "$WT" "$path" pubspec.yaml)
    run_dart "$pkg" "${path#"$pkg"/}" "target: $path" yes
  else
    crate=$(owner_dir "$WT" "$path" Cargo.toml)
    if [ -n "$NAME" ]; then
      run_cargo "$crate" "target: $path" --test "$(basename "$path" .rs)" -- "$NAME"
    else
      run_cargo "$crate" "target: $path" --test "$(basename "$path" .rs)"
    fi
  fi
  report_target "$path"
done
for u in ${UNITS[@]+"${UNITS[@]}"}; do
  inject_unit "$(absolute "${u%%=*}")" "${u#*=}"
  run_cargo "$UNIT_CRATE" "target: ${u%%=*} in ${u#*=}" --lib -- "$UNIT_FILTER"
  report_target "${u%%=*} (as ${UNIT_FILTER%::})"
done

if [ -n "$passed_any" ]; then
  say "verdict: a target passed on the base commit; the counter-proof does not hold (exit 1)"
  rc=1
elif [ -n "$load_any" ]; then
  say "verdict: a target did not run on the base commit; write a base-compatible variant (exit 5)"
  rc=5
else
  say "verdict: every target failed on the base commit; the counter-proof holds (exit 0)"
  rc=0
fi
say "full output: $LOG"
exit "$rc"
