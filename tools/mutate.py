#!/usr/bin/env python3
"""Mutation runs: break a guard on purpose and check that a test fails.

usage: tools/mutate.py [options] PLAN.json

Each mutant of the plan replaces one piece of code with another in a
temporary worktree of a commit, runs the tests named for it, and puts the
code back. A mutant is killed when a test fails. A mutant that survives
means a missing test, or a change that does not alter behaviour (say why
in its "note").

The plan is a JSON list. Every entry has "name", "file", "old" and "new",
and names its tests one of two ways:

  {"name": "an abandoned waiter still runs",
   "file": "apps/mobile/lib/shared/concurrency/liquid_spend_coordinator.dart",
   "old": "if (state == _WaiterState.abandoned) throw const _Abandoned();",
   "new": "",
   "tests": ["apps/mobile/test/shared/concurrency/liquid_spend_coordinator_test.dart"]}

  {"name": "the subtract-fee flag is accepted",
   "file": "crates/mooze-core/src/wallet/bitcoin.rs",
   "old": "    if request.subtract_fee_from_amount {", "new": "    if false {",
   "filter": "subtracts_its_fee"}

"tests" lists Dart test files, run with `flutter test` in their package.
"filter" is a cargo test filter, run in the crate that holds "file" (or
"crate"), with "cargo_args" (default ["--lib"]; for example ["--test",
"name"]). "old" must appear exactly once in "file", or give "occurrence"
(1 for the first). An optional "note" goes to the report. Paths are
relative to the repository root, or to --prefix.

Options:
  -C DIR                 the repository (default: the current directory)
  --commit REV           the commit to mutate (default: HEAD). Commit
                         first: the working tree is never touched.
  --prefix DIR           plan paths are relative to DIR (for example
                         apps/mobile for an older Dart plan)
  --workdir DIR          where the temporary worktree goes (default: the
                         system temporary directory)
  --generated-from DIR   the working tree that holds the gitignored
                         generated Dart files (default: the repository)
  --report FILE          also write the results as a Markdown table, for
                         the "Mutations" section of the pull request
  --timeout SECONDS      a run that takes longer is stopped and counts as
                         killed (default: 1800)
  --cargo-features FLAGS cargo feature flags (default: --all-features)
  --target-dir DIR       cargo's target directory for this run (default:
                         $CARGO_TARGET_DIR, else one inside the temporary
                         worktree, built from scratch)
  --online               let cargo use the network (default: --offline)

Environment: FLUTTER (default "fvm flutter" when fvm is installed, else
"flutter"); CARGO_TARGET_DIR to reuse built dependencies. Before every
cargo run the worktree's Rust sources are dated a year ahead, so a test
binary built from another worktree into the same directory is never
reused.

A run that executes 0 tests proves nothing: it is reported as NO TESTS,
never as killed or survived.

Exit codes:
  0  every mutant was killed
  1  a mutant survived
  2  usage or plan error (bad JSON, missing field, "old" not found or
     ambiguous, unknown commit)
  3  setup failed: worktree, dependencies, or the tests fail or run nothing
     before any mutation
  4  no mutant survived, but one did not compile: it proves nothing,
     rewrite it
  5  a mutant's run executed 0 tests (a filter that matches nothing, or a
     stale test binary): no result of this run can be trusted
"""

import argparse
import json
import os
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time

EXIT_KILLED, EXIT_SURVIVED, EXIT_USAGE, EXIT_SETUP, EXIT_INVALID_MUTANT, EXIT_NO_TESTS = 0, 1, 2, 3, 4, 5


class Usage(Exception):
    pass


class Setup(Exception):
    pass


def run(cmd, cwd, env=None, timeout=None):
    """Runs cmd; returns (exit code or None on timeout, output)."""
    # Its own session, so a timeout stops the whole tree (flutter and cargo
    # start more processes). Ctrl-C does not reach that session: stop it too.
    proc = subprocess.Popen(
        cmd, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, start_new_session=True)
    try:
        out, _ = proc.communicate(timeout=timeout)
        return proc.returncode, out
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        out, _ = proc.communicate()
        return None, out
    except BaseException:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.wait()
        raise


