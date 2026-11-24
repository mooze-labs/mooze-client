#!/usr/bin/env bash
# Checks that every test of the missing-test ledger still exists.
#
# The audit listed 22 tests the app lacked (roadmap section 11.2). The fixes
# added them; tools/test_ledger.json names, for each ledger entry, the files
# and tests that cover it. This gate fails when one of them is gone: a file
# moved or deleted, a test renamed, a test turned off, or an entry that
# still has no test.
#
# Usage: tools/check_test_ledger.sh [options] [<root>]
#
#   <root>           the repository to check (default: this one).
#   --ledger <file>  the ledger (default: <root>/tools/test_ledger.json).
#   --allow-missing  report the entries marked "missing" without failing.
#                    For local runs while their tasks are open; CI does not
#                    pass it.
#   --self-test      checks the gate on planted cases in a throwaway tree,
#                    then renames each test of the real ledger, one at a
#                    time, in a copy, and checks that the gate catches it.
#
# How a test is found:
#   *.dart  a call to test(, testWidgets( or group( whose description is
#           exactly "name" (the text between the quotes, with \' \" \$ \\
#           unescaped; adjacent literals are joined; comments and other
#           calls do not count). With "group", the test must sit inside a
#           group( with that description. A skip: argument other than
#           `false`, on the test or on a group around it, or a file-level
#           @Skip, turns the test off and fails the gate. The file must be a
#           *_test.dart file, or `flutter test` never runs it.
#   *.rs    a `fn name` with a #[test] or #[...::test] attribute, outside
#           comments and strings. #[ignore] fails the gate.
#
# Ledger format: {"entries": [{"id", "scenario", "tasks", "tests": [{"file",
# "name", "group"?, "covers"?}], "missing"?: true, "reason"?}]}. Paths are
# relative to <root>. An entry with "missing": true still has no test for
# the part its "reason" names; the tests it lists are checked all the same.
#
# Exit codes: 0 every test found (or the self-test passed); 1 a test or
# file is gone, or an entry is missing (or the self-test failed); 2 usage
# error or a malformed ledger.

set -uo pipefail

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

die_usage() {
  echo "usage: tools/check_test_ledger.sh [--ledger <file>] [--allow-missing] [--self-test] [<root>]" >&2
  exit 2
}

command -v python3 >/dev/null 2>&1 || {
  echo "test-ledger gate: python3 is required" >&2
  exit 2
}

ROOT=
LEDGER=
ALLOW_MISSING=
SELF_TEST=
while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --ledger)
      [ $# -ge 2 ] || die_usage
      LEDGER=$2
      shift
      ;;
    --allow-missing) ALLOW_MISSING=1 ;;
    --self-test) SELF_TEST=1 ;;
    -*) die_usage ;;
    *)
      [ -z "$ROOT" ] || die_usage
      ROOT=$1
      ;;
  esac
  shift
done

TOOLS=$(cd "$(dirname "$0")" && pwd)
ROOT=${ROOT:-$(dirname "$TOOLS")}
[ -d "$ROOT" ] || {
  echo "test-ledger gate: no such directory: $ROOT" >&2
  exit 2
}
ROOT=$(cd "$ROOT" && pwd)
LEDGER=${LEDGER:-$ROOT/tools/test_ledger.json}

export LEDGER_ROOT=$ROOT LEDGER_FILE=$LEDGER LEDGER_ALLOW_MISSING=$ALLOW_MISSING
export LEDGER_SELF_TEST=$SELF_TEST LEDGER_SCRIPT=$0

python3 -I - <<'PY'
import functools
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.environ["LEDGER_ROOT"]
LEDGER = os.environ["LEDGER_FILE"]
ALLOW_MISSING = bool(os.environ["LEDGER_ALLOW_MISSING"])
SELF_TEST = bool(os.environ["LEDGER_SELF_TEST"])
SCRIPT = os.environ["LEDGER_SCRIPT"]

IDENT = re.compile(r"[A-Za-z_$][A-Za-z0-9_$]*")


# --- Dart ---------------------------------------------------------------

