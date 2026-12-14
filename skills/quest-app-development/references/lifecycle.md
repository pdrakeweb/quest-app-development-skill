# The Project Lifecycle on Quest

Overlay for `app-development:lifecycle.md`. Read that first; this file adds only what is Quest-specific. It is organised by phase: each `## N` below is the "Phase N on Quest" fill-in for the point where the general file says *the platform skill supplies*. Phase numbers match the general file, and `## 1b` is Phase 1b.

The shape of a Quest project differs from a phone app in four ways that every phase below follows from: there is **no emulator** (a person wears the headset); the **sensors and the room are the product** and are unproven until a headset runs them; the **build host is Windows with a single-instance Unity editor**; and the app often **holds a household's data** (room scans, camera frames) that cannot be recreated.

**Contents**

0. [Phase 0 on Quest: interview](#0--phase-0-on-quest-interview)
1. [Phase 1 on Quest: the spec](#1--phase-1-on-quest-the-spec)
   - [1b. Design](#1b--phase-1b-on-quest-design)
2. [Phase 2 on Quest: the plan](#2--phase-2-on-quest-the-plan)
3. [Phase 3 on Quest: implement](#3--phase-3-on-quest-implement)
4. [Phase 4 on Quest: test scenarios](#4--phase-4-on-quest-test-scenarios)
5. [Phase 5 on Quest: audit](#5--phase-5-on-quest-audit)
6. [Phase 6 on Quest: beta release](#6--phase-6-on-quest-beta-release)
7. [Phase 7 on Quest: handoff](#7--phase-7-on-quest-handoff)

---

## 0 · Phase 0 on Quest: interview

Run `app-development:intake-interview.md` with the Quest additions in `references/intake-interview.md`: headset models, mixed reality or VR, which sensors, the wearer moving through a real space, standalone or Link, distribution, camera and scene data privacy, the engine and licence ruling, and who wears the headset for tests and how often.

Two Quest answers gate everything later, so get them in Phase 0 and do not decide them by default:

- **Who wears the headset, and how many hours a week.** Every device claim in the plan costs wearer time (`references/testing-and-bugs.md` §3). If the answer is "nobody for two weeks", the plan is written for that and all device rows start BLOCKED.
- **The engine and licence ruling.** Unity Personal eligibility is the owner's ruling; record it as a decision with their words (`references/engine-and-licensing.md`). Licence activation is a human step; the agent cannot sign in.

## 1 · Phase 1 on Quest: the spec

Add these to the spec's required contents.

**Compatibility targets.** Take the Unity version, Meta XR SDK version, OpenXR packages, Android API levels and `horizonos:minSdkVersion` from `references/platform-currency.md` and record the **date you verified them**. A spec that names versions from memory is the commonest way a Quest project starts on a stale stack. State the target headsets (Quest 3, 3S, others). Passthrough Camera Access and the Depth API are unavailable on Quest 2 and Pro (doc-cited); Meta lists Quest 3 and 3S for both.

**Sensor feasibility gates (a table, not prose).** For every sensor the product depends on, one row:

| Sensor / service | What the product needs from it | Gate (a number and a rig) | Fallback if the gate fails | Status |
|---|---|---|---|---|
| Scene model / MRUK | | | | UNPROVEN |
| Environment depth | | | | UNPROVEN |
| Passthrough camera access | | | | UNPROVEN |
| Anchors, tracking, hands, eye | | | | UNPROVEN |

Status values are `UNPROVEN` / `PROVEN on <date>, <rig>` / `FAILED`. **Why:** no sensor claim in a Quest app is true until a headset ran it, and a spec that treats one as given builds a product on a guess. The thresholds start `PROPOSED` and are ratified by the owner before the probe runs (`references/testing-and-bugs.md` §3f).

**The privacy model, as its own spec section.** What the headset captures; where it is stored (`persistentDataPath` on the headset, a PC data folder outside the repo); what leaves the device and by what route (adb pull, no `INTERNET`); what the OS and Meta services do that the app cannot control (telemetry, cloud backup, enhanced spatial services); who can read what; and the agent's own access rule (derived numbers only unless the owner OKs a file). Worded so the claims in the UI are true (`references/permissions-and-data.md`).

**The permission table (spec item 7)** lists Horizon permission strings and Unity ids, the feature that requests each, when it is requested, and the deny-path behaviour. The manifest policy in `quest-app.json` (required and forbidden permissions) is derived from this table.

**The safety invariant (spec item 4, interview Q9).** A wearer moving through a real room has a safety invariant that belongs in the spec verbatim and in every audit: passthrough or a visible real-world view during any step that asks the wearer to move; never ask them to walk backward, near stairs or outside a drawn boundary; any state that hides the room ends the step. Name it as `INV-SAFE-<name>` and restate it in each audit prompt (`app-development:testing-and-bugs.md` §1).

**Distribution identity.** Sideloaded APK for the owner's own headset, or a store release, or a limited group. Sideloading is the verified path in this skill; store distribution is **unverified**, so a spec that needs the store marks the missing steps (`references/releasing.md`).

**Decisions log.** Add a source value `Measured` to the general table: a fact established by a headset run, with the run id. Example: *"Depth frames arrive at 72 Hz on the Quest 3 at OS build X (run m0-YYYYMMDD-01)."* Measured outranks Assumed and loses to the owner's ruling only when they contradict, in which case raise it.

## 1b · Phase 1b on Quest: design

Run `app-development:design-phase.md`, then `references/headset-ux.md` for what replaces a screen design: world-space panel sizing and distance, placement below the eye line, text limits, controllers versus hands, the auto-pause table, the never-say table and the safety rules. Two Quest points:

- **The design is checked on numbers before it is checked by eye.** Point size at distance, panel width, line count and contrast are pure functions the shadow tests assert (`references/testing-and-bugs.md` §3d). Wearer time then judges what numbers cannot.
- **Skipping the phase is not reasonable** for any app with a panel the wearer must read. It is reasonable for a probe app whose panel is a list of buttons and a status line.

## 2 · Phase 2 on Quest: the plan

**The first milestone is a feasibility probe, not a feature.** Name it M0. It builds a probe app and a protocol that proves each row of the spec's sensor table or fails it (`references/testing-and-bugs.md` §3f), and it ends in a go / no-go with the owner. Everything after M0 is planned against what M0 measured. **Why:** the order that costs least is to learn a sensor does not do what the product needs before building the product on it.

What goes in the plan beside the general contents:

- **The module graph with a no-UnityEngine domain assembly.** Domain code (state machines, text rules, maths, file formats, timing) lives in an asmdef with `noEngineReferences`, compiled also by a plain `dotnet test` shadow project. Platform adapters (pose, camera, depth, permission, storage) stay thin. Meta SDK calls live behind **one platform assembly** so an SDK upgrade touches one place and the `hz-unity-*` skill's API detail has one consumer. A `using UnityEngine|Meta|Oculus` in the domain folder is a Critical finding. Retrofitting this is far harder than starting with it.
- **Each step says which rig proves it** (shadow, EditMode, desk headset, wearer sitting), and whether it needs a wearer.
- **A "What needs a person" list**, kept current: licence activation, Developer Mode, USB-debugging prompt, runtime permission dialogs, Space Setup, walks, measurements. Each is a numbered step for the owner.
- **The wearer-sittings schedule**: how many, what each batch proves, how many minutes each costs.
- **Non-negotiables** (repeat from the spec): never `adb uninstall` or `pm clear` the data-holding app; never change its signing key; never ship a Development Build of it; never bring headset data into the conversation without the owner's OK; Space Setup is never run or edited by an agent; `INTERNET` stays out of the APK if the spec says nothing leaves the house.
- **Pin every version in one place** (`references/platform-currency.md`, `Packages/packages-lock.json`, `ProjectSettings/ProjectVersion.txt`); the build script cross-checks the Editor version against `ProjectVersion.txt`.
- **A Windows toolchain step** (`references/toolchain-windows.md`): Unity Hub modules, licence, adb, aapt2, the preflight script.

## 3 · Phase 3 on Quest: implement

**Run `scripts/quest-preflight.ps1` once at the start of a cold session.** It is read-only and reports PASS/BLOCKED/FAIL per item: Unity version and Android modules, licence evidence, adb and aapt2, an attached headset and its model, dotnet, and optional extras. BLOCKED lines are the owner's list. **Exit 0 does not mean ready:** read the BLOCKED lines, or run with `-Strict`.

**Every pass ends with a real build.** `scripts/unity-build.ps1 -Compile` after a code change, `-EditMode` for the engine tests, `-Build` for the APK. The script pins the Editor version, writes its log outside the repo and summarises it (first error of the current build, deduplicated), and exits non-zero on compile errors, `Script error` lines, licence failure and a locked project. **Do not trust a Unity exit code alone** (`references/testing-and-bugs.md` §6).

**The exit gate's device step is the install-and-launch check**, `scripts/install-and-launch.ps1`: checks tools and the headset, checks the APK's manifest and dex against the policy, refuses to install over an app mid-run (a long operation between the `busyStartMarker` and `busyDoneMarker` lines of `quest-app.json`; with no marker configured, any running app) or over unpulled data, installs with `adb install -r` only, launches, requires the process within 20 s and the app's **ready marker** within 60 s, and surfaces a startup-error marker. The pull step it relies on is UNVERIFIED on device (`references/testing-and-bugs.md` §4). Exit codes are in `references/testing-and-bugs.md` §3a, and the launch check also fails on crash signatures (a pass is still not proof the app works). With no headset attached it exits 2 and the device step is **BLOCKED with the rig gap "no headset connected"**, never skipped silently.

**Build rules that bite on Quest** (detail in `references/project-setup-and-build.md`):

- Apply OpenXR and Meta settings **by editor code, idempotently, and assert the final state** before every build. Whether Meta's Project Setup Tool can run under `-batchmode` is **UNVERIFIED** (`references/platform-currency.md` §3); do not count on it.
- Strip what the editor adds after Gradle generation (`INTERNET` under the `Auto` setting), then assert required and forbidden permissions.
- Make the build policy apply to the Editor menu build as well as the script (`BuildGuard`).
- Stamp every build (short hash, dirty flag, UTC); the app logs the stamp at start.
- A batchmode run dirties the scene asset; revert it afterwards.
- Add every new file's `.meta`; a Java plugin is first compiled by the APK build, not by `-Compile`.
- Keep Unity's generated files out of git and scan them for local identifiers.

**An early build for the owner's headset.** Same rule as the general file: put a build in the owner's hands once one path works. On Quest that is a **sideloaded APK installed over the last one with the same signing key and a higher `bundleVersionCode`**, so the on-device data survives. A debug-signed build cannot update a release-signed one, and the only fix (uninstall) deletes the data, so **ask the owner before any signing-key change**. Say what to put on, say, press and report, and what the app should show. Keep the previous APK to hand. Check the manifest and dex verdicts first.

**A wearer sitting is a deliverable of Phase 3, written as a script.** One page: what to put on, what to say aloud or press, what the panel will show, which steps are headset ON and OFF, what to report. The agent's side runs in parallel (broadcast, pull, analyse).

**Exit gate, Quest reading:** `scripts/unity-build.ps1 -Compile` and `-EditMode` exit 0; the shadow tests pass; `scripts/install-and-launch.ps1` exits 0 on the built APK **or the device step is recorded BLOCKED with its rig gap**; and at least one Phase 4 scenario for the new feature's primary path has a recorded PASS **on the rig it names**. A PASS on the shadow rig does not close a row that needs a headset.

## 4 · Phase 4 on Quest: test scenarios

Pick the format first: the platform skill has no machine-parseable scenario runner, so scenarios are numbered Markdown in the general block with `BLOCKED if` lines. Add a **rig tag** to every scenario and split them in two kinds.

| Kind | Who acts | Examples | Rig |
|---|---|---|---|
| **Agent-only** | The agent, with a headset on the desk or none | Build, manifest and dex checks; install-and-launch; scripted start/stop by broadcast; deny-path via `pm revoke`; pull and verify; shadow and EditMode tests | shadow, self-test, EditMode, desk headset |
| **Wearer-assisted** | A person wears it, the agent drives adb | Permission dialogs, Space Setup state, tracking quality, boundary reaction, walking captures, comfort | wearer sitting |

`tests/README.md` for a Quest project names the rigs and what each cannot prove (the table in `references/testing-and-bugs.md` §3), the shared variables (`$Serial`, `<appId>`, `<TAG>`, APK path), the common commands (preflight, build, install-and-launch, broadcast, pull, logcat read scoped to the pid), and the traps: **confirm the right serial**, never conclude from an absence of markers (a permission dialog can suspend the frame loop), and clear logcat before launch.

Coverage worth having, beyond the general table:

| Area | What it pins |
|---|---|
| Build and artifact | Compile, EditMode, APK, manifest verdict, dex verdict, build stamp, signing fingerprint |
| Install and launch | Ready marker on a clean first install; refuse over running app; refuse over unpulled data |
| Sensors, one file per sensor | Start, steady state, end reason, loss of tracking, stream unavailable with a named reason |
| Permission denial | Deny-everything cold start for every declared runtime permission, including never-asked, denied-once, permanently denied. Revoke with `pm revoke`, restore with `pm grant`, confirm with `dumpsys package` |
| Pause and resume | Take the headset off, boundary crossing, system menu, charger connected, app paused: each has a defined panel text and a defined data state |
| Data safety | Pull, verify, ledger, refusal to install over unpulled folders; crash-safe sessions (kill mid-run, the folder is either complete or marked) |
| Privacy | Manifest has no `INTERNET`; logcat contains no coordinates, labels, paths, identifiers; reports print counts only |
| Soak | A 15- and 45-minute run; temperature and battery behaviour are **UNVERIFIED on device** until a run records them |

**Exit gate, Quest reading:** the general gate, plus: every device-dependent scenario is either PASS with wearer evidence or BLOCKED naming the rig gap; no BLOCKED covers a capability the spec calls essential; and the sensor table in the spec carries `PROVEN` or `FAILED` for every row the product depends on, not `UNPROVEN`.

## 5 · Phase 5 on Quest: audit

Use the defect classes in `references/testing-and-bugs.md` §1 and restate the safety and privacy invariants in the audit prompt. Fix agents do not run Unity (`references/testing-and-bugs.md` §2). If a third consecutive audit turns up new Critical findings in the same subsystem, stop (the general rule applies, and sensor adapters and the data path are the usual place).

Design review (general step 3, screenshots of every screen) on Quest uses the synthetic-panel render and the wearer's description (`references/testing-and-bugs.md` §3b and §5), never pulled headset frames.

Two audit checks that Quest adds: every watched Meta or Unity API call carries a `verified` or `UNVERIFIED` note and an EditMode test enforces it; and every claim in the UI about privacy or measurement is checked against what the app and the OS actually do (a "nothing leaves your home" line is true only if the manifest has no `INTERNET` and the OS services are worded as outside the app's control).

## 6 · Phase 6 on Quest: beta release

**Distribution is a sideloaded APK to the owner's headset unless the spec says otherwise** (`references/releasing.md`). Build, then:

1. **Never ship a Development Build** of a data-holding app. A development build carries an agent bridge and a debuggable manifest; the build method refuses it and the artifact check asserts it.
2. **Run the artifact checks** on the APK that ships: version name and code, manifest permissions against policy, `android:debuggable` absent, dex scan clean, build stamp present, signing certificate fingerprint matches the one on the headset.
3. **Keep the signing key continuity.** The release key never changes on an app that holds user data. A debug keystore is for probes only, and throwaway builds use a distinct application id so they cannot collide with the data-holding app or share its broadcast actions.
4. **Pull before install.** `scripts/quest-pull.ps1` and the pull ledger (the pull from a retail build is UNVERIFIED on device), then `scripts/install-and-launch.ps1`. The install script's exit 14 is the reminder.
5. **Deliver the APK by file, not content**: version in the file name, put in a place the owner's PC can reach, installed over wireless adb or USB.

**Exit gate, Quest reading:** the APK is installed on the owner's headset by `scripts/install-and-launch.ps1`, reaches its ready marker, and every scenario the spec calls essential has a recorded result **with wearer evidence**. If no headset exists or no wearer is available, Phase 6 is **BLOCKED** and the handoff says the release has never run on a headset. A release that passed only on the host is a candidate, not a beta.

## 7 · Phase 7 on Quest: handoff

In addition to the general list:

- **`docs/HEADSET.md`** (the equivalent of an emulator doc): the verified headset and OS matrix (model, Horizon OS build, SDK version), the toolchain install on Windows, how to connect (USB, wireless adb, the pairing steps), the build / install / launch / pull sequence, and the **numbered list of human steps** (licence, Developer Mode, USB-debugging prompt, permissions, Space Setup).
- **The pins document**, dated, with how to re-verify (`references/platform-currency.md`).
- **The sensor table**, with every row's status, run id and rig.
- **The pull ledger location and the data folder location**, both outside the repo, and a statement of what is currently unpulled.
- **A "never do" list** at the top of `CLAUDE.md`: uninstall, `pm clear`, signing-key change, Development Build, reading headset data, running Space Setup, rebooting a shared build host.
- **Open UNVERIFIED items**, each with what would verify it (for example whether `hasFragileUserData` keeps data across an uninstall on Horizon OS). Do not delete an UNVERIFIED mark until a run closed it.

**Exit gate, Quest reading:** the zero-context subagent can reach `scripts/quest-preflight.ps1`, build the APK and run the host tests from the repo alone. Anything needing a headset or a person is correctly listed as a human step and BLOCKED, and the subagent reports no point where it had to guess.