def git(repo, *args):
    rc, out = run(["git", "-C", repo, *args], cwd=repo)
    return rc, out.strip()


def flutter_cmd():
    if os.environ.get("FLUTTER"):
        return shlex.split(os.environ["FLUTTER"])
    return ["fvm", "flutter"] if shutil.which("fvm") else ["flutter"]


def owner(root, path, marker):
    """Nearest ancestor of path (relative to root) holding marker."""
    d = os.path.dirname(path)
    while True:
        if os.path.isfile(os.path.join(root, d, marker)):
            return d or "."
        if not d:
            return None
        d = os.path.dirname(d)


def relative(path, prefix, what):
    if not isinstance(path, str) or not path or os.path.isabs(path):
        raise Usage(f"{what} must be a relative path: {path!r}")
    full = os.path.normpath(os.path.join(prefix, path))
    if full == ".." or full.startswith("../"):
        raise Usage(f"{what} leaves the repository: {path!r}")
    return full


def load_plan(path, prefix):
    try:
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
    except (OSError, ValueError) as e:
        raise Usage(f"cannot read the plan {path}: {e}")
    if not isinstance(plan, list) or not plan:
        raise Usage("the plan must be a non-empty JSON list")
    names = set()
    for i, m in enumerate(plan, 1):
        where = f"entry {i}"
        if not isinstance(m, dict):
            raise Usage(f"{where} is not an object")
        for key in ("name", "file", "old", "new"):
            if not isinstance(m.get(key), str):
                raise Usage(f"{where}: '{key}' must be a string")
        where = f"entry {i} ({m['name']})"
        if not m["old"]:
            raise Usage(f"{where}: 'old' is empty")
        if m["old"] == m["new"]:
            raise Usage(f"{where}: 'new' equals 'old'")
        if m["name"] in names:
            raise Usage(f"{where}: the name appears twice")
        names.add(m["name"])
        m["file"] = relative(m["file"], prefix, f"{where}: 'file'")
        if ("tests" in m) == ("filter" in m):
            raise Usage(f"{where}: give either 'tests' (Dart) or 'filter' (cargo)")
        if "tests" in m:
            if not isinstance(m["tests"], list) or not m["tests"]:
                raise Usage(f"{where}: 'tests' must be a non-empty list")
            m["tests"] = [relative(t, prefix, f"{where}: a test") for t in m["tests"]]
            m["kind"] = "dart"
        else:
            if not isinstance(m["filter"], str):
                raise Usage(f"{where}: 'filter' must be a string")
            args = m.get("cargo_args", ["--lib"])
            if not isinstance(args, list) or not all(isinstance(a, str) for a in args):
                raise Usage(f"{where}: 'cargo_args' must be a list of strings")
            m["cargo_args"] = args
            if "crate" in m:
                m["crate"] = relative(m["crate"], prefix, f"{where}: 'crate'")
            m["kind"] = "rust"
        occ = m.get("occurrence")
        if occ is not None and (not isinstance(occ, int) or isinstance(occ, bool) or occ < 1):
            raise Usage(f"{where}: 'occurrence' must be a positive integer")
    return plan


def check_against(plan, wt):
    """Every file, test and crate exists, and every 'old' is found."""
    problems = []
    for m in plan:
        path = os.path.join(wt, m["file"])
        if not os.path.isfile(path):
            problems.append(f"{m['name']}: no such file at the commit: {m['file']}")
            continue
        with open(path, encoding="utf-8", newline="") as f:
            count = f.read().count(m["old"])
        occ = m.get("occurrence")
        if count == 0:
            problems.append(f"{m['name']}: 'old' is not in {m['file']}")
        elif occ is None and count > 1:
            problems.append(f"{m['name']}: 'old' appears {count} times in {m['file']}; set 'occurrence'")
        elif occ is not None and occ > count:
            problems.append(f"{m['name']}: 'old' appears {count} times, not {occ}")
        if m["kind"] == "dart":
            for t in m["tests"]:
                if not os.path.isfile(os.path.join(wt, t)):
                    problems.append(f"{m['name']}: no such test at the commit: {t}")
                elif owner(wt, t, "pubspec.yaml") is None:
                    problems.append(f"{m['name']}: no Flutter package holds {t}")
        else:
            crate = m.get("crate") or owner(wt, m["file"], "Cargo.toml")
            if crate is None or not os.path.isfile(os.path.join(wt, crate, "Cargo.toml")):
                problems.append(f"{m['name']}: no crate for {m['file']}")
            m["crate"] = crate
    if problems:
        raise Usage("the plan does not match the commit:\n  " + "\n  ".join(problems))


