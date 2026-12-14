---
name: quest-app-development
version: 0.1.0
description: Meta Quest (Horizon OS) specifics for building a headset app with Unity 6, the Meta XR SDKs and OpenXR, end to end, on top of the app-development process skill. Covers verified pins, the Windows build host (Unity Hub, batch-mode builds, licensing, adb), project setup by editor code, manifest and APK checks, Meta SDK traps (MRUK, Depth API, Passthrough Camera Access, anchors), performance traps, headset UX, and testing without an emulator via a wearer, logcat markers and adb broadcasts. Requires the app-development skill, which it loads first. Use when starting, resuming, auditing or testing a Quest app; setting up Unity for Quest on Windows; building or installing an APK on a headset; writing headset test protocols; or running parallel workers on a Unity project. Do NOT use for phone or tablet Android apps (use android-app-development), Apple Vision Pro, PC VR, WebXR, Quest apps on Unreal, Godot, Spatial SDK or native OpenXR, or for a one-off Meta SDK API question (use Meta's hz-unity-* skills or docs).
license: Apache-2.0
compatibility: Windows build host with PowerShell 7, Unity Hub and the pinned Unity Editor with Android Build Support (OpenJDK, SDK and NDK), adb and aapt2 from the Android SDK, a Meta Quest 3 or 3S in developer mode. The scripts are PowerShell 7 and have only run on Windows.
allowed-tools: Bash(pwsh -NoProfile -File ${CLAUDE_SKILL_DIR}/scripts/*)
---

# Quest App Development (Claude Code)

This skill is the **Meta Quest half** of a pair. The process (who you are talking to, the interview, the
phases and their gates, parallel Feature Workers with one Release Coordinator, the audit method, release
discipline) lives in the **`app-development`** skill. This one adds what is true only for a headset app:
pins that build, the Unity-for-Quest toolchain on Windows, the manifest and APK checks, Meta SDK traps,
frame-time traps, headset UX, and how to test when there is no emulator and a person has to wear the
device.

It is **not a Meta SDK reference.** Meta ships agent skills for that (`hz-unity-meta-core-sdk`,
`hz-unity-meta-mixed-reality-utility-kit`, `hz-unity-passthrough-camera-access`, `hz-unity-meta-quest-ui`,
`hz-unity-build-deploy`, `hz-unity-code-review`, `hz-unity-sdk-upgrade`): load the one that covers an API
question and defer to it on API detail (`references/ecosystem.md`). This skill wins on tooling, privacy,
verification and the traps listed below, which those skills do not cover or get wrong for a data-holding
app.

**How far this is proven.** Version 0.1.0 is distilled from one project (the reference app, a whole-house
scanner for Quest 3) at the point where its probe app compiled, set up and built a release APK in batch
mode, its tools passed their self-tests, and an adversarial crash and stutter audit had been fixed, **but
before any run on a headset**. Every fact is labelled: *build-verified*, *doc-cited* with a date, or
**UNVERIFIED on device**. Treat the unverified ones as hypotheses your first device session confirms, and
send corrections back to this skill.

## Required companion: load `app-development` first

**Before doing anything else in a Quest project, invoke the `app-development` skill** (the Skill tool, by
name). It loads the process spine and reports its base directory; its `references/` are read from there.
Every pointer written `app-development:<file>.md` means that skill's `references/<file>.md`. If it is not
available, **stop and tell the person it is required**:

```
/plugin marketplace add pdrakeweb/app-development-skill
/plugin install app-development@pdrakeweb-app
```

On claude.ai or Claude Desktop, upload `app-development.zip` as well (uploads have no dependencies). This
skill's `references/` files with the same names as the general skill's are **overlays**: read the general
file first, then the overlay.

## Start here: someone asked for a Quest app

**Do not scaffold, pick packages or write code first.** Run the interview
(`app-development:intake-interview.md`, plus this skill's Quest questions in `references/intake-interview.md`),
then the phases in `app-development:lifecycle.md` with `references/lifecycle.md`. Three things are decided
before Phase 2, because each one has stopped this kind of project cold:

1. **The engine and its licence.** Unity Personal's terms are written for games; whether a non-game tool
   qualifies is the owner's ruling, recorded with the quoted terms, never an agent's guess
   (`references/engine-and-licensing.md`).
2. **Which sensors the app depends on, and a feasibility probe that proves each one on the headset before
   product code.** Scene (MRUK), Depth API, Passthrough Camera Access and anchors each have limits the
   documentation does not state (`references/meta-sdk-gotchas.md`, `references/lifecycle.md` Phase 2).
3. **What the camera and room data is, and where it may go.** Passthrough images, depth, room layouts and
   anchors are the owner's household data: decide the privacy model (no INTERNET? data stays on the PC?
   what may enter git or the conversation?) before the first build (`references/permissions-and-data.md`).

## Before you scaffold: the version pins

A session working from training data will pick a combination that does not resolve or that Meta has
deprecated. **Verified 2026-12-12** (build-verified: resolved, compiled, set up and built a non-Development
APK in batch mode). Full table, re-verification procedure and fallback set in `references/platform-currency.md`:

| | Pin |
|---|---|
| Unity Editor | **6000.3.30f1** (6.3 LTS, changeset `2fdaaa454674`), Android Build Support with OpenJDK and SDK & NDK Tools |
| Meta XR Core SDK, MR Utility Kit | **210.0.0** each, from the scoped registry `https://npm.developer.oculus.com` (scope `com.meta.xr`) |
| Unity OpenXR / OpenXR: Meta | **1.19.0** / **2.7.0** |
| XR Plug-in Management / AR Foundation / Input System | **4.7.0** / **6.6.0** / **1.14.0** |
| Test Framework (needed for `unity-build.ps1 -EditMode`) | **1.6.0**, with `ugui` 2.0.0 for world-space UI; the full direct dependency list is in `references/platform-currency.md` §1 |
| Horizon OS SDK levels | `horizonos:minSdkVersion` **74** (Passthrough Camera Access needs it; Meta's default is 60), target **210** |
| Never install | `com.unity.xr.oculus` (deprecated Oculus XR Plugin), `com.meta.xr.sdk.all` (pulls in everything) |

## The traps that cost the most

Most of these cost a build, a day or a privacy leak in the reference app; rows marked **UNVERIFIED on device** are inferred from an audit and not yet seen on a headset. Details and fixes in the file named.

| Trap | Fix | Where |
|---|---|---|
| A **Development Build** of a Meta app gets XR Operator injected: INTERNET, MediaProjection, debuggable | Never make a Development Build of the app that holds real data; a build guard refuses it | `references/project-setup-and-build.md` |
| Core SDK's **DevAgent** writes the build PC's LAN address and an access token into every APK, release builds included | Scrub `DevAgentSettings` in memory from your own pre-build step; scan the APK afterwards | same |
| Unity's Internet Access **"Auto" still adds INTERNET** | Strip it in a post-Gradle manifest hook, then assert the APK's permissions with aapt2 | same |
| Batch-mode **OpenXR setup fails** with "feature … is not available for Android" | Refresh OpenXR features for the Android target before enabling them by id | same |
| `Start(SomeType x)` and other **lifecycle methods with parameters compile cleanly** but never run | The build wrapper fails on `Script error (…)` log lines | `references/toolchain-windows.md` |
| **One Unity editor per project**: batch mode fails if the project is open, and a git worktree has no `Library/` | Only the coordinator runs Unity; workers run plain-.NET shadow tests | `references/parallel-development.md` |
| **No emulator** covers scene, depth or the passthrough camera, and the XR Simulator covers only part of it | Test pure logic off-device; drive the headset over adb; say BLOCKED with the rig gap | `references/testing-and-bugs.md` |
| A **permission dialog steals focus** and ends or pauses the run that triggered it (**UNVERIFIED on device**, inferred from an audit; a first-install wearer session that logs focus events would verify it) | Request every runtime permission at launch; never start work while a dialog is open | `references/permissions-and-data.md` |
| **Blocking the main thread** on fsync, an `AsyncGPUReadback`, a JNI memory query or a PNG encode drops frames, or deadlocks on stop | Off-thread IO, pooled readback with a deadline, one drain per frame | `references/performance-and-stability.md` |
| A captured **`adb` call hangs** when the server must start (Unity kills the server on exit) | Start the server explicitly, with a timeout, before any captured call | `references/toolchain-windows.md` |
| An **SDK or Unity upgrade silently drops `HEADSET_CAMERA`** | Re-assert required permissions from the built APK after every upgrade | `references/project-setup-and-build.md` |
| A **dotted package name** in the forbidden-SDK dex scan fails a clean build | Match slash-form class paths (`com/google/firebase`), never dotted names | same |
| **Uninstalling, `pm clear`, or a new signing key** deletes data the headset has not handed over | `adb install -r` only, one signing key, a pull ledger checked before install | `references/permissions-and-data.md` |
| **MRUK can start Space Setup** on the wearer, and edits household room data | `requestSceneCaptureIfNoDataFound=false`; the person runs Space Setup themselves | `references/meta-sdk-gotchas.md` |
| Meta's **agent tooling** (`metavr init`, Meta MCP servers, the Unity AI Tools panel, Agent Bridge) widens what leaves the machine | Read Meta's skills as guidance; do not run their installers on a private-data project | `references/engine-and-licensing.md` |

## When to use which reference

| Situation | Reference |
|---|---|
| Choosing or re-verifying Unity, Meta XR and OpenXR versions | `references/platform-currency.md` |
| Engine choice, Unity licence tier, Meta SDK licence, Meta's agent tooling | `references/engine-and-licensing.md` |
| Interviewing for a Quest app: the extra questions and the glossary | `references/intake-interview.md` |
| Installing Unity and the Android modules on Windows, batch mode, licensing, adb, wireless adb, developer mode | `references/toolchain-windows.md` |
| Packages, OpenXR and Meta settings by editor code, the manifest, build guards, APK checks, shadow tests | `references/project-setup-and-build.md` |
| MRUK, scene JSON, Depth API, Passthrough Camera Access, anchors, Space Setup, boundary, headset state | `references/meta-sdk-gotchas.md` |
| Runtime permissions, storage, durability, pulling data, keeping data out of git and the conversation | `references/permissions-and-data.md` |
| Frame time, stutter, GC, threads, JNI, readbacks, crash-safe recording | `references/performance-and-stability.md` |
| Panels, text, input, pauses, safety for a moving wearer, wording | `references/headset-ux.md` |
| What each phase means on Quest; the feasibility probe | `references/lifecycle.md` |
| Testing with no emulator: wearer protocols, logcat markers, adb commands, verdicts | `references/testing-and-bugs.md` |
| Parallel workers and a coordinator on a Unity project | `references/parallel-development.md` |
| Signing, sideloading, store distribution | `references/releasing.md` |
| Unity and logcat output in context, Meta package source | `references/context-economy.md` |
| Meta's own skills and documentation, and when to load which | `references/ecosystem.md` |

## Cold start order

From nothing to a verified install (each step names its done signal; the human steps are numbered for the person):

1. Interview, spec and plan approved (`references/intake-interview.md`, `references/lifecycle.md`); licence ruling recorded.
2. **Human:** install Unity Hub and the pinned Editor with the Android modules, sign in and activate the licence, turn on Developer Mode in the headset's phone app, plug in USB and accept the USB-debugging prompt in the headset (`references/toolchain-windows.md`).
3. Copy `templates/quest-app.json` to the repo root and fill it in; copy the editor templates into the project (`templates/README.md`). Starting from an empty folder: `references/project-setup-and-build.md` §1a is the bootstrap path.
4. `scripts/quest-preflight.ps1`: done when no line is BLOCKED or FAILED (pins, modules, licence evidence, adb, aapt2, a Quest attached). Exit 0 alone does not mean ready: read the BLOCKED lines, or run with `-Strict`.
5. Optional wireless adb: `scripts/adb-wifi.ps1 -Bootstrap` while on USB, then `-Connect`.
6. `scripts/unity-build.ps1 -Setup`, then `-Compile`: done when both exit 0 with no `Script error` lines.
7. `scripts/unity-build.ps1 -Build`: done when it exits 0 with the build marker and the APK permission and dex checks passing.
8. `scripts/install-and-launch.ps1`: done when it exits 0 (process alive, ready marker in logcat).
9. **Human:** wear the headset and run the first wearer protocol (`references/testing-and-bugs.md`); `scripts/quest-pull.ps1` brings the data off before any reinstall.

## Deterministic checks

Configured per project by a `quest-app.json` at the repository root (`templates/quest-app.json`). Run with
`pwsh -NoProfile -File ${CLAUDE_SKILL_DIR}/scripts/<script>`; each has `-SelfTest` and an exit-code table in
its header.

| Script | Answers |
|---|---|
| `scripts/quest-preflight.ps1` | Does this machine have the pinned Editor, its Android modules, licence evidence (entitlement or legacy file, or the newest editor log), adb, aapt2, dotnet, and a Quest attached? |
| `scripts/unity-build.ps1` | `-Compile`, `-Setup`, `-Build`, `-EditMode`: batch-mode Unity with the log summarised and kept outside the repository; the build checked by its marker line, the APK's permissions and a forbidden-SDK dex scan |
| `scripts/install-and-launch.ps1` | Install with `-r` only, after the manifest and dex checks and the unpulled-data and app-running guards; launch; process alive; ready marker in logcat |
| `scripts/adb-wifi.ps1` | Connect to the headset over Wi-Fi (tcpip bootstrap from USB, or Wireless Debugging pairing), by saved IP and port |
| `scripts/quest-pull.ps1` | Pull an app data folder, verify it against the device's size listing, record it in a pull ledger |

Templates (`templates/README.md`): Unity editor build script, build guard, manifest guard and project setup;
an adb broadcast command channel (Java receiver plus C# queue); a main-thread log queue; and the local
coordinator/worker pipeline.

## House rules for Quest projects

These extend the general skill's house rules; repeat them by name in audit prompts.

- **The wearer's safety outranks the feature.** Passthrough is always visible while the person moves; the
  app never asks them to move fast, walk backward or look away from stairs; it pauses itself when tracking
  or focus is lost and says why.
- **Agents never do the human's part:** sign-ins, licence activation, terms, developer mode, headset
  settings, Space Setup, wearing the headset, measurements. Write those as numbered steps.
- **Never destroy data on the headset** without the owner's OK in chat: no uninstall, no `pm clear`, no
  signing-key change, no `pm revoke` without an agreed restore.
- **Real captures are household data.** They never enter git; agents read derived numbers and share-safe
  logs, not images, depth, room layouts or RF identifiers, unless the owner OKs a specific file.
- **The APK is evidence, the exit code is a claim.** Every build is checked by its marker line, aapt2's
  permission dump, the debuggable flag and a dex scan; every install by the process and the ready marker.
- **Device facts beat documentation.** When the headset disagrees with Meta's docs, record the measured
  value and mark the doc claim superseded; never paper over it.
