# Context economy on Quest and Unity

Overlay for `app-development:context-economy.md`. Read that first; this file adds only what is Quest-specific.

Section numbers match the general file's, so `§N` means the same section in both; sections with nothing Quest-specific
(1 and 4) are left out. The Quest cost drivers are different from a Gradle project: a Unity Editor log runs to
thousands of lines and prints every compiler error twice, `Library/` holds tens of thousands of generated files, a
logcat stream never ends, and the Meta SDK source is large and under a licence that limits quoting.

**Contents:** [2 · Deny rules for Unity output](#2--deny-rules-for-unity-output) ·
[3 · Filter Editor, Gradle and adb output](#3--filter-editor-gradle-and-adb-output) ·
[3a · Reading Meta package source](#3a--reading-meta-package-source) ·
[5 · Retrofitting](#5--retrofitting-an-existing-project) ·
[6 · Checking that it worked](#6--checking-that-it-worked) ·
[7 · What not to save on](#7--what-not-to-save-on)

Confidence labels: **verified** means it ran on the reference project (a Quest 3 mixed-reality app, 2026-12-12/13).
**UNVERIFIED** means a recommendation no session measured.

---

## 2 · Deny rules for Unity output

Put this in the project's `.claude/settings.json` and commit it. The globs are for a project whose Unity folder is
`unity/`; adjust the prefix.

```json
{
  "permissions": {
    "deny": [
      "Read(**/Temp/**)",
      "Read(**/Obj/**)",
      "Read(**/Logs/**)",
      "Read(**/UserSettings/**)",
      "Read(**/Builds/**)",
      "Read(**/.utmp/**)",
      "Read(**/Library/Artifacts/**)",
      "Read(**/Library/Bee/**)",
      "Read(**/Library/ScriptAssemblies/**)",
      "Read(**/Library/ShaderCache/**)",
      "Read(**/Library/StateCache/**)",
      "Read(**/*.apk)"
    ]
  }
}
```

- **Do not deny `Library/PackageCache/`.** It holds the Meta and Unity package source, which is the authority for
  every SDK claim (§3a). A deny rule cannot be overridden by an allow rule, so denying all of `Library/` removes it for
  good. **Why:** the other `Library/` folders are import and compile caches that nobody needs to read.
- **UNVERIFIED:** the exact folder names under `Library/` vary by Unity version. List `Library/` once with the file
  tools (`Glob unity/Library/*`), deny the large cache folders you see, and leave `PackageCache`.
- **Keep readable:** `Assets/`, `Packages/manifest.json`, `Packages/packages-lock.json`, `ProjectSettings/`, the build
  marker and APK summary that `scripts/unity-build.ps1` prints, and `Logs/` only if the project writes its own
  reports there (the wrapper writes Editor logs outside the repo, so `Logs/` is usually Unity's own).
- **Check for real source under these names first:** `git ls-files | grep -E '(^|/)(Temp|Obj|Logs|Builds)/'` must print
  nothing.
- **Keep Editor logs and pulled headset data outside the repo** (`%LOCALAPPDATA%`), so no glob has to hide them. A
  pulled session folder is private user data: it also stays out of the agent conversation
  (`references/permissions-and-data.md`).
- A shell `cat` or `Get-Content` of a denied path is not stopped by these rules; §3 is the second half.

---

## 3 · Filter Editor, Gradle and adb output

Truncation is not a filter: past about 30 KB the harness keeps only the head, and a Unity or Gradle failure is at the
end. Use wrappers that print what matters and keep the full log in a file.

| Noisy thing | Filter | What it keeps |
|---|---|---|
| Unity batch mode (compile, setup, build, tests) | `scripts/unity-build.ps1` | Verdict line, deduplicated `error CSnnnn` lines with file and line (first ~25, with a count per code), `Script error (...)` lines, licence-missing and editor-lock messages, `Aborting batchmode`, Gradle `What went wrong` block, the build marker, the APK path and size. Prints the full log path. |
| Install and launch | `scripts/install-and-launch.ps1` | One line per gate with its exit code (table in each script header and `scripts/QuestCommon.psm1`), the manifest policy result, the ready or startup-error marker. |
| Preflight | `scripts/quest-preflight.ps1` | One line per check, `PASS`, `FAIL`, `BLOCKED`, `WARN` or `INFO` with the fix, then a `missing=N blocked=N failed=N` summary. |
| logcat | `adb logcat -d -t 200 -s <TAG>:V` (tag filter, line cap) | Only your tag. For a crash add `AndroidRuntime:E DEBUG:E` or `*:E`, never the raw stream. |
| Pulled data check | `scripts/quest-pull.ps1` | Size listing and ledger line, not file contents. |
| EditMode tests | `scripts/unity-build.ps1 -EditMode` | Counts from the NUnit results XML (`total=.. passed=..`), failures as `Class.Method` plus message. |
| Shadow `dotnet test` and Python tests | The general skill's test wrapper pattern | One `PASS n tests` line, failures only. |

**Verified** on the reference project: the wrapper turned a Unity log of several thousand lines into a verdict plus a
few lines of errors, because Unity prints each compiler error twice and floods the log with import and package lines.

Rules that go in the project's `CLAUDE.md`:

- Run Unity only through `scripts/unity-build.ps1`. Never run `Unity.exe` directly and read what it prints.
- **Confirm a build by the marker line and the artifact, not by the exit code.** Unity can exit 0 with a failed compile
  or a build that did not do what was asked. **Why:** an agent that trusts the exit code reports success on a stale APK.
- Fix from the printed errors. For more, grep the saved log with a narrow pattern
  (`Select-String -Path <log> -Pattern 'error CS\d+' -Context 0,1`) or read with an offset and limit. Do not re-run a
  build to see more.
- **Record the log's line count before a bridge or second compile.** `Editor.log` accumulates across compiles in one
  session and older errors cascade into new ones. Read the first error after that line, not the last.
- logcat: always a tag or pid filter and a line cap. A bare `adb logcat` is never acceptable. Clear it with
  `adb logcat -c` and cold-start the app (`am force-stop`, then launch) before capturing a repro, because a plain
  relaunch only resumes.
- `adb shell dumpsys` output is large: pipe it to a narrow `Select-String` for the one field you need
  (`dumpsys package <pkg> | Select-String 'granted=true|versionName'`).
- Scope work: `-Compile` before `-Build`, one EditMode fixture before the whole suite.
- A filter is a guard; **a guard you have never seen fail is not yet a guard.** After changing the wrapper, plant a
  compile error in a throwaway script, run `-Compile`, and confirm the file, line and `CS` code survive. Unity's
  `[Assembly-...]` suffix is stripped and duplicates removed, but the line must remain.
- **Windows encoding:** Unity and adb output can contain non-ASCII; set `[Console]::OutputEncoding` (see
  `references/toolchain-windows.md` §10, **UNVERIFIED**) before parsing, or a filter regex silently misses lines.

---

## 3a · Reading Meta package source

The Meta SDK packages are under the Oculus SDK License. Reading them is the right way to check an API; copying them
into the repo, a doc or a prompt is not. **Why:** the licence is not open source, and a long paste is also the
costliest way to read them.

- **Find the file from `Packages/packages-lock.json`, not by guessing a path.** The installed source is at
  `Library/PackageCache/<package>@<version-or-hash>/` and the lock names the version. For example, the Core SDK is
  `com.meta.xr.sdk.core`; read the version from the lock and list the folder with the file tools:

  ```powershell
  Select-String -Path unity/Packages/packages-lock.json -Pattern '"com.meta.xr.sdk.core"' -Context 0,3
  Get-ChildItem unity/Library/PackageCache -Directory -Filter 'com.meta.xr.sdk.core@*'
  ```

- **Search, then read a line range.** Grep for the symbol across the package, then `Read` with an offset and limit of
  roughly 40 lines. Never read a Meta source file whole. Give a "where is X in the SDK" question to a read-only subagent
  so only its answer returns (`app-development:subagent-delegation.md`).
- **Never paste more than one line of Meta source** into a doc, comment or prompt. Cite it as
  `<package> <file>:<line>`. The convention in code is a trailing comment on each watched API call:
  `// verified: com.meta.xr.sdk.core OVRManager.cs:123` or `// UNVERIFIED <doc url>`. An EditMode audit test can grep
  for calls without either (`references/meta-sdk-gotchas.md`).
- **Meta's `hz-unity-*` skills answer API questions more cheaply than the package source.** Load the one that matches
  (`references/ecosystem.md`) before reading source, and use the source only to confirm a version-specific detail.
- **Do not commit or quote sample code or MRUK fixtures** from Meta's packages or sample repositories unless the
  licence is checked (`references/engine-and-licensing.md`).

---

## 5 · Retrofitting an existing project

Follow the general file's order, with these Unity steps:

1. **Measure.** `wc -c` the files `CLAUDE.md` makes mandatory. Also measure the largest output you actually print: one
   `-Build` run piped through `Measure-Object -Character`.
2. **Tier the read-first list.** Keep the privacy invariants (no headset data in git or in the conversation, the
   manifest policy, the never-uninstall rule) verbatim in `CLAUDE.md`.
3. **Add the deny rules** (§2) after listing `Library/` and running the `git ls-files` check.
4. **Route Unity, adb and install through the wrappers** (§3) and put the rules above in `CLAUDE.md`.
5. **Move Editor logs and pulled data out of the repo** if they are in it, and add them to `.gitignore`.
6. **Check** (§6), then commit `CLAUDE.md` and `.claude/` together.

---

## 6 · Checking that it worked

- **Deny rules:** list `Library/Bee` (or whichever folder you denied) with the file tools and `Library/PackageCache`
  beside it. The first comes back refused or empty, the second must still list packages.
- **Build wrapper:** run `scripts/unity-build.ps1 -Compile`. It prints a verdict and the log path, a few dozen lines at
  most.
- **A failure still reads as a failure:** add `int x = "a";` to a throwaway script under `Assets/`, run `-Compile`,
  confirm the file, line, `CS0029` and message appear once, then remove the script. **UNVERIFIED** on a fresh project:
  the reference project's self-test (`-SelfTest`) checks the parser on canned log text, which covers the regex but not
  a live Editor.
- **Lock and licence paths:** with the Editor open on the project, `-Compile` must report the lock with the human
  step, not a wall of log. With no licence it must report BLOCKED (`references/toolchain-windows.md` §3).
- **logcat:** run the capture command with the tag filter; the result must be your tag's lines only and capped.
- **Read-first:** start a fresh session, ask what it read before answering, and compare with the index.

---

## 7 · What not to save on

- **Privacy invariants and the manifest policy.** A short filter must never hide a forbidden permission, a
  `development=True` build marker, or a failed artifact gate line. Widen the filter if it does.
- **Verification on the headset.** `scripts/install-and-launch.ps1` and the ready marker are the check; shorter output
  from them is the goal, skipping them is not (`references/testing-and-bugs.md` §3).
- **The full Editor log path.** The wrapper always prints it, so a missed cause is a grep, not a rebuild.
- **Checking an SDK claim against the package source** because it costs a read. An invented API in a build that was
  never compiled is far dearer.
- **Reading the manifest of the built APK** (`aapt2 dump permissions` through the wrapper) after any package or Unity
  update. A dropped `horizonos.permission.HEADSET_CAMERA` or an added `INTERNET` costs a headset session to find.