def replace_nth(text, old, new, n):
    start = -1
    for _ in range(n):
        start = text.find(old, start + 1)
    return text[:start] + new + text[start + len(old):]


class Runner:
    def __init__(self, wt, args, log):
        self.wt = wt
        self.args = args
        self.log = log
        self.flutter = flutter_cmd()
        self.env = dict(os.environ, CARGO_INCREMENTAL="0")
        if args.target_dir:
            self.env["CARGO_TARGET_DIR"] = args.target_dir
        # cargo runs from inside the worktree: a relative target directory
        # would land there and be rebuilt from scratch.
        if self.env.get("CARGO_TARGET_DIR"):
            self.env["CARGO_TARGET_DIR"] = os.path.abspath(self.env["CARGO_TARGET_DIR"])

    def record(self, label, out):
        self.log.write(f"\n===== {label}\n{out}\n")
        self.log.flush()

    def dart(self, tests, label):
        """Runs Dart tests grouped by package. Returns (result, failing)."""
        by_pkg = {}
        for t in tests:
            pkg = owner(self.wt, t, "pubspec.yaml")
            by_pkg.setdefault(pkg, []).append(os.path.relpath(t, pkg))
        failing, results = [], []
        for pkg, files in sorted(by_pkg.items()):
            cmd = self.flutter + ["test", "--no-pub", "--reporter", "expanded", *files]
            rc, out = run(cmd, os.path.join(self.wt, pkg), timeout=self.args.timeout)
            self.record(f"{label}: flutter test {' '.join(files)}", out)
            lines = out.splitlines()
            if rc is None:
                results.append("timeout")
            elif any(("loading " in l and l.rstrip().endswith("[E]")) or "Failed to load" in l for l in lines):
                results.append("compile")
                failing += [l.strip() for l in lines if "Error: " in l][:3]
            elif any(l.startswith("No tests ran") or "No tests match" in l for l in lines):
                results.append("empty")
            elif rc == 0:
                results.append("passed")
            else:
                results.append("failed")
                for l in lines:
                    if l.rstrip().endswith("[E]"):
                        name = l.split(": ", 1)[-1].rstrip()[:-3].strip()
                        name = name.split(".dart: ", 1)[-1]
                        if name not in failing:
                            failing.append(name)
        return merge(results), failing

    def cargo(self, crate, cargo_args, filters, label):
        crate_dir = os.path.join(self.wt, crate)
        touch_sources(self.wt)
        cmd = ["cargo", "test", *(["--offline"] if not self.args.online else []),
               *shlex.split(self.args.cargo_features), *cargo_args, "--", *filters]
        rc, out = run(cmd, crate_dir, env=self.env, timeout=self.args.timeout)
        self.record(f"{label}: {' '.join(cmd)} (in {crate})", out)
        if rc is None:
            return "timeout", []
        lines = out.splitlines()
        totals = [l for l in lines if l.startswith("test result: ")]
        if not totals:
            return "compile", [l for l in lines if l.startswith("error")][:3]
        ran = 0
        for l in totals:
            words = l.replace(";", "").split()
            ran += int(words[words.index("passed") - 1]) + int(words[words.index("failed") - 1])
        if ran == 0:
            return "empty", []
        failing = [l.split()[1] for l in lines if l.startswith("test ") and l.endswith("FAILED")]
        if rc == 0:
            return "passed", []
        return ("failed", failing) if failing else ("compile", lines[-3:])

    def tests_of(self, m, label):
        if m["kind"] == "dart":
            return self.dart(m["tests"], label)
        return self.cargo(m["crate"], m["cargo_args"], [m["filter"]], label)


def merge(results):
    """One result for the runs of several packages: a failing test wins."""
    for r in ("failed", "timeout", "compile", "empty"):
        if r in results:
            return r
    return "passed"


