#!/usr/bin/env bash
# validate-repo.sh - the checks this repo's own house rules imply.
#
# Repo-level validation, NOT part of the shipped skill: build.sh packages only
# skills/<name>/, so nothing here reaches a user's install.
#
# It encodes the checks that would otherwise be run by hand. Runs locally with
# no arguments; CI calls the same script. Pointers into app-development are
# checked against $APP_DEVELOPMENT_SKILL_DIR or a sibling checkout at
# ../app-development-skill (CI fetches the pinned release).

set -uo pipefail
# A failed cd would validate the wrong tree and could report a false pass.
cd "$(dirname "$0")/.." || { echo "cannot cd to repo root" >&2; exit 1; }

SKILL_DIR="skills/quest-app-development"
FAIL=0

ok()   { printf '\033[32mok\033[0m    %s\n' "$*"; }
bad()  { printf '\033[31mFAIL\033[0m  %s\n' "$*"; FAIL=1; }
head_() { printf '\n\033[1m%s\033[0m\n' "$*"; }

# On Windows a bare `python3` is often the Microsoft Store stub: it resolves
# under `command -v` but exits non-zero. Probe that it runs.
PY=""
for c in python3 python py; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import json' >/dev/null 2>&1; then PY="$c"; break; fi
done
if [ -z "$PY" ]; then echo "FAIL  no usable python (tried python3, python, py)"; exit 1; fi