def dart_string(src, i):
    """Reads the string literal at i; returns (text, end offset).

    The text is the source between the quotes, with \\' \\" \\$ \\\\ undone.
    An ${...} interpolation is kept as written, strings inside it included.
    """
    n, raw = len(src), src[i] == "r"
    if raw:
        i += 1
    q = src[i]
    triple = src.startswith(q * 3, i)
    close = q * 3 if triple else q
    i += len(close)
    body = []
    while i < n and not src.startswith(close, i):
        if src[i] == "\\" and not raw and i + 1 < n:
            nxt = src[i + 1]
            body.append(nxt if nxt in "'\"$\\" else "\\" + nxt)
            i += 2
        elif src.startswith("${", i) and not raw:
            depth, j = 0, i
            while j < n:
                if src[j] in "'\"":
                    _, j = dart_string(src, j)
                    continue
                if src[j] == "{":
                    depth += 1
                elif src[j] == "}":
                    depth -= 1
                    if depth == 0:
                        j += 1
                        break
                j += 1
            body.append(src[i:j])
            i = j
        elif src[i] == "\n" and not triple:
            break
        else:
            body.append(src[i])
            i += 1
    return "".join(body), min(n, i + len(close))


def dart_tokens(src):
    """Yields (kind, value, start, end); kind is 'id', 'str' or 'op'.

    Comments are dropped. A string's value is its text between the quotes,
    with the simple escapes undone; an r'' string keeps its text as is.
    """
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if c.isspace():
            i += 1
        elif src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j + 1
        elif src.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if src.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif src.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    i += 1
        elif c in "'\"" or (c == "r" and i + 1 < n and src[i + 1] in "'\""):
            value, end = dart_string(src, i)
            yield ("str", value, i, end)
            i = end
        else:
            m = IDENT.match(src, i)
            if m:
                yield ("id", m.group(), i, m.end())
                i = m.end()
            else:
                yield ("op", c, i, i + 1)
                i += 1


DART_CALLS = ("test", "testWidgets", "group")


@functools.lru_cache(maxsize=64)  # a file is parsed once per content
def dart_calls(src):
    """Every test(/testWidgets(/group( call with a literal description.

    Returns dicts: kind, name, skip (None, or the text of a skip: value other
    than false), span (first and last token index), name_span (offsets of
    the last literal of the description).
    """
    toks = list(dart_tokens(src))
    calls = []
    for k, tok in enumerate(toks):
        if tok[0] != "id" or tok[1] not in DART_CALLS:
            continue
        if k and toks[k - 1][0] == "op" and toks[k - 1][1] == ".":
            continue
        if k + 2 >= len(toks) or toks[k + 1][1] != "(" or toks[k + 2][0] != "str":
            continue
        j, parts = k + 2, []
        while j < len(toks) and toks[j][0] == "str":
            parts.append(toks[j])
            j += 1
        depth, end, skip = 1, None, None
        m = k + 2
        while m + 1 < len(toks):
            m += 1
            t = toks[m]
            if t[0] == "op" and t[1] in "([{":
                depth += 1
            elif t[0] == "op" and t[1] in ")]}":
                depth -= 1
                if depth == 0:
                    end = m
                    break
            elif (depth == 1 and t[0] == "id" and t[1] == "skip"
                  and m + 1 < len(toks) and toks[m + 1][1] == ":"):
                v = m + 2
                value = []
                while v < len(toks) and not (toks[v][0] == "op" and toks[v][1] in ",)"):
                    value.append(toks[v][1])
                    v += 1
                if value != ["false"]:
                    skip = " ".join(value) or "?"
        calls.append({
            "kind": tok[1],
            "name": "".join(p[1] for p in parts),
            "skip": skip,
            "span": (k, end if end is not None else len(toks)),
            "name_span": (parts[-1][2], parts[-1][3]),
        })
    file_skip = any(
        toks[k][1] == "@" and k + 1 < len(toks) and toks[k + 1][1] == "Skip"
        for k in range(len(toks))
    )
    return calls, file_skip


def find_dart(src, name, group):
    """Returns (match or None, problem text)."""
    calls, file_skip = dart_calls(src)
    groups = [c for c in calls if c["kind"] == "group"]
    found = [c for c in calls if c["name"] == name]
    if not found:
        return None, "no test(, testWidgets( or group( named this"
    problems = []
    for c in found:
        around = [g for g in groups
                  if g is not c and g["span"][0] < c["span"][0] <= g["span"][1]]
        if group is not None and not any(g["name"] == group for g in around):
            problems.append('not inside group "%s"' % group)
            continue
        skipped = [x["skip"] for x in [c] + around if x["skip"]]
        if file_skip:
            problems.append("the file is marked @Skip")
        elif skipped:
            problems.append("turned off by skip: %s" % skipped[0])
        else:
            return c, ""
    return None, "; ".join(sorted(set(problems)))