def touch_sources(wt):
    """Dates every Rust source of the worktree a year ahead.

    In a target directory that other worktrees share, cargo takes a test
    binary as up to date when it is newer than the sources, also one built
    from another worktree while this run waited for the build lock.
    Sources from the future are newer than any such binary. Path
    dependencies count too: a mutant can sit in one.
    """
    future = time.time() + 365 * 86400
    for root, dirs, files in os.walk(wt):
        dirs[:] = [d for d in dirs if d not in ("target", ".git")]
        for f in files:
            if f.endswith(".rs"):
                os.utime(os.path.join(root, f), (future, future))


def copy_generated(gen_from, wt, pkg):
    rc, out = git(gen_from, "ls-files", "--others", "--ignored", "--exclude-standard", "--",
                  os.path.join(pkg, "lib"))
    if rc != 0:
        raise Setup(f"cannot list generated files in {gen_from}: {out}")
    n = 0
    for f in out.splitlines():
        if f.endswith(".dart") and not os.path.exists(os.path.join(wt, f)):
            os.makedirs(os.path.dirname(os.path.join(wt, f)), exist_ok=True)
            shutil.copyfile(os.path.join(gen_from, f), os.path.join(wt, f))
            n += 1
    return n


VERDICT = {"failed": "KILLED", "timeout": "TIMEOUT", "passed": "SURVIVED",
           "compile": "COMPILE", "empty": "NO TESTS"}


def cell(text):
    return text.replace("|", "\\|").replace("\n", " ")


def report(path, commit, rows, killed):
    with open(path, "w", encoding="utf-8") as f:
        f.write(f"Mutations on `{commit}`: {killed}/{len(rows)} killed.\n\n")
        f.write("| # | Mutation | File | Result | Failing tests or note |\n|---|---|---|---|---|\n")
        for i, (m, result, failing) in enumerate(rows, 1):
            verdict = VERDICT[result].lower()
            if result not in ("failed", "timeout"):
                verdict = f"**{verdict}**"
            detail = ", ".join(f"`{t}`" for t in failing[:4]) if result == "failed" else ""
            if m.get("note"):
                detail = (detail + "; " if detail else "") + m["note"]
            f.write(f"| {i} | {cell(m['name'])} | `{m['file']}` | {verdict} | {cell(detail)} |\n")


