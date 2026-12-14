"""Scan the lines a merge adds for identifiers that must never enter the repository.

Every commit becomes public (the repository's no-private-data rule), so the coordinator runs this over each
integration range. Private terms (names, host names, the home subnet, device MAC prefixes) live in a
git-ignored file, one regular expression per line, so the scanner itself never holds them:
``<repository root>/.pipeline/private-terms.txt``. Lines starting with ``#`` are comments.

FAIL (exit 1): a private term, or a user profile path. A FAIL line names the file, the line and the term's number in the
terms file, never the matched text or the pattern: this output is copied into reports that reach git history. REVIEW (exit 0, listed): IPv4 and MAC
addresses, because synthetic fixtures use them legitimately; the coordinator reads each one.
Exit 2: environment error (git failed, a bad pattern).
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

USER_PATH = re.compile(
    r"(?i)\b[a-z]:[\\/]+users[\\/]+(?!public\b)[^\\/\s'\"]+"
    r"|/home/[a-z_][\w-]*|/Users/[A-Za-z][\w-]*"  # privacy-allow: detector self-test case
)
MAC = re.compile(r"\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b")
IPV4 = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
# Documentation, loopback and placeholder values that never need review.
QUIET_IPS = re.compile(r"^(127\.|0\.0\.0\.0$|192\.0\.2\.|198\.51\.100\.|203\.0\.113\.)")
QUIET_MACS = {"02:00:00:00:00:00", "00:00:00:00:00:00"}


def _git(root: Path, *args: str) -> str:
    out = subprocess.run(
        ["git", "-C", str(root), *args], capture_output=True, text=True, encoding="utf-8", errors="replace",
        check=False,
    )
    if out.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {out.stderr.strip()}")
    return out.stdout


def _load_terms(root: Path) -> list[tuple[int, re.Pattern[str]]]:
    common = Path(_git(root, "rev-parse", "--path-format=absolute", "--git-common-dir").strip())
    path = common.parent / ".pipeline" / "private-terms.txt"
    if not path.is_file():
        return []
    terms = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        line = line.strip()
        if line and not line.startswith("#"):
            terms.append((number, re.compile(line, re.IGNORECASE)))
    return terms


HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)")


def _parse_added(diff: str) -> list[tuple[str, int, str]]:
    """(path, line number in the new file, text) for every added line of a --unified=0 diff."""
    current = "?"
    number = 0
    lines: list[tuple[str, int, str]] = []
    for raw in diff.splitlines():
        if raw.startswith("+++ "):
            current = raw[6:] if raw.startswith("+++ b/") else raw[4:]
        elif raw.startswith("@@"):
            m = HUNK.match(raw)
            number = int(m.group(1)) if m else 0
        elif raw.startswith("+") and not raw.startswith("+++"):
            lines.append((current, number, raw[1:]))
            number += 1
    return lines


def _added_lines(root: Path, base: str, head: str) -> list[tuple[str, int, str]]:
    return _parse_added(_git(root, "diff", "--no-color", "--unified=0", "--no-renames", f"{base}...{head}"))


def self_test() -> int:
    """The generic patterns, on fixed cases. Placeholders only: no real identifier appears here."""
    cases = [
        (USER_PATH, r"C:\Users\someone\Source\app", True),  # privacy-allow: detector self-test case
        (USER_PATH, r"C:\Users\Public\Documents", False),  # privacy-allow: detector self-test case
        (USER_PATH, "/home/someone/app", True),  # privacy-allow: detector self-test case
        (USER_PATH, "/Users/Someone/app", True),
        (USER_PATH, "%LOCALAPPDATA%/app/logs", False),
        (MAC, "aa:bb:cc:dd:ee:ff", True),  # privacy-allow: detector self-test case
        (MAC, "not a mac", False),
        (IPV4, "10.0.0.7", True),  # privacy-allow: detector self-test case
        (IPV4, "version 1.2.3", False),
    ]
    bad = 0
    for pat, text, want in cases:
        got = bool(pat.search(text))
        if got != want:
            bad += 1
            print(f"FAIL {pat.pattern[:24]!r} on {text!r}: got {got}, want {want}")
    if not QUIET_IPS.match("192.0.2.5") or QUIET_IPS.match("10.0.0.7"):  # privacy-allow: detector self-test case
        bad += 1
        print("FAIL QUIET_IPS")
    sample = chr(10).join(["diff --git a/x.md b/x.md", "+++ b/x.md", "@@ -1,0 +5,2 @@", "+one", "+two", "@@ -9 +20 @@", "-old", "+three"])
    if _parse_added(sample) != [("x.md", 5, "one"), ("x.md", 6, "two"), ("x.md", 20, "three")]:
        bad += 1
        print("FAIL _parse_added line numbers")
    if bad:
        print(f"idscan self-test: {bad} failure(s)")
        return 1
    print("idscan self-test ok")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--base")
    ap.add_argument("--head", default="HEAD")
    ap.add_argument("--repo", default=".")
    args = ap.parse_args(argv)
    if args.self_test:
        return self_test()
    if not args.base:
        ap.error("--base is required")
    root = Path(args.repo).resolve()
    try:
        terms = _load_terms(root)
        added = _added_lines(root, args.base, args.head)
    except (RuntimeError, re.error) as exc:
        print(f"ERROR: {exc}")
        return 2
    fails: list[str] = []
    review: set[str] = set()
    for path, number, text in added:
        for term_no, pat in terms:
            if pat.search(text):
                fails.append(f"{path}:{number}: private term #{term_no} of private-terms.txt (text withheld)")
        if USER_PATH.search(text):
            fails.append(f"{path}:{number}: user profile path (text withheld)")
        for mac in MAC.findall(text):
            if mac.lower() not in QUIET_MACS:
                review.add(f"{path}:{number}: MAC {mac}")
        for ip in IPV4.findall(text):
            if not QUIET_IPS.match(ip):
                review.add(f"{path}:{number}: IPv4 {ip}")
    for f in fails:
        print(f"FAIL {f}")
    for r in sorted(review):
        print(f"REVIEW {r}")
    note = "" if terms else " (no private-terms file: only generic patterns ran)"
    print(f"idscan: {len(added)} added line(s), {len(fails)} fail(s), {len(review)} to review{note}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