# --- Rust ---------------------------------------------------------------

RUST_RAW_STR = re.compile(r'b?r(#*)"')
RUST_CHAR = re.compile(r"'(\\(x[0-9a-fA-F]{2}|u\{[0-9a-fA-F]+\}|.)|[^\\'])'")
RUST_IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def rust_tokens(src):
    """Yields (kind, value, start, end), comments, strings and chars dropped.

    Lexing starts only at token boundaries (an identifier is read whole), so
    a b"" or r#""# prefix is never the tail of a longer identifier.
    """
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if c.isspace():
            i += 1
        elif src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j + 1
        elif src.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if src.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif src.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    i += 1
        elif c in "br" and RUST_RAW_STR.match(src, i):
            m = RUST_RAW_STR.match(src, i)
            close = '"' + m.group(1)
            j = src.find(close, m.end())
            i = n if j < 0 else j + len(close)
        elif c == '"' or src.startswith('b"', i):
            i += 2 if c == "b" else 1
            while i < n and src[i] != '"':
                i += 2 if src[i] == "\\" else 1
            i += 1
        elif c == "'":
            m = RUST_CHAR.match(src, i)
            i = m.end() if m else i + 1  # a lifetime: skip the quote only
        else:
            m = RUST_IDENT.match(src, i)
            if m:
                yield ("id", m.group(), i, m.end())
                i = m.end()
            else:
                yield ("op", c, i, i + 1)
                i += 1


@functools.lru_cache(maxsize=64)
def rust_token_list(src):
    return list(rust_tokens(src))


FN_PREFIX = {"pub", "async", "unsafe", "const", "extern", "crate", "super", "in", "self"}


def rust_attributes(toks, k):
    """The attributes in front of the fn at token k, as token-value lists."""
    attrs, j = [], k - 1
    while j >= 0:
        t = toks[j]
        if t[0] == "id" and t[1] in FN_PREFIX:
            j -= 1
        elif t[1] == ")" and j >= 2:  # pub(crate) and friends
            depth = 0
            while j >= 0:
                if toks[j][1] == ")":
                    depth += 1
                elif toks[j][1] == "(":
                    depth -= 1
                    if depth == 0:
                        break
                j -= 1
            j -= 1
        elif t[1] == "]":
            depth, end = 0, j
            while j >= 0:
                if toks[j][1] == "]":
                    depth += 1
                elif toks[j][1] == "[":
                    depth -= 1
                    if depth == 0:
                        break
                j -= 1
            if j >= 1 and toks[j - 1][1] == "#":
                attrs.append([x[1] for x in toks[j + 1:end]])
                j -= 2
            else:
                break
        else:
            break
    return attrs


def find_rust(src, name):
    toks = rust_token_list(src)
    problems = []
    for k in range(len(toks) - 1):
        if toks[k][1] != "fn" or toks[k + 1][1] != name:
            continue
        attrs = rust_attributes(toks, k)
        paths = ["".join(a).split("(")[0].split("=")[0] for a in attrs]
        if not any(p == "test" or p.endswith("::test") for p in paths):
            problems.append("fn %s has no #[test] attribute" % name)
        elif any(p == "ignore" for p in paths):
            problems.append("turned off by #[ignore]")
        else:
            return {"name_span": (toks[k + 1][2], toks[k + 1][3])}, ""
    if not problems:
        return None, "no fn named this"
    return None, "; ".join(sorted(set(problems)))


# --- Ledger -------------------------------------------------------------

class LedgerError(Exception):
    pass


ENTRY_KEYS = {"id", "scenario", "tasks", "tests", "missing", "reason", "note"}
TEST_KEYS = {"file", "name", "group", "covers"}