def main(argv):
    # The module docstring is the help: argparse only parses. Its own errors
    # exit with 2, the usage error code.
    p = argparse.ArgumentParser(prog="tools/mutate.py", usage="tools/mutate.py [options] PLAN.json", add_help=False)
    p.add_argument("plan", nargs="?")
    p.add_argument("-h", "--help", action="store_true")
    p.add_argument("-C", dest="repo", default=".")
    p.add_argument("--commit", default="HEAD")
    p.add_argument("--prefix", default="")
    p.add_argument("--workdir")
    p.add_argument("--generated-from")
    p.add_argument("--report")
    p.add_argument("--timeout", type=int, default=1800)
    p.add_argument("--cargo-features", default="--all-features")
    p.add_argument("--target-dir")
    p.add_argument("--online", action="store_true")
    args = p.parse_args(argv)
    if args.help:
        print(__doc__)
        return EXIT_KILLED
    if not args.plan:
        raise Usage("no plan given (see --help)")

    if not os.path.isdir(args.repo):
        raise Usage(f"no such directory: {args.repo}")
    rc, repo = git(args.repo, "rev-parse", "--show-toplevel")
    if rc != 0:
        raise Usage(f"not a git repository: {args.repo}")
    rc, commit = git(repo, "rev-parse", "--verify", "--quiet", f"{args.commit}^{{commit}}")
    if rc != 0:
        raise Usage(f"unknown commit: {args.commit}")
    prefix = os.path.normpath(args.prefix) if args.prefix else ""
    plan = load_plan(args.plan, prefix)
    gen_from = args.generated_from or repo

    workdir = args.workdir or tempfile.gettempdir()
    os.makedirs(workdir, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="mutate.", dir=workdir)
    wt = os.path.join(tmp, "wt")
    log_path = os.path.join(workdir, f"mutate-{commit[:9]}-{os.path.basename(tmp)}.log")
    added = False
    # SIGTERM ends the run like Ctrl-C, so the worktree is still removed.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        with open(log_path, "w", encoding="utf-8") as log:
            rc, out = git(repo, "worktree", "add", "--detach", wt, commit)
            if rc != 0:
                raise Setup(f"git worktree add failed: {out}")
            added = True
            check_against(plan, wt)
            runner = Runner(wt, args, log)
            short = commit[:9]
            print(f"mutate: {len(plan)} mutant(s) on {short}; log: {log_path}", flush=True)

            pkgs = sorted({owner(wt, t, "pubspec.yaml") for m in plan if m["kind"] == "dart" for t in m["tests"]})
            for pkg in pkgs:
                n = copy_generated(gen_from, wt, pkg)
                print(f"{pkg}: {n} generated Dart file(s) copied; flutter pub get", flush=True)
                pkg_dir = os.path.join(wt, pkg)
                rc, out = run(runner.flutter + ["pub", "get", "--offline"], pkg_dir)
                if rc != 0:
                    rc, out = run(runner.flutter + ["pub", "get"], pkg_dir)
                runner.record(f"{pkg}: flutter pub get", out)
                if rc != 0:
                    raise Setup(f"flutter pub get failed in {pkg} (see {log_path})")

            # Before any mutation, every test of the plan must pass and run.
            dart_tests = sorted({t for m in plan if m["kind"] == "dart" for t in m["tests"]})
            groups = {}
            for m in plan:
                if m["kind"] == "rust":
                    groups.setdefault((m["crate"], tuple(m["cargo_args"])), set()).add(m["filter"])
            checks = []
            if dart_tests:
                checks.append(("Dart tests", lambda: runner.dart(dart_tests, "unmutated")))
            for (crate, cargo_args), filters in sorted(groups.items()):
                checks.append((f"{crate} {' '.join(cargo_args)} [{', '.join(sorted(filters))}]",
                               lambda c=crate, a=cargo_args, f=filters: runner.cargo(c, list(a), sorted(f), "unmutated")))
            for label, check in checks:
                result, failing = check()
                print(f"unmutated  {label}: {result}", flush=True)
                if result != "passed":
                    raise Setup(f"the tests do not pass before any mutation ({result}: {failing[:4]}); see {log_path}")

            rows = []
            for m in plan:
                path = os.path.join(wt, m["file"])
                with open(path, encoding="utf-8", newline="") as f:
                    src = f.read()
                try:
                    with open(path, "w", encoding="utf-8", newline="") as f:
                        f.write(replace_nth(src, m["old"], m["new"], m.get("occurrence", 1)))
                    result, failing = runner.tests_of(m, f"mutant: {m['name']}")
                finally:
                    with open(path, "w", encoding="utf-8", newline="") as f:
                        f.write(src)
                rows.append((m, result, failing))
                print(f"{VERDICT[result]:<9}{m['name']}: {failing[:3]}", flush=True)

            killed = sum(r in ("failed", "timeout") for _, r, _ in rows)
            print(f"{killed}/{len(rows)} killed", flush=True)
            if args.report:
                report(args.report, short, rows, killed)
                print(f"report: {args.report}", flush=True)
            for m, r, _ in rows:
                if r == "passed":
                    print(f"survivor: {m['name']} ({m['file']}){': ' + m['note'] if m.get('note') else ''}")
            for m, r, _ in rows:
                if r == "empty":
                    print(f"no tests ran: {m['name']}; no result of this run can be trusted")
            if any(r == "empty" for _, r, _ in rows):
                return EXIT_NO_TESTS
            if any(r == "passed" for _, r, _ in rows):
                return EXIT_SURVIVED
            if killed < len(rows):
                return EXIT_INVALID_MUTANT
            return EXIT_KILLED
    finally:
        if added:
            rc, out = git(repo, "worktree", "remove", "--force", wt)
            if rc != 0:
                print(f"mutate: could not remove the worktree {wt}: {out}", file=sys.stderr)
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Usage as e:
        print(f"mutate: {e}", file=sys.stderr)
        sys.exit(EXIT_USAGE)
    except Setup as e:
        print(f"mutate: {e}", file=sys.stderr)
        sys.exit(EXIT_SETUP)
    except KeyboardInterrupt:
        sys.exit(130)
