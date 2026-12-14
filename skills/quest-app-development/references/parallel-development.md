# Parallel Development on Quest: what the coordinator and workers add

Overlay for `app-development:parallel-development.md`. Read that first; this file adds only what is Quest-specific. Section numbers match the general file, so `§N` names the same topic in both. Sections with nothing Quest-specific (7 batching, 8 reporting, 9 headless sign-ins, 10 board, 11 remote control) are left out. The Quest parts come down to three single-owner resources: **one Unity editor per project, one headset, one APK build**. Workers get none of them.

The reference implementation is PowerShell on Windows. Its scripts are generalised in `templates/pipeline/` (`work.ps1`, `coord.ps1`, `Pipeline.psm1`, `integration-suite.ps1`, `idscan.py`, `integrate.md`, `README.md`).

**Confidence.** The pipeline and its traps are **build-verified** on one app: rehearsed in a throwaway clone and exercised by self-tests. The Unity-specific rules (§3, §5) follow from Unity's single-instance lock and from worktrees having no `Library/`; the lock detection is build-verified. No pipeline run in the reference app has put a headset in the loop yet.

**Contents**

1. [When to use it](#1--when-to-use-it-and-when-not)
2. [The roles](#2--the-roles)
3. [Feature Worker rules](#3--feature-worker-rules)
4. [The coordinator runbook](#4--the-coordinator-runbook)
5. [The change-aware suite](#5--the-change-aware-integration-suite)
6. [The watcher](#6--the-watcher)
12. [Setting it up](#12--setting-it-up-in-order)
13. [Traps](#13--traps)

---

## 1 · When to use it, and when not

Where the general file says "test device", on Quest it is **the headset, owned by one person at a time** and usually in another room. Add to the "when not" list:

- **The work is one sensor or one device behaviour.** Three workers cannot each try the depth stream on one headset. Run it as a single session with a wearer sitting (`references/testing-and-bugs.md` §3), then parallelise the code around it.
- **The project has no domain layer that compiles outside Unity.** Workers then have nothing they may run. Do the shadow-project split first (`references/testing-and-bugs.md` §3d); until it exists, parallel work only produces unverified diffs.
- **The Unity project is not yet buildable from a clean clone.** A cold `Library/` import takes a long time; prove one clean build before any worker starts.

In the cost table: a release is a **candidate only**. The pipeline covers shadow tests, compile, EditMode and an APK build with its manifest and dex checks. Installing on a headset and every wearer-dependent scenario stay with the owner and the coordinator.

## 2 · The roles

| Role | Quest-specific boundary |
|---|---|
| **Feature Worker** | Own worktree. Never opens Unity, never runs `adb`, an install script, an APK build or anything on the headset. Runs only the fast non-engine checks below |
| **Release Coordinator** | The session in the repository root. The only one that runs Unity (compile, EditMode, APK build), the only one that runs `scripts/install-and-launch.ps1`, the only one that talks to the headset |
| **Owner** | Puts the headset on, accepts dialogs, runs Space Setup, approves anything that changes device state |

**Why:** Unity allows one editor per project and refuses a second instance on the same folder; each worktree would also need its own multi-gigabyte `Library/`; and the headset belongs to one human at a time.

## 3 · Feature Worker rules

Add to the worker rules in `CLAUDE.md` (workers read them from committed trunk, §13):

- **Never run Unity, the APK build, `adb`, the install scripts or any headset command.** Say it as the first worker rule. **Why:** without it a worker starts a batchmode build, which either fails on the lock or fights the coordinator for the editor.
- **Fast checks only, and name them:** linters, `pytest` for a PC companion, the shadow `dotnet test` project, the `-SelfTest` runs of the scripts. Give each worker a private build directory for the shadow tests (`dotnet test <project> --artifacts-path <private dir per worker>`) so two workers do not collide on `bin/obj`. Keep that directory **inside the repository** and git-ignored (for example `.pipeline/art/<worker>`). **Why:** tests that find the repository by walking up from the test binary's folder (doc-contract tests that read the contract docs, for example) fail when the binaries are built outside it, and the failure looks like a real contract break. Build-verified 2026-12-13 on the reference project: 10 doc-contract tests failed from a scratch directory and passed from an in-repo one.
- **Put logic where a worker can test it.** New game or capture logic goes in the no-UnityEngine domain assembly, not in a MonoBehaviour. **Why:** the worker cannot open the editor; logic outside the domain layer reaches the coordinator untested.
- **Every new file under `Assets/` carries its `.meta`,** including `Plugins/Android/*.java`. A worker cannot see that Unity would have generated one. **Why:** a missing `.meta` produces a different GUID on the coordinator's machine and breaks scene references.
- **A `.java` plugin is not compiled by any worker check or by Unity `-Compile`.** Keep its logic in a plain Java class with a `main()` self-check, or in a C# twin the shadow project tests. Say in the commit message when a Java file changed: its first compile is the coordinator's APK build.
- **Do not edit the scene, `ProjectSettings/` or `Packages/manifest.json` by hand.** Change the editor setup code (`ProjectSetup`) and let the coordinator apply it. **Why:** merge conflicts in serialised Unity YAML are unreadable, and setup by code is idempotent and asserted.
- **Never touch a batch run's generated scene.** If you somehow ran one, revert exactly that file (`git checkout -- <scene>`) and nothing wider (§13).
- **Describe contract changes in a file (`CONTRACT_CHANGE.md`)** rather than editing the contract docs (marker formats, file formats, permission table, thresholds). The coordinator makes the edit so docs and code strings stay in step.
- **Never put headset data in a branch.** No captures, no pulled folders, no screenshots, no real room JSON, no identifiers in test fixtures (use sentinels such as `02:00:00:00:00:00`, `192.0.2.x`). The suite scans added lines (§5), but a worker should not rely on it.
- **A change that needs a headset to prove goes in the commit message as `needs-wearer: <what>`,** so the coordinator adds it to the next sitting's script instead of treating the green suite as proof.

## 4 · The coordinator runbook

Add to the general runbook:

- **Precheck includes the Unity lock.** Before any merge that triggers Unity checks, confirm no editor has the project open (`scripts/unity-build.ps1` detects "another Unity instance is running with this project open" and exits with its lock code). If the owner has the editor open, **wait or ask; do not kill it.** **Why:** the owner may have unsaved scene changes.
- **Revert the scene after every batch run.** `git checkout -- <scene asset>` and nothing wider. **Why:** setup and build modes rewrite the generated scene; an unreverted scene pollutes the next diff and is reported as a dirty tree.
- **The APK build is part of the integration, not the release.** It runs `scripts/unity-build.ps1 -Build`, then the manifest and dex checks. Installing the result is a separate, owner-approved step and goes through `scripts/install-and-launch.ps1`, which refuses over an app mid-run and over unpulled data (`references/testing-and-bugs.md` §3a).
- **Pull before install, always.** The coordinator never installs over a headset that holds unpulled data; exit 14 from the install script is the answer, not an obstacle to override. Never `adb uninstall`, `pm clear` or change the signing key from a pipeline.
- **When the machine failed rather than the change:** Unity not licensed or not installed, the Android modules missing, the editor locked by a person, a pending reboot on a shared host, no headset attached. Report these as infrastructure (exit 2 in the suite), not as a rejected branch, and do not reject the worker's work for them. `scripts/quest-preflight.ps1` names the missing piece.
- **Never reject a branch that is checked out in a worker's worktree without dealing with the worktree.** Rejecting writes a report and moves refs; the worker's checkout is left staged with an integration-failure file and "no commits that trunk lacks". Reset or remove that worktree as part of the reject (`coord.ps1 reject` does; a hand-made reject must). **Why:** a dry run of the queue in a throwaway clone caught this before real use.
- **A rejection report carries the first error of the log, not the log.** Unity logs can hold local paths and project names; the suite writes them outside the repository (§5) and the report quotes at most the first error line.

## 5 · The change-aware integration suite

Map changed paths to checks. The first matching row wins; **an unknown path runs everything**. The Quest rows:

| Changed path | Checks |
|---|---|
| the pipeline's own folder | the suite's `-SelfTest` |
| the shadow test project | `dotnet test` shadow |
| Unity test assemblies (`Assets/<App>/Tests/`) | shadow, Unity `-Compile`, `-EditMode` |
| `Assets/`, `Packages/`, `ProjectSettings/` | shadow, `-Compile`, `-EditMode`, **APK build with manifest and dex checks** |
| the pins document | **everything.** Pins feed Unity, the packages and the tools |
| test-protocol and contract docs | shadow and `pytest` (both read the contract) |
| other docs, root `*.md`, CI config | nothing beyond the guard and the identifier scan |
| PC companion, its tests and schemas (if the project has one) | the companion's own checks; substitute its tools |
| `scripts/*.ps1`, script libraries and test data | the `-SelfTest` runs |

Every run also runs the **house-data guard** over the changed files and `idscan.py` over the **added lines** (user paths, host names, MAC and IP addresses, email, and private terms read from a git-ignored local file). **Why:** a public repository for an app that scans a home must never receive a coordinate, a network name or a user path through a merge. Keep the real term list outside the repository; tests use fake values.

- **Write run logs outside the repository** (`%LOCALAPPDATA%\<app>\pipeline\runs\<stamp>\`). Unity's `Editor.log` holds local paths.
- **Exit codes:** 0 passed, 1 the change failed, 2 infrastructure. Keep the distinction; it decides whether the branch is rejected.
- **`PASSED (n skipped: ...)` is not a full pass.** Unconfigured checks are SKIP, never PASS; tell the owner what did not run.
- **Never quote an `idscan` hit in a report, a commit message or the conversation.** The hit is the private term; say the file, the line number and the rule name only.
- **Plant a failing test in the first real batch** and confirm it is rejected with a report before a real feature goes through (`app-development:testing-and-bugs.md` §6, "A guard that has never been observed failing is not yet a guard").
- A script change with a `-SelfTest` that has never failed is not tested (`references/testing-and-bugs.md` §3c).

## 6 · The watcher

**Quest default: no headless watcher.** Run the root session interactively as coordinator. It waits on `coord.ps1 wait` in the background, and workers it started report back by themselves. **Why:** a headless watcher that runs Unity on its own can collide with an editor the owner opens, and anything touching the headset needs a person within reach. Add a watcher only for projects where the suite never runs Unity (a companion-only repo) and run it at low priority on a shared host (`app-development:parallel-development.md` §13, shared workstation).

**The local queue variant.** The general pipeline queues work as `ready/<branch>` tags on origin and the coordinator pushes `main`. Use the **local variant** when pushing needs the owner's OK, which it does for any repository that must not go public by accident:

| General pipeline | Local variant | Why |
|---|---|---|
| Queue = tags on origin | Refs in the shared repository (for example `refs/<app>/ready/<branch>`) | Worktrees share one repository's refs, so nothing needs pushing |
| Coordinator owns `main` | Coordinator owns the **trunk named in `pipeline.json`** | `main` changes only with the owner's OK |
| Headless watcher runs `/integrate` | Interactive root session waits on `coord.ps1 wait` | One person drives; fewer headless sessions |
| Version bump, tag and release build per batch | None until a release; a batch touching the headset app gets an APK build | A probe milestone is not a release train |
| Contract docs edited by anyone | Coordinator-owned (`pipeline.json` lists them); workers write `CONTRACT_CHANGE.md` | One editor keeps docs and code strings in step |

State lives in a git-ignored `.pipeline/` folder at the root: `work/` (registrations), `queue/` (one record per queued branch, `done/` after), `history.log` (`<UTC> | <branch> | <outcome> | <detail>`), `estimates.csv`, `private-terms.txt`.

**A worktree made from the default branch has not read the trunk's rules.** If workers start from `main` but the pipeline runs on another trunk, the worker's first command is `git reset --keep <trunk>` (`--keep` refuses rather than destroys), then `work.ps1 start`. Put it in the brief the coordinator writes.

## 12 · Setting it up, in order

Quest additions to the general sequence:

1. **Prove one clean build from a fresh clone** in the root: `scripts/quest-preflight.ps1`, then `scripts/unity-build.ps1 -Compile` and `-EditMode`. Cold import takes a long time; do it once, before workers exist.
2. **Create the shadow test project and the domain assembly first.** Workers are useless without it (§1).
3. **Create the trunk and write `pipeline.json`:** `git branch integration main` (the coordinator owns it; `main` moves only with the owner's OK), then the trunk, queue prefix, state folder, coordinator-owned files and shared files, and the path rules (§5). **Copy the skill's `scripts/` folder (with `QuestCommon.psm1`) to `quest_scripts_dir`** (default `tools/quest`): until it is there the suite's `scripts` and `unity` checks report INFRA.
4. **Install the guard hooks** (house-data guard, `idscan`) and put the real private-terms file in `.pipeline/`, outside git.
5. **Put the worker rules in `CLAUDE.md` on the trunk, then commit the pipeline before spawning any worker** (workers read it from committed trunk).
6. **Rehearse without Claude** in a throwaway clone: start, queue, list, precheck, reject, dequeue, then a planted failing test. This is what found the checked-out-branch trap in §4.
7. **Ask the owner for the headset slots** the pipeline will need, so coordinator work that must install and launch is planned rather than interrupting a wearer.

## 13 · Traps

### Unity and the headset

- **One editor per project.** A second instance on the same folder fails; a batch run against a project the owner has open fails with a lock message. Treat the lock as its own failure kind, with a timeout (60 minutes is a sane default) that kills the whole process tree.
- **A worktree has no `Library/`.** A worker that opens Unity there starts a cold import and may hold the editor for a long time.
- **Batch runs dirty the scene** (§4).
- **Unity "External Tools" can kill `adb`** and break the coordinator's wireless connection (doc-cited, not reproduced here). Untick *Kill external ADB instances* and *Kill ADB server on exit* (Edit, Preferences, External Tools), use one adb binary, and do not run Unity and a deploy at the same moment (`references/toolchain-windows.md`).
- **`unity-build.ps1 -Compile` does not compile `.java` plugins** (§3).
- **The suite must not run two Unity jobs at once.** Serialise compile, EditMode and APK build inside one run, and serialise runs across batches.

### PowerShell in the pipeline scripts

These apply to any PowerShell pipeline; the Quest copy of the scripts hit all of them.

- **An empty PowerShell result can arrive as one blank item**, so a loop over an empty queue runs once. Filter first: `$refs | Where-Object { $_ } | ForEach-Object { ... }`.
- **A one-item array unwraps to its element.** A one-branch queue became a hashtable. Wrap every collection in `@()`; the empty-array case becomes `$null` when passed through a function parameter that is not typed `[string[]]`.
- **`pwsh -File script.ps1 -Branches "a,b"` passes one item.** Split inside the script: `$Branches = @($Branches -split ',')`.
- **Do not use `.Count` or `.Length` as optional-key names;** every PowerShell object answers them.
- **Windows PowerShell 5.1 misreads UTF-8 files without a BOM.** Keep scripts ASCII and run with `pwsh`.

### Worktrees and the shared root

- **Never reject a branch still checked out in a worktree** without cleaning that worktree (§4).
- **Starting workers from a phone** has its own trap (a session that starts in the repository root becomes a second coordinator): see `templates/pipeline/README.md`.
- **Never `git reset --hard`, `git clean` or `git checkout -- .` in the root.** Use `git reset --keep`; commit by explicit path (`git commit -- <files>`), never `-a`.
- **CRLF versus LF:** scripts that edit files by exact once-only replacement must preserve each file's line endings. Decide `.gitattributes` early on Windows.

### Shared workstation

- A Unity import or APK build uses every core by design on an idle build host; on a machine people stream from, follow the host's CPU policy (`app-development:parallel-development.md` §13 and `references/toolchain-windows.md`).
- **Do not leave a headset kept-awake setting changed after a pipeline step.** Device-state changes need an owner OK and a restore (`references/testing-and-bugs.md` §3a).
- **A pending reboot on the build host (for example exit 3010 after an installer) is not the pipeline's to clear.** Report it.