def load_ledger(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        raise LedgerError("cannot read %s: %s" % (path, e))
    entries = data.get("entries") if isinstance(data, dict) else None
    if not isinstance(entries, list) or not entries:
        raise LedgerError("%s: no \"entries\" list" % path)
    seen = set()
    for e in entries:
        if not isinstance(e, dict) or "id" not in e:
            raise LedgerError("an entry has no id: %r" % (e,))
        if e["id"] in seen:
            raise LedgerError("entry %s appears twice" % e["id"])
        seen.add(e["id"])
        extra = set(e) - ENTRY_KEYS
        if extra:
            raise LedgerError("entry %s: unknown keys %s" % (e["id"], sorted(extra)))
        tests = e.get("tests", [])
        if not isinstance(tests, list):
            raise LedgerError("entry %s: \"tests\" is not a list" % e["id"])
        if e.get("missing") not in (None, True, False):
            raise LedgerError("entry %s: \"missing\" must be true or false" % e["id"])
        if e.get("missing") and not e.get("reason"):
            raise LedgerError("entry %s is missing but gives no reason" % e["id"])
        if not tests and not e.get("missing"):
            raise LedgerError("entry %s lists no test and is not marked missing" % e["id"])
        for t in tests:
            if not isinstance(t, dict) or not t.get("file") or not t.get("name"):
                raise LedgerError("entry %s: a test needs \"file\" and \"name\": %r" % (e["id"], t))
            extra = set(t) - TEST_KEYS
            if extra:
                raise LedgerError("entry %s: unknown test keys %s" % (e["id"], sorted(extra)))
            if not t["file"].endswith((".dart", ".rs")):
                raise LedgerError("entry %s: %s is neither Dart nor Rust" % (e["id"], t["file"]))
            if "group" in t and not t["file"].endswith(".dart"):
                raise LedgerError("entry %s: \"group\" is for Dart tests" % e["id"])
    return entries


def locate(root, t):
    """Returns (match or None, problem)."""
    path = os.path.join(root, t["file"])
    if not os.path.isfile(path):
        return None, "file not found"
    if t["file"].endswith(".dart") and not t["file"].endswith("_test.dart"):
        return None, "not a *_test.dart file: flutter test never runs it"
    with open(path, encoding="utf-8", errors="replace") as f:
        src = f.read()
    if t["file"].endswith(".dart"):
        return find_dart(src, t["name"], t.get("group"))
    return find_rust(src, t["name"])


def check(root, ledger_path, allow_missing, out=sys.stdout):
    try:
        entries = load_ledger(ledger_path)
    except LedgerError as e:
        print("test-ledger gate: " + str(e), file=out)
        return 2
    broken, missing, total = [], [], 0
    for e in entries:
        bad = []
        for t in e.get("tests", []):
            total += 1
            match, problem = locate(root, t)
            if match is None:
                bad.append((t, problem))
        if bad:
            broken.append((e, bad))
        if e.get("missing"):
            missing.append(e)
        state = "BROKEN " if bad else ("MISSING" if e.get("missing") else "ok     ")
        print("%s #%-2s %s" % (state, e["id"], e.get("scenario", "")), file=out)
        for t, problem in bad:
            where = t["file"] + ": " + t["name"]
            if t.get("group"):
                where += ' (in group "%s")' % t["group"]
            print("          %s\n            %s" % (where, problem), file=out)
        if e.get("missing"):
            print("          no test yet: " + e["reason"], file=out)
    print("", file=out)
    if broken:
        print("test-ledger gate: %d of %d ledger tests are gone or turned off; "
              "restore them, or update tools/test_ledger.json in the same change "
              "if a test moved" % (sum(len(b) for _, b in broken), total), file=out)
    if missing:
        ids = ", ".join("#%s" % e["id"] for e in missing)
        verb = "reported (--allow-missing)" if allow_missing else "fail the gate"
        print("test-ledger gate: entries without a test yet: %s; they %s" % (ids, verb), file=out)
    if broken or (missing and not allow_missing):
        return 1
    print("test-ledger gate: all %d tests of %d entries found" % (total, len(entries)), file=out)
    return 0


# --- Self-test ------------------------------------------------------------

PLANTED_DART = r'''
// test('only in a comment', () {});
/* group('only in a block comment', () {}); */
void main() {
  print('only in a print');
  harness.test('only in a method call', () {});
  group('money', () {
    test(
      'multi line '
      'name',
      () {},
    );
    test('it\'s escaped \$5', () {});
    test('skipped', () {}, skip: 'flaky');
    test('not skipped', () {}, skip: false);
    test('url // is not a comment', () {});
    test('quotes in ${drain ? 'a "drain"' : 'a send'} // too', () {});
  });
  group('off', () {
    testWidgets('inside a skipped group', (tester) async {});
  }, skip: true);
  testWidgets('outside any group', (tester) async {});
}
'''

PLANTED_SKIPPED_DART = r'''
@Skip('flaky')
library;

void main() {
  test('in a skipped file', () {});
}
'''

PLANTED_RUST = r'''
// #[test] fn only_in_a_comment() {}
/* #[test] fn only_in_a_block_comment() {} */
const S: &str = "#[test] fn only_in_a_string() {} \" #[test] fn after_an_escaped_quote() {}";
const R: &str = r#"a " #[test] fn only_in_a_raw_string() {}"#;
fn helper<'a>(x: &'a str) -> char { 'x' }

#[cfg(test)]
mod tests {
    #[test]
    fn plain() {}

    #[test]
    #[ignore = "slow"]
    fn ignored() {}

    #[tokio::test(flavor = "current_thread")]
    async fn async_one() {}

    #[test]
    #[should_panic(expected = "boom")]
    pub(crate) fn panics() { panic!("boom") }

    fn not_a_test() {}
}
'''

CASES = [
    # (description, file, name, group, expected to be found)
    ("a multi-line description made of two literals", "a_test.dart", "multi line name", None, True),
    ("escaped quote and dollar", "a_test.dart", "it's escaped $5", None, True),
    ("a group by its description", "a_test.dart", "money", None, True),
    ("a test inside its group", "a_test.dart", "multi line name", "money", True),
    ("skip: false keeps the test on", "a_test.dart", "not skipped", None, True),
    ("// inside a string", "a_test.dart", "url // is not a comment", None, True),
    ("strings inside an interpolation", "a_test.dart",
     "quotes in ${drain ? 'a \"drain\"' : 'a send'} // too", None, True),
    ("a testWidgets( call", "a_test.dart", "outside any group", None, True),
    ("a test in the wrong group", "a_test.dart", "outside any group", "money", False),
    ("a renamed test", "a_test.dart", "multi line nam", None, False),
    ("a name only in a // comment", "a_test.dart", "only in a comment", None, False),
    ("a name only in a /* */ comment", "a_test.dart", "only in a block comment", None, False),
    ("a name in a call that is not a test", "a_test.dart", "only in a print", None, False),
    ("a name in a method named test", "a_test.dart", "only in a method call", None, False),
    ("a test turned off by skip:", "a_test.dart", "skipped", None, False),
    ("a test inside a skipped group", "a_test.dart", "inside a skipped group", None, False),
    ("a test in a file marked @Skip", "skipped_test.dart", "in a skipped file", None, False),
    ("a test file flutter test never runs", "a_helper.dart", "multi line name", None, False),
    ("a deleted file", "gone_test.dart", "multi line name", None, False),
    ("a #[test] fn", "a.rs", "plain", None, True),
    ("a #[tokio::test] async fn", "a.rs", "async_one", None, True),
    ("a test with #[should_panic] and pub(crate)", "a.rs", "panics", None, True),
    ("a fn without #[test]", "a.rs", "not_a_test", None, False),
    ("a fn turned off by #[ignore]", "a.rs", "ignored", None, False),
    ("a #[test] fn only in a // comment", "a.rs", "only_in_a_comment", None, False),
    ("a #[test] fn only in a /* */ comment", "a.rs", "only_in_a_block_comment", None, False),
    ("a #[test] fn only in a string", "a.rs", "only_in_a_string", None, False),
    ("a #[test] fn in a string past an escaped quote", "a.rs", "after_an_escaped_quote", None, False),
    ("a #[test] fn only in a raw string", "a.rs", "only_in_a_raw_string", None, False),
    ("a renamed fn", "a.rs", "plai", None, False),
]


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def run_gate(root, ledger, extra=()):
    """Runs the real script, as CI does, and returns (exit code, output)."""
    p = subprocess.run(["bash", SCRIPT, "--ledger", ledger] + list(extra) + [root],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return p.returncode, p.stdout


def self_test():
    failures = 0

    def report(ok, what):
        nonlocal failures
        print(("ok    " if ok else "FAIL  ") + what)
        if not ok:
            failures += 1

    tmp = tempfile.mkdtemp(prefix="ledger-gate.")
    try:
        write(os.path.join(tmp, "t", "a_test.dart"), PLANTED_DART)
        write(os.path.join(tmp, "t", "a_helper.dart"), PLANTED_DART)
        write(os.path.join(tmp, "t", "skipped_test.dart"), PLANTED_SKIPPED_DART)
        write(os.path.join(tmp, "t", "a.rs"), PLANTED_RUST)
        ledger = os.path.join(tmp, "ledger.json")

        for what, file, name, group, found in CASES:
            t = {"file": "t/" + file, "name": name}
            if group:
                t["group"] = group
            write(ledger, json.dumps({"entries": [{"id": 1, "scenario": what, "tests": [t]}]}))
            rc, out = run_gate(tmp, ledger)
            expect = 0 if found else 1
            report(rc == expect, "%s: %s (exit %d)" % ("found" if found else "caught", what, rc))

        ok_test = {"file": "t/a.rs", "name": "plain"}
        write(ledger, json.dumps({"entries": [
            {"id": 1, "scenario": "covered", "tests": [ok_test]},
            {"id": 2, "scenario": "planted", "tests": [], "missing": True,
             "reason": "planted missing entry"},
        ]}))
        rc, out = run_gate(tmp, ledger)
        report(rc == 1 and "MISSING #2" in out and "planted missing entry" in out,
               "caught: an entry marked missing fails the gate and is listed (exit %d)" % rc)
        rc, out = run_gate(tmp, ledger, ["--allow-missing"])
        report(rc == 0 and "#2" in out,
               "--allow-missing lists the missing entry without failing (exit %d)" % rc)

        for what, bad in [
            ("an entry with no test and no missing mark", {"id": 1, "tests": []}),
            ("a missing entry without a reason", {"id": 1, "tests": [], "missing": True}),
            ("a misspelt key", {"id": 1, "tests": [dict(ok_test, nmae="x")]}),
        ]:
            write(ledger, json.dumps({"entries": [bad]}))
            rc, out = run_gate(tmp, ledger)
            report(rc == 2, "refused: %s (exit %d)" % (what, rc))
        write(ledger, "{not json")
        rc, out = run_gate(tmp, ledger)
        report(rc == 2, "refused: a ledger that is not JSON (exit %d)" % rc)

        # The real ledger: copy every file it names, check the copy passes,
        # then rename each test in turn and check the gate names it.
        try:
            entries = load_ledger(LEDGER)
        except LedgerError as e:
            report(False, "the real ledger loads: %s" % e)
            entries = []
        if entries:
            real = os.path.join(tmp, "real")
            tests = [t for e in entries for t in e.get("tests", [])]
            for t in tests:
                src = os.path.join(ROOT, t["file"])
                if os.path.isfile(src):
                    dst = os.path.join(real, t["file"])
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copyfile(src, dst)
            rc, out = run_gate(real, LEDGER, ["--allow-missing"])
            report(rc == 0, "the real ledger passes on a copy of its %d tests (exit %d)" % (len(tests), rc))
            # The first rename goes through the script; the others are
            # checked in process (one file each), which is what the script
            # runs too: the renamed test is gone, its neighbours are not.
            caught, through_script = 0, False
            for t in tests:
                path = os.path.join(real, t["file"])
                with open(path, encoding="utf-8") as f:
                    original = f.read()
                match, _ = locate(real, t)
                if match is None:
                    continue
                a, b = match["name_span"]
                suffix = "_renamed" if t["file"].endswith(".rs") else " (renamed)"
                at = b
                if t["file"].endswith(".dart"):
                    # Before the closing quote, past a triple quote.
                    tail = original[a:b]
                    q = tail[-1]
                    at = b - (3 if tail.endswith(q * 3) and len(tail) >= 6 else 1)
                with open(path, "w", encoding="utf-8") as f:
                    f.write(original[:at] + suffix + original[at:])
                if not through_script:
                    rc, out = run_gate(real, LEDGER, ["--allow-missing"])
                    report(rc == 1 and (t["file"] + ": " + t["name"]) in out,
                           "the script fails on a renamed ledger test and names it (exit %d)" % rc)
                    through_script = True
                gone = locate(real, t)[0] is None
                lost = [o["name"] for o in tests
                        if o["file"] == t["file"] and o["name"] != t["name"]
                        and locate(real, o)[0] is None]
                with open(path, "w", encoding="utf-8") as f:
                    f.write(original)
                if gone and not lost:
                    caught += 1
                else:
                    report(False, "renaming %s: %s %s" % (
                        t["file"], t["name"],
                        "loses its neighbours %s" % lost if gone else "is not caught"))
            report(caught == len(tests),
                   "each of the %d tests of the real ledger, renamed, fails the gate (%d caught)"
                   % (len(tests), caught))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    if failures:
        print("test-ledger gate self-test: %d check(s) failed" % failures)
        return 1
    print("test-ledger gate self-test: every check passed")
    return 0


if SELF_TEST:
    sys.exit(self_test())
sys.exit(check(ROOT, LEDGER, ALLOW_MISSING))
PY