# ---- shell scripts -----------------------------------------------------------
head_ "Shell scripts"
for f in ./*.sh tools/*.sh "$SKILL_DIR"/scripts/*.sh; do
  [ -e "$f" ] || continue
  bash -n "$f" && ok "syntax: $f" || bad "syntax: $f"
done
if command -v shellcheck >/dev/null 2>&1; then
  for f in ./*.sh tools/*.sh "$SKILL_DIR"/scripts/*.sh; do
    [ -e "$f" ] || continue
    shellcheck -S warning "$f" && ok "shellcheck: $f" || bad "shellcheck: $f"
  done
else
  printf '      shellcheck not installed - skipping lint\n'
fi
# A .sh committed from Windows lands as mode 100644, and the release workflow's
# ./build.sh then fails with "Permission denied" (it did, for v0.1.0).
if git rev-parse --git-dir >/dev/null 2>&1; then
  nx=$(git ls-files -s -- '*.sh' | awk '$1 != "100755" {print $4}')
  if [ -n "$nx" ]; then
    for f in $nx; do printf 'FAILED not executable in git (git update-index --chmod=+x %s)\n' "$f"; done
    bad "executable bit"
  else
    ok "every tracked .sh is executable in git"
  fi
fi

# ---- PowerShell scripts ------------------------------------------------------
# Windows PowerShell 5.1 reads a BOM-less .ps1 as the ANSI codepage, not UTF-8.
# An em dash there decodes to a curly quote, which PowerShell treats as a normal
# quote, so a string ends early and the file stops parsing with errors that
# never name the encoding. Keep .ps1/.psm1 pure ASCII. The same rule covers the
# PowerShell templates a project copies in.
head_ "PowerShell scripts"
"$PY" - "$SKILL_DIR" <<'PYPS'
import pathlib, sys
skill = pathlib.Path(sys.argv[1])
files = sorted(set(pathlib.Path(".").glob("*.ps1")) | set(skill.rglob("*.ps1")) | set(skill.rglob("*.psm1")))
bad = 0
for f in files:
    for n, line in enumerate(f.read_bytes().split(b"\n"), 1):
        if any(b > 127 for b in line):
            print(f"FAILED non-ASCII in {f}:{n} (breaks under Windows PowerShell 5.1)"); bad += 1; break
    else:
        print(f"ok    ASCII-only: {f}")
if not files: print("      no PowerShell files yet")
sys.exit(1 if bad else 0)
PYPS
[ $? -eq 0 ] && ok "PowerShell files are ASCII" || bad "non-ASCII PowerShell"

# ---- companion skill ---------------------------------------------------------
head_ "Companion skill"
# This skill is the Quest half of a pair; the general process lives in
# app-development. A plugin that drops the dependency installs, loads, and then
# points at references nobody installed.
"$PY" - <<'PYC'
import json, pathlib, sys
fail = []
pj = json.loads(pathlib.Path(".claude-plugin/plugin.json").read_text(encoding="utf-8"))
mk = json.loads(pathlib.Path(".claude-plugin/marketplace.json").read_text(encoding="utf-8"))
deps = pj.get("dependencies") or []
dep = next((d for d in deps if isinstance(d, dict) and d.get("name") == "app-development"), None)
if not dep: fail.append("plugin.json does not declare the app-development dependency")
elif not dep.get("marketplace"): fail.append("the app-development dependency names no marketplace")
if dep and dep.get("marketplace") not in (mk.get("allowCrossMarketplaceDependenciesOn") or []):
    fail.append("marketplace.json does not allow cross-marketplace dependencies on " + str(dep.get("marketplace")))
mdeps = [d for p in mk.get("plugins", []) for d in (p.get("dependencies") or [])]
if dep and dep not in mdeps:
    fail.append("marketplace.json plugin entry does not carry the same app-development dependency as plugin.json")
if pj.get("name") != "quest-app-development": fail.append("plugin.json name is not quest-app-development")
sk = pathlib.Path("skills/quest-app-development/SKILL.md")
if sk.exists():
    if "invoke the `app-development` skill" not in sk.read_text(encoding="utf-8"):
        fail.append("SKILL.md no longer tells the session to load app-development first")
else:
    fail.append("SKILL.md does not exist yet")
for f in fail: print(f"FAILED {f}")
sys.exit(1 if fail else 0)
PYC
[ $? -eq 0 ] && ok "app-development is declared as a dependency, allowed, and loaded first" || bad "companion skill"

# ---- JSON --------------------------------------------------------------------
head_ "JSON"
for f in .claude-plugin/*.json "$SKILL_DIR"/templates/*.json; do
  [ -e "$f" ] || continue
  "$PY" -c "import json,sys; json.load(open(sys.argv[1], encoding='utf-8'))" "$f" && ok "valid: $f" || bad "invalid: $f"
done

# ---- template config names real methods ---------------------------------------
head_ "Template editor methods"
"$PY" - "$SKILL_DIR" <<'PYM'
import json, pathlib, re, sys
skill = pathlib.Path(sys.argv[1])
cfg = json.loads((skill / "templates/quest-app.json").read_text(encoding="utf-8"))
src = {}
for f in (skill / "templates/unity/Editor").glob("*.cs"):
    t = f.read_text(encoding="utf-8")
    ns = re.search(r"(?m)^namespace\s+([\w.]+)", t)
    for c in re.finditer(r"(?m)^\s*(?:public\s+)?(?:static\s+)?class\s+(\w+)", t):
        body = t[c.end():]
        nxt = re.search(r"(?m)^\s*(?:public\s+)?(?:static\s+)?class\s+\w+", body)
        body = body[:nxt.start()] if nxt else body
        meths = set(re.findall(r"public\s+static\s+void\s+(\w+)\s*\(", body))
        src[(ns.group(1) + "." if ns else "") + c.group(1)] = meths
bad = []
for key in ("setupMethod", "buildMethod", "buildDevMethod"):
    v = cfg.get(key)
    if not v: continue
    cls, _, meth = v.rpartition(".")
    if cls not in src: bad.append(f"{key} = {v}: no class {cls} in templates/unity/Editor/*.cs")
    elif meth not in src[cls]: bad.append(f"{key} = {v}: class {cls} has no public static void {meth}()")
for b in bad: print("FAILED " + b)
sys.exit(1 if bad else 0)
PYM
[ $? -eq 0 ] && ok "setupMethod, buildMethod and buildDevMethod name real template methods" || bad "template editor methods"

# ---- skill metadata ----------------------------------------------------------
head_ "Skill metadata"
"$PY" - "$SKILL_DIR" <<'PY'
import json, pathlib, re, sys
skill = pathlib.Path(sys.argv[1])
fail = []
if not (skill / "SKILL.md").exists():
    print("FAILED SKILL.md is missing"); sys.exit(1)
raw = (skill / "SKILL.md").read_text(encoding="utf-8")
m = re.match(r"\A---\r?\n(.*?)\r?\n---", raw, re.S)
if not m:
    fail.append("SKILL.md has no YAML frontmatter")
else:
    fm = m.group(1)
    name = re.search(r'(?m)^name:\s*"?([^"\r\n]+?)"?\s*$', fm)
    ver = re.search(r'(?m)^version:\s*"?(\d+\.\d+\.\d+)"?\s*$', fm)
    if not name: fail.append("no name: in frontmatter")
    if not ver:  fail.append("no semver version: in frontmatter")
    if name:
        n = name.group(1).strip()
        if len(n) > 64: fail.append(f"name longer than 64 chars: {len(n)}")
        if not re.fullmatch(r"[a-z0-9-]+", n): fail.append(f"name not lowercase/digits/hyphens: {n}")
        if re.search(r"(?i)\b(claude|anthropic)\b", n): fail.append(f"name uses a reserved word: {n}")
        if n != skill.name: fail.append(f"frontmatter name {n!r} != directory {skill.name!r}")
    # Mirrors the build scripts' description walker, so CI fails before the build does.
    desc, in_desc = "", False
    for line in fm.split("\n"):
        d = re.match(r"^description:\s*(.*)$", line)
        if d: in_desc = True; desc += d.group(1); continue
        if in_desc:
            if re.match(r"^\s+\S", line): desc += " " + line.strip()
            else: break
    desc = desc.replace(">", "").strip()
    if not desc: fail.append("description is empty")
    if len(desc) > 1024: fail.append(f"description over 1024 chars: {len(desc)}")
    # Version drift between the places a version is declared.
    pj = pathlib.Path(".claude-plugin/plugin.json")
    if ver and pj.exists():
        pv = json.loads(pj.read_text(encoding="utf-8")).get("version")
        if pv != ver.group(1):
            fail.append(f"version drift: SKILL.md {ver.group(1)} != plugin.json {pv}")
for f in fail: print(f"FAILED {f}")
sys.exit(1 if fail else 0)
PY
[ $? -eq 0 ] && ok "frontmatter, naming and version stamps agree" || bad "skill metadata"

# ---- docs integrity ----------------------------------------------------------
head_ "Docs"
"$PY" - "$SKILL_DIR" <<'PY'
import os, pathlib, re, sys
skill = pathlib.Path(sys.argv[1])
read = lambda f: f.read_text(encoding="utf-8")
# Prose that the pointer rules apply to: SKILL.md, the references and the README.
docs = [d for d in [skill / "SKILL.md", pathlib.Path("README.md")] if d.exists()]
docs += sorted((skill / "references").glob("*.md"))
fail = []

gen = None
for cand in (os.environ.get("APP_DEVELOPMENT_SKILL_DIR"), "../app-development-skill/skills/app-development"):
    if cand and (pathlib.Path(cand) / "SKILL.md").exists():
        gen = pathlib.Path(cand); break

SEC = r"^#{2,3} (?:Phase |Question )?(\d+[a-z]?)(?=[.\s·:])"
FOREIGN = r"(?<![a-z0-9-]:)"   # not preceded by "app-development:"

# Every referenced reference file must exist: a dead pointer is worse than none.
refs = set()
for f in docs:
    refs |= set(re.findall(r"references/([A-Za-z0-9._-]+\.md)", read(f)))
for r in sorted(refs):
    if not (skill / "references" / r).exists():
        fail.append(f"referenced but missing: references/{r}")

# Every "<file>.md §N" must point at a section that exists in this skill.
sections = {}
for f in (skill / "references").glob("*.md"):
    sections[f.name] = set(re.findall(SEC, read(f), re.M))
for f in docs:
    text = read(f)
    for name, have in sections.items():
        for n in re.findall(FOREIGN + re.escape(name) + r"`?\s*§(\d+[a-z]?)", text):
            if n not in have:
                fail.append(f"{f}: {name} §{n} does not exist (has {sorted(have) or 'none'})")

# Unbalanced fences silently swallow the rest of a file when rendered.
for f in docs:
    if ("\n" + read(f)).count("\n```") % 2 != 0:
        fail.append(f"{f}: unbalanced code fences")

# Scripts and templates the docs promise must ship.
promised_scripts = set(); promised_templates = set()
for f in docs:
    t = read(f)
    for s in re.findall(r"(?<![A-Za-z0-9_/-])scripts/([A-Za-z0-9._-]+\.(?:ps1|psm1|sh|json|py|js))", t):
        promised_scripts.add((f, s))
    for s in re.findall(r"(?<![A-Za-z0-9_/-])templates/([A-Za-z0-9._/-]*[A-Za-z0-9_-]\.[A-Za-z0-9]+)", t):
        promised_templates.add((f, s))
for f, s in sorted(promised_scripts, key=str):
    if not (skill / "scripts" / s).exists():
        fail.append(f"{f}: promises scripts/{s}, which does not exist")
for f, s in sorted(promised_templates, key=str):
    if not (skill / "templates" / s).exists():
        fail.append(f"{f}: promises templates/{s}, which does not exist")

# Pointers into the general skill: the file must exist there and so must the section.
cross = 0
if gen is None:
    print("note: app-development not found (set APP_DEVELOPMENT_SKILL_DIR); its pointers were not checked")
else:
    gsec = {f.name: set(re.findall(SEC, read(f), re.M)) for f in (gen / "references").glob("*.md")}
    for f in docs:
        for m in re.finditer(r"app-development:([a-z0-9-]+\.md)`?(?:\s*§(\d+[a-z]?))?", read(f)):
            cross += 1
            name, n = m.group(1), m.group(2)
            if name not in gsec:
                fail.append(f"{f}: app-development:{name} does not exist"); continue
            if n and n not in gsec[name] and n.rstrip("abcdefghijklmnopqrstuvwxyz") not in gsec[name]:
                fail.append(f"{f}: app-development:{name} §{n} does not exist (has {sorted(gsec[name]) or 'none'})")
    # An overlay shares its name with a general file: it must say so, and every
    # numbered section it has must exist in the general file (same numbers).
    for f in sorted((skill / "references").glob("*.md")):
        if f.name not in gsec: continue
        t = read(f)
        if f"Overlay for `app-development:{f.name}`" not in t[:1500]:
            fail.append(f"{f}: shares its name with app-development:{f.name} but does not open with the overlay sentence")
        for n in sorted(set(re.findall(SEC, t, re.M))):
            # A lettered extra (3f) is allowed when its number (3) exists in the general file.
            if n not in gsec[f.name] and n.rstrip("abcdefghijklmnopqrstuvwxyz") not in gsec[f.name]:
                fail.append(f"{f}: overlay section {n} has no counterpart in app-development:{f.name}")

for x in fail: print(f"FAILED {x}")
print(f"checked {len(docs)} docs, {len(refs)} reference links, "
      f"{sum(len(v) for v in sections.values())} sections, {cross} pointers into app-development")
sys.exit(1 if fail else 0)
PY
[ $? -eq 0 ] && ok "cross-references, fences, script and template promises all resolve" || bad "docs integrity"

# ---- privacy -----------------------------------------------------------------
# Nothing project- or person-specific may ship: this skill is generic, and the
# reference app's data is a household's. Fails on IPv4 addresses (except the
# documentation range 192.0.2.x, loopback 127.x and 0.0.0.0), MAC addresses
# (except 02:00:00:00:00:00 and 00:00:00:00:00:00), Windows user paths, Linux
# home paths, and the reference app's code name. Documentation ranges (RFC 5737:
# 192.0.2.x, 198.51.100.x, 203.0.113.x) are allowed. A line that carries
# "privacy-allow:" followed by a reason is exempt from the address and path
# checks (never from the code-name check): use it only for a detector's own
# self-test cases, which must spell what they detect. This file is exempt: it
# has to spell the patterns.
head_ "Privacy"
"$PY" - <<'PYP'
import pathlib, re, sys
skip_dirs = {".git", "node_modules", "Library", "__pycache__"}
skip_files = {"tools/validate-repo.sh"}
textual = {".md", ".json", ".yml", ".yaml", ".ps1", ".psm1", ".sh", ".cs", ".java", ".py", ".js", ".txt", ".xml", ".gradle", ".asmdef", ".gitignore", ".gitattributes", ".template", ""}
ip = re.compile(r"(?<![\d.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\d.]*\d)")
mac = re.compile(r"(?<![0-9A-Fa-f:])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:])")
checks = [
    ("Windows user path", re.compile(r"C:\\{1,2}Users\\", re.I)),
    ("Windows user path", re.compile(r"C:/Users/", re.I)),
    ("Linux home path", re.compile(r"/home/")),
    ("reference app code name", re.compile(r"hsx", re.I)),
]
bad = []; n = 0
for p in sorted(pathlib.Path(".").rglob("*")):
    if not p.is_file() or any(part in skip_dirs for part in p.parts): continue
    rel = p.as_posix().lstrip("./")
    if rel in skip_files or p.suffix.lower() not in textual: continue
    try: text = p.read_text(encoding="utf-8")
    except Exception: continue
    n += 1
    for ln, line in enumerate(text.split("\n"), 1):
        allowed = re.search(r"privacy-allow:\s*\S", line) is not None
        for label, rx in checks:
            if allowed and label != "reference app code name": continue
            if rx.search(line): bad.append(f"{rel}:{ln}: {label}")
        if allowed: continue
        for m in ip.finditer(line):
            o = [int(x) for x in m.groups()]
            if any(x > 255 for x in o): continue
            if o[:3] in ([192, 0, 2], [198, 51, 100], [203, 0, 113]) or o[0] == 127 or o == [0, 0, 0, 0]: continue
            # A four-part assembly or package version is not an address.
            if re.search(r"(?i)version\W{0,3}$", line[:m.start()]): continue
            bad.append(f"{rel}:{ln}: IPv4 address {m.group(0)}")
        for m in mac.finditer(line):
            if m.group(0).lower().replace("-", ":") not in ("02:00:00:00:00:00", "00:00:00:00:00:00"):
                bad.append(f"{rel}:{ln}: MAC address {m.group(0)}")
for b in bad[:60]: print(f"FAILED {b}")
if len(bad) > 60: print(f"FAILED ... and {len(bad) - 60} more")
print(f"scanned {n} text files")
sys.exit(1 if bad else 0)
PYP
[ $? -eq 0 ] && ok "no addresses, personal paths or project identifiers" || bad "privacy"

printf '\n'
if [ "$FAIL" -eq 0 ]; then printf '\033[32mPASS\033[0m  repo validation clean.\n'
else printf '\033[31mFAIL\033[0m  repo validation failed.\n'; fi
exit "$FAIL"
