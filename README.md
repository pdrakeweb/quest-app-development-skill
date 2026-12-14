# quest-app-development - a Claude Code plugin

> **This is the Meta Quest / Horizon OS half of a pair.** The platform-neutral process (calibration, the
> interview method, the phases and gates, parallel Feature Workers with one Release Coordinator, the audit
> method, subagent patterns, context economy, release discipline) lives in
> [`app-development`](https://github.com/pdrakeweb/app-development-skill), which this plugin requires.
> Files here with the same names as that skill's are **overlays**: they hold only what is Quest-specific.
> It is built the same way as [`android-app-development`](https://github.com/pdrakeweb/android-app-development-skill).

A guided workflow for building a standalone app for a Meta Quest headset with Claude Code: Unity 6 + Meta XR
SDKs + OpenXR, built on a Windows host, for testing on a real headset worn by a person while an agent drives
`adb` (none of it has run on a headset yet: see "Status" below). It adds what the general process cannot know: the dated version pins, the build and deploy tooling,
the traps that cost a day each, how to test with no emulator, headset UX and safety rules, and how to keep
camera and room data private.

## What this is, and what it is not

It is a **platform skill**: tooling, pins, traps and rules for one target. It is **not** an SDK reference.
Meta ships its own agent skills for Unity API detail (`hz-unity-meta-core-sdk`,
`hz-unity-meta-mixed-reality-utility-kit`, `hz-unity-passthrough-camera-access`, `hz-unity-meta-quest-ui`,
`hz-unity-build-deploy`, `hz-unity-code-review`, `hz-unity-sdk-upgrade`). This plugin **routes to those and
defers to them on API detail**; `references/ecosystem.md` says when to load which. Where this skill and a Meta
skill disagree about build tooling, privacy or testing, this skill wins, and it says why.

## What's in it

| File | Covers |
|---|---|
| `SKILL.md` | Entry point: loading `app-development` first, the pins, the reference index, Quest house rules |
| `references/platform-currency.md` | The dated pin set, how to re-verify it from primary sources, Meta version naming, API levels |
| `references/engine-and-licensing.md` | Engine options and when each fits, licence boundaries, Meta's agent tooling |
| `references/ecosystem.md` | The Meta `hz-unity-*` skills, what each covers, docs and registry URLs |
| `references/toolchain-windows.md` | Unity Hub modules, licence activation, batch mode, `adb` discovery and wireless `adb`, Windows pitfalls |
| `references/project-setup-and-build.md` | Packages, OpenXR set up by code, the manifest and its guards, the build method, the artifact gate |
| `references/meta-sdk-gotchas.md` | MRUK, Depth API, Passthrough Camera Access, anchors, Space Setup, boundary, telemetry |
| `references/permissions-and-data.md` | Permissions, storage, pulling data off the headset, keeping household data out of git and out of the conversation |
| `references/performance-and-stability.md` | Frame budget, main-thread rules, readback, GC, crash-safe recording |
| `references/headset-ux.md` | Overlay of `product-ux.md`: world-space UI, comfort, safety for a moving wearer, wording |
| `references/intake-interview.md`, `lifecycle.md`, `testing-and-bugs.md`, `parallel-development.md`, `releasing.md`, `context-economy.md` | Overlays: what each phase and method means for a Quest app |
| `scripts/` | PowerShell 7 tools, each with `-SelfTest`: `unity-build`, `install-and-launch`, `adb-wifi`, `quest-preflight`, `quest-pull`, and the shared module |
| `templates/` | `quest-app.json`, Unity editor and runtime code to copy in (build script, build and manifest guards, command channel), and the local work-queue pipeline |

## The pair

```
app-development            the process: interview, spec, plan, design, implement, test, audit, release
  +- quest-app-development   this plugin: what is true for a Quest headset app
```

Install both. This plugin loads `app-development` first and never restates it. The section numbers of an
overlay match the general file's, so `§N` means the same topic in both.

Optional: the [`council`](https://github.com/pdrakeweb/council-skill) skill, which the general process uses
for decisions that are expensive to reverse (engine, distribution, how camera data is handled).

## Status

**v0.1.0 - drafted from one project.** Everything here comes from building one app (a whole-house scanner)
on one headset generation, with the lessons dated 2026-12-12 and 2026-12-13. **Built and checked on the build host; no part has yet run on a headset.** Treat it as a set of lessons, not a survey.

- **Verified on a build:** the pin set (2026-12-12), the build and manifest tooling, the artifact checks,
  the command channel.
- **Marked `UNVERIFIED on device`** where it appears: the test protocol shapes and the first-install permission-dialog behaviour, thermal and battery signals, haptics, Wi-Fi and BLE
  scanning on Quest, store distribution, anything about headset models other than the one used.
- **Not covered:** Meta Spatial SDK, Godot, native OpenXR beyond the engine comparison, Horizon Store
  submission, multiplayer, Link / PC VR as a primary target.
- The scripts have been run on Windows 11 only. They are PowerShell 7 and ASCII-only.

## Installing

**As a Claude Code plugin (recommended):**

```
/plugin marketplace add pdrakeweb/app-development-skill
/plugin marketplace add pdrakeweb/quest-app-development-skill
/plugin install quest-app-development@pdrakeweb-quest
```

The first line registers the marketplace that holds the required `app-development` plugin; installing this
plugin then installs that one as its dependency. Claude Code needs a version that supports plugin
dependencies. This is the path that also gets you `scripts/` and `templates/`.

**As a Claude Desktop / claude.ai skill:** download `quest-app-development.zip` from the
[latest release](../../releases/latest), **and `app-development.zip` from the
[`app-development` releases](https://github.com/pdrakeweb/app-development-skill/releases/latest)**: uploaded
skills have no dependency mechanism, so both are needed. Then **Settings -> Capabilities -> Skills -> Upload
a skill** for each.

**From source:**

```bash
./build.sh                       # macOS / Linux / Git Bash
```

```powershell
.\build.ps1                      # Windows
.\deploy.ps1 -RestartClaude      # installs into Claude Desktop and restarts it
```

Both produce the same payload (`SKILL.md`, `references/`, `scripts/`, `templates/`) and run the same
validations: name rules, description length, and version agreement between `SKILL.md` and `plugin.json`.

## Scripts

Run them instead of asserting the outcome. Inside the skill they are referenced as
`${CLAUDE_SKILL_DIR}/scripts/...`, which resolves wherever the skill is installed. A project copies
`templates/quest-app.json` to its root as `quest-app.json`; every script reads it.

| Script | Answers |
|---|---|
| `scripts/quest-preflight.ps1` | Does this machine match the pins, and is a headset attached? |
| `scripts/unity-build.ps1` | Does the project compile, run EditMode tests, and build an APK that passes the artifact gate? |
| `scripts/install-and-launch.ps1` | Did the APK install without losing data, launch, and print its ready marker? |
| `scripts/adb-wifi.ps1` | Pair and connect wireless `adb` to the right headset |
| `scripts/quest-pull.ps1` | Did the app's data come off the headset, verified, and was it logged in the ledger? |

## Validating the repo

```bash
bash tools/validate-repo.sh
```

Checks: shell syntax, PowerShell files are ASCII (Windows PowerShell 5.1 misreads UTF-8), JSON validity,
`SKILL.md` frontmatter and version agreement with `plugin.json`, the `app-development` dependency, every
`references/`, `scripts/` and `templates/` pointer, every `§N`, every `app-development:<file>.md §N` pointer
against a sibling `../app-development-skill` checkout or `$APP_DEVELOPMENT_SKILL_DIR`, that each overlay
opens with the overlay sentence and uses only section numbers the general file has, and a **privacy scan**
that fails on IPv4 addresses (except `192.0.2.x`, `198.51.100.x`, `203.0.113.x`, `127.x`, `0.0.0.0`), MAC addresses (except
`02:00:00:00:00:00` and `00:00:00:00:00:00`), user-directory paths and the reference app's code name. CI runs it, and runs each
script's `-SelfTest`.

## A note on the examples

Examples refer to "the reference app (a whole-house scanner)". Names, hosts, addresses and house details are
generalised or removed. The failure modes are real; the identifying details are not.

## Releasing

Tag it; CI does the rest.

```bash
git tag v0.1.0 && git push origin v0.1.0
```

The `release` workflow validates the repo, builds the package, refuses to publish if the tag disagrees with
the version in `SKILL.md`, and attaches the zip to a GitHub Release. `CLAUDE.md` has the full procedure.

## Currency

The pins in `SKILL.md` and `references/platform-currency.md` carry the date they were verified. Meta ships a
new SDK roughly monthly and Unity patches weekly: that file says how to re-verify from primary sources, and
`scripts/quest-preflight.ps1` checks a machine against them. If the pins are stale, that file is the one to fix.

## Licence

Apache 2.0 - see [LICENSE](LICENSE). Meta, Quest, Horizon OS and Unity are trademarks of their owners; this
project is not affiliated with them.
