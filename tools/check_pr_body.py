#!/usr/bin/env python3
"""Checks that a pull request body fills its Counter-proof and Mutations sections.

usage: tools/check_pr_body.py [FILE]

Reads the body from FILE, or from standard input when FILE is "-" or
absent. A section is a Markdown heading ("## Counter-proof", "##
Mutations", at any level) and the text under it, up to the next heading
of the same or a higher level. A section is filled when it holds text
outside HTML comments: the hints of .github/pull_request_template.md are
comments. "Not applicable" or "N/A" counts only with a reason, as in "Not
applicable: docs only".

Exit codes: 0 both sections are filled; 1 a section is missing, empty, or
not applicable without a reason; 2 the body cannot be read.

In GitHub Actions, pass the body through an environment variable, never
inside the script itself, so its text is never run as shell:

  name: Pull request body
  on:
    pull_request:
      types: [opened, edited, reopened, synchronize]
  permissions:
    contents: read
  jobs:
    sections:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v4
        - name: Counter-proof and Mutations sections are filled
          env:
            PR_BODY: ${{ github.event.pull_request.body }}
          run: printf '%s' "$PR_BODY" | python3 tools/check_pr_body.py

Then make that job a required status check of the protected branches, so
a pull request without the sections cannot merge.
"""

import re
import sys

SECTIONS = {"counterproof": "Counter-proof", "mutations": "Mutations"}
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
FENCE = re.compile(r"^\s*(```|~~~)")
NOT_APPLICABLE = re.compile(r"^\s*(n/?a|not applicable)\s*[.:\-–—]?\s*$", re.I)


def key(title):
    k = re.sub(r"[^a-z]", "", title.lower())
    return "mutations" if k == "mutation" else k


def sections(body):
    """Maps each wanted section key to its text (comments removed)."""
    body = body.replace("\r\n", "\n").replace("\r", "\n")
    body = re.sub(r"<!--.*?(-->|\Z)", "", body, flags=re.S)
    found = {}
    current, level, in_fence = None, 0, False
    for line in body.split("\n"):
        if FENCE.match(line):
            in_fence = not in_fence
        heading = None if in_fence else HEADING.match(line)
        if heading:
            depth = len(heading.group(1))
            if current is not None and depth <= level:
                current = None
            k = key(heading.group(2))
            if current is None and k in SECTIONS and k not in found:
                current, level = k, depth
                found[k] = []
                continue
        if current is not None:
            found[current].append(line)
    return {k: "\n".join(v).strip() for k, v in found.items()}


def problems(body):
    found = sections(body)
    out = []
    for k, title in SECTIONS.items():
        if k not in found:
            out.append(f"missing section: ## {title}")
        elif not found[k]:
            out.append(f"empty section: ## {title} (write the result, or 'Not applicable: <reason>')")
        elif NOT_APPLICABLE.match(found[k]):
            out.append(f"## {title} says not applicable without a reason")
    return out


def main(argv):
    if argv and argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    if len(argv) > 1:
        print("usage: tools/check_pr_body.py [FILE]", file=sys.stderr)
        return 2
    path = argv[0] if argv else "-"
    try:
        if path == "-":
            body = sys.stdin.read()
        else:
            with open(path, encoding="utf-8") as f:
                body = f.read()
    except (OSError, UnicodeDecodeError) as e:
        print(f"check_pr_body: cannot read {path}: {e}", file=sys.stderr)
        return 2
    found = problems(body)
    for p in found:
        print(f"check_pr_body: {p}", file=sys.stderr)
    if found:
        print("check_pr_body: see .github/pull_request_template.md", file=sys.stderr)
        return 1
    print("check_pr_body: the Counter-proof and Mutations sections are filled")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
