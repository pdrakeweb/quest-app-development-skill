# Auditing, Testing, and Fixing Bugs on Quest

Overlay for `app-development:testing-and-bugs.md`. Read that first; this file adds only what is Quest-specific. Section numbers match the general file, so `§N` names the same topic in both. Sections the general file fully covers (1b, 2b) have no entry here. `§3f` is Quest-only: the feasibility probe.

There is no Quest emulator. Every claim about sensors, permissions, focus, tracking, thermals or what the wearer sees needs a headset and a person wearing it. This file is mostly about doing as much as possible without one, and about being exact on what that cannot prove.

**Confidence labels.** Marked **build-verified** means an APK was built and the check run on the host. Marked **UNVERIFIED on device** means no headset ran it yet; the entry says what would verify it. The reference app (a whole-house scanner) built, unit-tested and audited its device tooling before any headset was attached, so most device mechanics below are in that second state.

**Contents**

1. [Quest defect classes](#1--quest-defect-classes)
2. [Fixing findings: one editor, one headset](#2--fixing-findings-one-editor-one-headset)
3. [Test plans without an emulator](#3--test-plans-without-an-emulator)
   - [3 rigs](#rigs-what-each-can-and-cannot-prove)
   - [3a scripted journeys: the log marker and the command channel](#3a--scripted-journeys-the-log-marker-and-the-command-channel)
   - [3b screenshots and recordings](#3b--screenshots-and-recordings)
   - [3c the real thing beside the fake](#3c--the-real-thing-beside-the-fake)
   - [3d what the host proves, what needs the headset](#3d--what-the-host-proves-what-needs-the-headset)
   - [3e wording tests](#3e--wording-tests)
   - [3f the feasibility probe](#3f--the-feasibility-probe-m0)
4. [Real-hardware bug reports](#4--real-hardware-bug-reports)
5. [UI review](#5--ui-review-in-a-headset)
6. [Verify the artifact: Quest rows](#6--verify-the-artifact-quest-rows)

## 1 · Quest defect classes

Add these to the audit prompt beside the general classes. Each is a place where code compiles, tests pass and the headset still misbehaves.

- **Hang risks** are frame-time misses here, not ANRs. A main-thread file write, `fsync`, JPEG encode, JSON parse of a large scene or blocking GPU readback drops frames, and dropped frames in a headset are felt by the wearer as discomfort. See `references/performance-and-stability.md`.
- **Permission-shaped dead controls.** Quest permissions are runtime prompts that take focus away from the app (`references/permissions-and-data.md`). Check: is every permission requested from the feature that needs it, is the not-granted path reachable by a wearer, and does a control that needs a denied permission say why?
- **Silent sensor loss.** A sensor stream that never started, was denied, or lost tracking must say so with a reason, not log zeros. Grep for default values (`0`, `NaN`, empty string) written where a measurement was expected. **Why:** a zero-filled column looks like a measurement and corrupts every later analysis.
- **A ready marker emitted despite a failed start.** The app prints its ready line before startup finished, so the automated launch check passes a broken app (see §3a).
- **Unity lifecycle methods with arguments.** `Start(Foo x)` compiles clean, then Unity logs `Script error ... can not take parameters` and never calls it. The build wrapper must fail on `Script error` lines; also grep:
  ```
  grep -rnE "\b(Awake|Start|Update|LateUpdate|FixedUpdate|OnEnable|OnDisable|OnDestroy|OnGUI|Reset)\s*\([^)]" Assets --include=*.cs
  ```
  **Why:** the app's startup method would never have run on the headset, and the ready marker would never have appeared. Build-verified.
- **Two consumers of one queue.** A base class that drains and discards a pose or command queue before the owner reads it starves the owner silently. One owner per queue; the adapter should fail loudly if a second consumer drains in the same frame. **Why:** found by audit; a session's pose log stayed empty while the code looked right.
- **Callbacks after teardown.** GPU readbacks, camera frames and Java callbacks that arrive after the owner is disposed. Guard with a disposed flag or a generation counter. Never `Release()` a ComputeBuffer with readbacks in flight.
- **JNI from a managed worker thread** without `AndroidJNI.AttachCurrentThread`. Route worker-thread logs to a main-thread queue. **UNVERIFIED on device** whether a missing attach aborts; Unity's documentation says a custom thread must attach first.
- **Data that outlives the install.** Anything the wearer cannot recreate (a scan, a capture, Space Setup) must be on the pull-and-verify path before any step that can delete it (`references/permissions-and-data.md`). An install, uninstall or `pm clear` step that does not check is a **Critical** finding.
- **A broadcast that did nothing.** `am broadcast` exits 0 whether or not anything consumed it. Any test step driven by broadcast must be confirmed by a marker line (§3a).
- **Privacy leaks into logs.** Logcat, screenshots, UI dumps, run reports. Coordinates, labels, file paths, device identifiers, network names and Bluetooth addresses never appear there. Grade as **Critical** for an app that holds household data.
- **Platform-currency breakage:** `references/platform-currency.md` lists what changed in the pinned SDK. Two examples: the `Auto` internet setting adding `INTERNET` (build-verified, 2026-12-12) and the manifest dropping `HEADSET_CAMERA` on an upgrade (doc-cited from Meta's Passthrough Camera Access page, not observed in the reference app). Treat a regression there as **High**: the guard fails open.

For the `CATEGORY` field in the block format use `Crash|Hang|Memory leak|Lifecycle|Architecture|Security|Privacy|Broken functionality|API misuse|Build|Silent sensor loss`.

## 2 · Fixing findings: one editor, one headset

The scoped-parallel-subagent pattern holds, with two Quest constraints on top of "disjoint file lists":

- **Fix agents do not run Unity.** One editor can open a project; a second one fails or corrupts the lock. Give each fix agent a way to prove its fix without the editor: the shadow `dotnet test` project (§3d), a `pytest` run for a PC companion, or the script self-tests. The coordinator runs Unity compile and EditMode once after the fixes land (`references/parallel-development.md`).
- **A fix that can only be verified on the headset is queued for a wearer session, not marked done.** Write the finding into the next wearer batch (§3, "batch device questions") with the step that proves it.
- **Revert the scene after a batch run.** Unity batchmode setup and build rewrite the scene asset. `git checkout -- <scene>` after every run, and tell fix agents to do that and nothing wider.

## 3 · Test plans without an emulator

The general file's scenario block and `BLOCKED if:` line apply unchanged. What changes is which rigs exist and what a human has to do.

### Rigs: what each can and cannot prove

Name every rig in `tests/README.md` and tag each scenario with the rig it needs. A scenario needing a rig you do not have is **BLOCKED**, never FAIL, and never satisfied by a weaker rig.

| Rig | Proves | Cannot prove |
|---|---|---|
| **Shadow `dotnet test`** (pure logic compiled outside Unity) | Parsers, state machines, panel text, maths, file formats, timing rules, `.NET`-level behaviour | Anything touching `UnityEngine`, Meta SDK, Android, permissions, focus, frame time; Mono/IL2CPP behaviour that differs from .NET (for example number formatting) |
| **Script self-tests** (`-SelfTest` on canned logs and manifests) | The build wrapper, manifest check, dex scan, exit codes and parsers work on known input | That the real tools output that shape (§3c) |
| **Unity EditMode** (batchmode) | Platform glue that needs the engine but no device: serialisation, asmdef rules, static audits (for example "every watched API line carries a verified or UNVERIFIED note"), build-time asserts | Play-mode behaviour, sensors, anything on the headset |
| **PC companion tests** (pytest or similar on synthetic captures) | The analysis side of the product | The capture side |
| **Meta XR Simulator** (standalone, Quest 3 profile) | Scene loading, anchors, environment depth and controller flows without a headset (doc-cited, not run in the reference app) | Passthrough Camera Access (explicitly unsupported), the Android layer: permissions, JNI, adb, Java plugins. Its own telemetry was not checked; check before using it on a privacy-bound project |
| **MRUK spatial-testing rooms** (in the Unity Test Runner) | Scene-dependent code against a loaded room without Space Setup | Real room geometry. Treat as a test fixture only; **never copy Meta's fixture data into a public repo**: generate synthetic rooms instead (MRUK loads scene JSON from a string) |
| **Desk headset** (standalone APK, nobody wearing it, kept awake) | Install, launch, ready marker, startup errors, manifest as installed, scripted commands, deny-path via `pm revoke`, pull and verify | Anything needing focus or presence: permission dialogs, passthrough on a face, tracking, boundary, comfort |
| **Wearer sitting** (a person wears it, an agent drives adb) | Permission dialogs, Space Setup state, tracking quality, boundary reaction, walking captures, what the wearer sees and feels | Soak and thermal beyond the sitting; long-term drift |
| **Over Link or in the Editor** | Fast iteration on rendering and input | Standalone behaviour. Space Setup cannot run over Link. A pass over Link or in the Editor never counts for a standalone gate |

Report which rig produced each PASS. A line such as `PASS (shadow)` does not close a row that needs `desk headset`.

**What a human must do on a Quest** (write as numbered steps, never as something the agent simulates): activate the engine licence, accept SDK and driver licences, create the developer organisation and accept its terms, verify the account, enable Developer Mode from the phone app (reported to fail on some 2026 builds with no workaround found: UNVERIFIED), turn on the MTP notification, accept the USB-debugging prompt in the headset with *Always allow*, install the Oculus ADB driver only if `adb devices -l` does not list the headset (`references/toolchain-windows.md`), put the headset on to answer runtime permission dialogs, run Space Setup, walk the route, press the controller buttons, take physical measurements, uninstall dialogs, and change headset OS settings such as Location. Gather these into one checklist and let `scripts/quest-preflight.ps1` report PASS/BLOCKED/FAIL per item, so the agent knows what is still missing and continues with the rest.

**Batch device questions into one sitting.** Wearer time is the scarce resource. Group probes by what they need (sunlight, a long run, a particular room) and by headset on/off, and hand the wearer one short script.

**Result vocabulary.** PASS, FAIL, BLOCKED (always naming the rig gap and what clears it). Add:

- A run that ended early, lost records or was paused by the OS is **BLOCKED with the reason**, never PASS and never FAIL.
- A characterisation-only probe is PASS when the data set is complete, FAIL when it ran but the data is unusable, BLOCKED when it could not run.
- Hardware acceptance is never PASS without evidence the wearer collected. An agent cannot give it.
- Keep `INFO` and `WARN` lines separate from the verdicts; the preflight in `scripts/` prints all five and has a `-Strict` mode that turns BLOCKED into a non-zero exit.

**Acceptance rows** carry: id, source, milestone, method (`automated` / `desk` / `wearer walk`), evidence location (a command or a report path) and status. Device rows hold numbers and verdicts only; raw data stays outside the repo.

### 3a · Scripted journeys: the log marker and the command channel

Quest has no UI dump to read and no taps to inject, so the two mechanisms that stand in for them are a **log marker protocol** (the app tells the agent what happened) and an **adb broadcast command channel** (the agent tells the app what to do). Both are build-verified as code; **neither has run on a headset in the reference app**.

**The marker protocol.** One fixed logcat tag, one line per event, pipe-delimited:

```
<TAG>|ready
<TAG>|startup|error=<text>
<TAG>|<event>|k=v k=v
```

Rules:
- Values formatted with the invariant culture, whitespace replaced by `_`.
- **Emit `ready` only after startup succeeded and the UI is up.** A failed start prints the `startup|error=` line, not `ready`. **Why:** a ready marker emitted despite a failed start let a broken app pass the automated launch check.
- Every warning or error that goes to a data file also gets a logcat line, and a test enforces it. **Why:** a review found warnings that existed only in files, invisible to the agent.
- Mark long operations with a start line and a done line (`probe_start`, `probe_done`). A start with no matching done for the app's pid means a run is in progress; the install script refuses to kill it. The two lines are named by `busyStartMarker` and `busyDoneMarker` in `quest-app.json` (`templates/quest-app.json.md`); **with no `busyStartMarker` configured, any running app counts as busy and is refused.**
- Every end of a run writes an `end_reason` (`completed`, `user_stopped`, `permission_denied`, `stream_unavailable`, `tracking_lost`, `app_paused`, `error`) and the agent reads it before trusting the folder. **Why:** the reference manifest said `complete` for any end, so a cut-short run looked finished. Show anything other than `completed` on the panel as `NOT DONE: <reason>`.
- A press that ends a run must not also start the next one.
- Never put coordinates, labels, file paths, device ids, network names or captured content in a marker.

Read markers scoped to the app: `adb logcat -d -v brief --pid=<pid>`. A plain relaunch resumes the app; to capture a clean repro run `adb logcat -c`, `adb shell am force-stop <pkg>`, relaunch, then read.

**The install-and-launch contract** (`scripts/install-and-launch.ps1`; the exit codes are the contract, they are not decoration):

| Exit | Meaning |
|---|---|
| 0 | Installed, launched, ready marker seen |
| 1 | A failed `-SelfTest` case, a bad config, or a bad argument (including a missing `-ApkPath`) |
| 2 | No headset (none, several and no serial, unauthorized, offline), or adb could not answer a `pm path` or `pidof` query (never read as "not installed" or "not running") |
| 3 | Install failed or refused (app mid-run, or signing key differs) |
| 4 | Launch failed (`monkey` did not inject its event) |
| 5 | No process within 20 s |
| 6 | No ready marker within 60 s, or the startup-error marker appeared first |
| 10 | Tools missing (adb, aapt2) or `-ApkPath` missing |
| 11 | APK unreadable or not the configured package |
| 12 | Manifest permission check failed |
| 13 | Forbidden-API (dex) check failed |
| 14 | Data on the headset not in the pull ledger (or not verifiable) |

The script header of `scripts/install-and-launch.ps1` is authoritative if this table drifts.

**UNVERIFIED on device** (the script has only canned-text self-tests; no headset run is recorded), each with its one-line verifier:

| Command the script relies on | Verifier |
|---|---|
| `ls -1 -p` | `adb shell ls -1 -p /sdcard/Android/data` shows a trailing slash on directories (if not, the data guard fails closed, exit 14) |
| `stat -c` and `find -exec` | `adb shell "cd <dir> && find . -type f -exec stat -c '%s %n' {} +"` prints `size name` lines |
| `pidof <pkg>` | empty output and exit 1 when the app is stopped, a pid when it runs |
| `monkey -p <pkg> -c android.intent.category.LAUNCHER 1` | prints `Events injected: 1` |
| `pm path <pkg>` | prints `package:` plus a path, or nothing when not installed |
 Besides the startup-error marker, the launch check also fails on `FATAL EXCEPTION`, `Fatal signal` and `AndroidRuntime` exception lines for the app's pid. A clean launch is still not proof the app works; if a Unity scene loads slowly, raise `-ReadyTimeoutSec` instead of retrying blindly.

It never runs `adb uninstall`, `pm clear` or reinstalls under another signing key (`references/permissions-and-data.md`). It asserts startup and the ready marker, **not** capture quality, tracking or permission dialogs.

**The command channel** (`templates/unity/Plugins/Android/CommandReceiver.java`, `templates/unity/Runtime/CommandChannel.cs`):

```powershell
adb -s $Serial shell am broadcast -a <app>.<ACTION> --es key value --ei duration_s 900
```

Design rules, each from an audit finding:
- Register the receiver **at app start**, not per feature. **Why:** the first design registered it inside individual probes, so an idle `start` broadcast vanished with no feedback.
- Show a persistent panel line if registration fails; a logcat line alone is not enough.
- The Java side queues each intent as text (action, an arrival stamp, `key=value` lines with backslash and newline escaped), caps the queue at a small fixed size and counts overflow. Exactly one C# consumer polls it every frame.
- **Drop entries older than about 5 s** with a visible log line. **Why:** queued stale commands replayed after a run ended.
- **Never let a malformed entry throw out of `Update`.** An empty key or an embedded newline once threw in the parser and failed a running probe. Log `cmd_malformed`, `cmd_dropped`, `cmd_ignored`, `cmd_overflow` and treat each as a failed command.
- Reject unknown variants; never default silently.
- **Verify every command by its effect marker (`ok=1`), never by the broadcast's exit code.**
- If two installed apps (a probe and a throwaway variant) register the same action names, close one before broadcasting.
- **UNVERIFIED on device:** whether a runtime-registered, exported receiver guarded by `android.permission.DUMP` receives `adb shell am broadcast` on Horizon OS; the intended check is the `<TAG>|cmd_receiver` registration line plus an effect marker. Also unverified: whether the frame loop keeps running while a permission dialog is open (if it is suspended, a stop broadcast may not reach the app).

**A wearer-less test protocol must be able to run.** A protocol that said "no wearer, the agent triggers by adb" could not work because runs could only start from the panel and idle broadcasts were dropped. If a test step needs no person, the start command must exist and work while idle. Taking the headset off ends a run (focus and presence), so the agent restarts it before the next step.

**Persistence scenario (UNVERIFIED on device).** For any app that stores user state: (1) the wearer creates N items; (2) the agent reads the `<TAG>|saved|count=N` marker; (3) `adb shell am force-stop <pkg>`, then relaunch; (4) the agent reads `<TAG>|loaded|count=M` and expects M = N; (5) the wearer confirms the items sit where they were left. Repeat with a headset power-off and a sleep/wake. Markers carry counts only, never coordinates or text. Never run "Clear physical space history" or `pm clear` as part of it (`references/meta-sdk-gotchas.md` §8).

**Keep-awake for desk tests.** With nobody wearing it the proximity sensor sleeps the headset and the app pauses. Meta documents a `metavr` route for this, which this skill does not run (`references/ecosystem.md` §5); use the plain-adb proximity broadcast (`prox_close`, undone with `prox_far`). **UNVERIFIED on device:** the exact action string (`com.oculus.vrpowermanager.prox_close` / `prox_far` was recalled, not captured); check it against Meta's scriptable-testing page before use, and restore it when done.

**Device-state changes need an owner OK in chat, a read of the earlier value, a restore and a read-back.** This covers `pm revoke/grant`, `settings put global ...`, keep-awake, and anything else that persists across sessions. Never change the headset Location setting; that is the wearer's step. Record before, during and after in the run record.

**Deny-path test at the desk** (with the owner's OK):

```powershell
adb -s $Serial shell pm revoke <appId> android.permission.<X>
adb -s $Serial shell am broadcast -a <app>.<START>        # start the feature
# wait for the permission-answer cap, then:
adb -s $Serial shell am broadcast -a <app>.<STOP>
adb -s $Serial logcat -d -s <TAG>                          # expect a named-stream, named-reason line, no zero placeholders
adb -s $Serial shell pm grant <appId> android.permission.<X>
adb -s $Serial shell dumpsys package <appId>               # confirm the restore
```

Never `pm clear`, never uninstall. If the stop marker is missing 10 s after the stop, the frame loop is suspended under a dialog and a wearer must answer it. **UNVERIFIED on device:** behaviour under a focus-taking permission dialog.

**Long runs: unplug USB.** A cable can make the headset count as charging, and a battery-aware capture treats that as a pause reason, so a 45-minute walk could pause for its whole length. Before any walking step use wireless adb (`scripts/adb-wifi.ps1`) and draw or confirm a boundary covering the route. **UNVERIFIED on device:** whether USB counts as charging on Quest. Whether a powered strap counts is a product question.

### 3b · Screenshots and recordings

A headset screenshot or recording of a home is household data. **Do not bring one into the agent conversation** unless the owner OKs that specific file. Consequences for testing:

- Visual checks of the headset UI are done by the **wearer describing or sketching** against a checklist, or by an OK'd screenshot, not by the agent pulling frames.
- For layout logic, test the pure part on the host: panel text length, line count, font-size floors, anchor positions as numbers.
- Where a render must be seen, render the world-space panel to a texture in an EditMode or Editor scene with synthetic content and look at that. It proves layout and wrapping; it does not prove legibility at distance.
- Never test with the wearer's real room imagery. Use a synthetic or a throwaway room.

### 3c · The real thing beside the fake

- **A synthetic scene next to the real room.** A hand-authored scene JSON fixture proves the parser; the real loader against a real room is a separate row that stays BLOCKED until a wearer sitting.
- **.NET next to Mono/IL2CPP.** `double.TryFormat("R")` and similar differ. Duplicate the few number-formatting and parsing tests as EditMode tests and run them once in the real editor.
- **Canned logs next to real logs.** The build wrapper's parser and the startup-error parser pass on canned text; the first real Editor.log and the first real logcat go into the next self-test as new canned cases. Self-test data stays synthetic: sentinel values (a MAC like `02:00:00:00:00:00`, test names), never real captures.
- **A guard never seen failing is not yet a guard** (general §6). Plant a violation for each of: manifest permission check (add `INTERNET`), dex scan (add a forbidden marker), unpulled-data refusal, running-app refusal, ready-marker timeout. Run it, see non-zero, remove it.

### 3d · What the host proves, what needs the headset

Write a one-test probe of any Meta or Unity API you depend on before code that depends on it. Then split the product by layer:

| Layer | Proven where |
|---|---|
| Domain logic in an asmdef with `noEngineReferences` (state machines, text rules, maths, CSV/JSON, timing) | Shadow `dotnet test`, in seconds, no licence, no editor lock. Worker worktrees can run it |
| Java pure logic (payload shaping, schedules) | A C# twin run on the same timelines, or a plain Java class with a `main()` self-check on a plain JDK. **Unity `-Compile` and EditMode do not compile `.java` plugins**; the first compile is the Gradle APK build |
| Platform adapters (pose, camera, depth, permission, storage) | Kept thin; compile and EditMode on the host; **behaviour on the headset only** |
| Build and manifest | `scripts/unity-build.ps1`, `aapt2` and dex scan on the APK |
| Rendering, comfort, tracking, thermals | Wearer sitting only |

In the reference app this split gave a large host-side suite (C# shadow tests and, for the PC companion, Python tests) and a smaller EditMode set passing in the real editor before any headset was attached; counts not re-checked. It proved the logic. It proved nothing about the headset, and the report said so.

Enforce the boundary with a test that fails on `using UnityEngine|Meta|Oculus` inside the domain folders, and with `LangVersion` in the shadow project matching Unity's C# (9.0) and `TreatWarningsAsErrors` on.

**Annotate every Meta or Unity API call** that the product relies on with `// verified: <package> <file>:<line>` (checked in the read-only `Library/PackageCache`) or `// UNVERIFIED <doc url>`, and add an EditMode audit test that fails when a watched call has neither. **Why:** authoring without a headset leaves many assumptions; the test keeps each visible until a compile or device run closes it. The reference app kept every watched site annotated this way (exact counts not re-checked).

### 3e · Wording tests

Panel and prompt text lives in the domain assembly as pure functions, so a shadow test can enforce the never-say list (`references/headset-ux.md`) and the length limits. A test that asserts every non-completed end renders `NOT DONE: <reason>` and every sensor-unavailable event renders a named stream and a reason belongs here. Separately, assert that estimated figures are labelled as estimates and measured figures as measured.

### 3f · The feasibility probe (M0)

**Quest only.** Before any product code, prove each sensor and each platform claim the product depends on with a **probe app** and a **protocol**. The reference app named this milestone M0: a throwaway-quality app with a panel of numbered probes, each producing a data folder and an end marker, run in wearer sittings, analysed on the PC, and judged against thresholds written before the run. Build-verified as an app; the sittings were BLOCKED for lack of a headset.

Write each probe with fixed fields:

| Field | Content |
|---|---|
| goal | What question it answers |
| setup | Physical set-up, OS settings, app build |
| steps, wearer | Marked **headset ON** or **headset OFF** |
| steps, agent | Build, install, broadcast, pull, analyse |
| outputs | Files and the end marker |
| analysis | The command, which prints numbers only |
| threshold | `PROPOSED` until the owner ratifies it; then fixed |
| gate row | Which spec gate this feeds |
| wearer minutes | So sittings can be planned |

Rules that came out of it:
- Tag engine-specific parts (`[Unity]`) so thresholds, file formats and analyses survive an engine change.
- Name folders `<probe>-<UTC>`, one per press, never reused; group a sitting under a run id such as `m0-YYYYMMDD-NN`. Record app commit, SDK versions and the OS build string in every run.
- Raw files are written once and never edited; analysis writes only to its own subfolder. Provide a `verify` command that fails on a missing, resized or unlisted file, and have analysis recompute every counter from the files and report mismatches with the app's own counters.
- Missing values are empty CSV fields, never `0` or `NaN`. Header-only file plus an explicit `unavailable` event means the stream did not start; header-only without one means it ran and saw nothing. Flush every second, `fsync` every five, write binary files to `.tmp` then rename so a final name means complete.
- Ground truth (a laser-measured distance, a tape mark) is written by the human or PC, never the app. Mark each row calibration or validation, and never let validation rows feed optimisation. A row that cannot be resolved is "not measured", never matched by guess.
- Do not request boundary suppression in a probe; record the OS reaction as evidence.
- Check durations in code against the protocol before the sitting. In the reference app one run was fixed at 5 minutes while the protocol asked for 15 and 45, so the evidence could not be produced; provide a command override (`--ei duration_s`) and tell the wearer which button ends a run.
- Observing what leaves the headset (router client log, or a capture on a PC hotspot) is a probe, not an assumption. **UNVERIFIED:** whether a Quest joins a Windows hotspot. Delete the raw capture after the summary. Service traffic from the OS is outside the app's control and must be worded that way (`references/permissions-and-data.md`).
- Test the uninstall dialog with a **separate throwaway application id** and a distinct Library label, never the data-holding app, and tell the wearer to uninstall only that entry.

## 4 · Real-hardware bug reports

The five-part structure in the general file stands. On Quest:

1. **Context** adds: headset model, Horizon OS build string (Settings, General, Software update), app build stamp and version (from the `<TAG>|build` line), rig (standalone sideloaded, never Link unless the report says so), which sensors were enabled, and whether USB or wireless adb was attached.
2. **Observations in order** come from two sources, kept apart: what the wearer saw and did (with times), and what the log says. The agent reads the log; it does not ask the wearer to read logcat.
3. **Diagnostics the reporter can run** are written as exact commands the agent runs with the headset attached, for example `adb -s <serial> logcat -d -v brief --pid=<pid>` and `adb shell dumpsys package <appId>`. For a repro: `adb logcat -c`, force-stop, cold start, act, read.
4. **Pulled data goes through the ledger.** Pull with `scripts/quest-pull.ps1`, which verifies by size listing and appends to a pull ledger; the agent reads derived numbers and share-safe logs only. Real images, depth frames, scene JSON and audio need the owner's OK per file. **UNVERIFIED on device:** that `adb pull` can read the app's external-files folder on a retail (non-debuggable) Horizon OS build and that `stat`/`find -exec` exist in the shell; the first sitting confirms both before any data depends on it. `adb push` into that folder (to seed test data) is likewise unverified.
5. **A pre-existing unrelated defect is proposed and waits** (general rule). This is especially firm for anything that touches stored spaces or data on the headset.

State the **derived numbers** in the report (counts, durations, percentages, drift in metres), never the content. A bug report that pastes a room layout is a privacy defect of its own.

## 5 · UI review in a headset

Screenshot-driven review does not transfer (§3b). Review in this order, and grade by severity as in the general file:

- **Text legibility and size** at the real viewing distance (numbers in `references/headset-ux.md`): the wearer judges, the agent checks the pure numbers (point size, line count, panel width).
- **Placement:** below the eye line, not blocked by the controllers, readable on the first glance after a recentre.
- **Interaction:** every control reachable by controller and by hands if hands are supported; a left-handed mapping works.
- **Focus loss:** what the panel says on return from a permission dialog, the system menu, a boundary warning or the headset being taken off (auto-pause table in `references/headset-ux.md`).
- **Safety:** passthrough always rendered during walking steps; nothing asks the wearer to walk backward or near stairs.

The default rating is **P1** for a defect that affects a moving wearer's safety or hides the reason a feature stopped; **P2** for legibility or placement; **P3** polish. An unverified UI claim is not a finding, it is a question for the next sitting.

## 6 · Verify the artifact: Quest rows

Add these to the general table. Every row has a script behind it, and the check passes on a good build and fails on a planted bad one (general §6).

| What lied | Symptom | The check |
|---|---|---|
| **Unity batchmode exit code** | Exit 0 or 1 regardless of compile errors; a project open in another editor fails with a lock message and no build | `scripts/unity-build.ps1` prints every distinct error of the current log (not just the first) and the lock state, and exits non-zero on compile errors, `Script error` lines, licence failure and lock |
| **`BuildResult.Succeeded`** | The build method returned but the APK is missing or stale | Delete the old output first; assert the APK exists after the build; call `EditorApplication.Exit(0/1)` on every path including `catch`; restore temporarily changed PlayerSettings immediately after `BuildPlayer` |
| **The APK's manifest** | A permission the code never asked for (`INTERNET` from the `Auto` internet setting, even with `forceInternetPermission` false), or a required one missing after an SDK upgrade (`HEADSET_CAMERA`) | `aapt2 dump permissions` and `aapt2 dump xmltree` on the built APK against the required and forbidden lists in `quest-app.json`. Some aapt2 versions print `xmltree` booleans as `(type 0x12)0xffffffff` / `0x0` instead of `true`/`false`; parse both forms, throw on anything else, and stop reading application flags at the first non-application element. Also assert `android:debuggable` is absent or false on anything that holds user data |
| **The dex** | A forbidden SDK present (analytics, crash reporters, attribution) | Scan `classes*.dex` read as Latin-1 for **slash-form type descriptors** (`com/google/firebase`, `com/unity3d/services/analytics`, `io/sentry`, `com/facebook/appevents`, `com/appsflyer`, `com/adjust/sdk`, `com/mixpanel`, `com/amplitude`). **Do not match dotted names:** every Unity 6 Android build contains the string `com.google.firebase.analytics.FirebaseAnalytics` in its own helper (a reflective lookup), so a dotted match is a false positive on a clean build. Fail if the APK has no `classes*.dex`. The dex scan covers Java only; managed IL2CPP code is not in the dex |
| **The Development Build flag** | A development APK ships with the agent bridge and a debuggable manifest | Refuse it in the build method for the data-holding app id and assert it again on the artifact |
| **`adb install` exit code** | Exit 0 with `Failure [...]` on stdout | Assert on `Success`; map `INSTALL_FAILED_UPDATE_INCOMPATIBLE` to a stop-and-ask, `INSTALL_FAILED_VERSION_DOWNGRADE` to raising `bundleVersionCode` |
| **`adb connect` exit code** | Exit 0 on failure | Judge by the text (`connected to`) and confirm state `device` in `adb devices -l` |
| **`adb pull` exit code** | Partial success | List files with sizes on the headset first (`adb shell "cd <dir> && find . -type f -exec stat -c '%s %n' {} +"`), compare every file locally, then ledger the folder with a hash of the sorted listing. Throw on an unparsable line. **UNVERIFIED on device:** that `adb pull` can read the app's external-files folder on a retail (non-debuggable) Horizon OS build, and that `stat -c` and `find -exec` exist in the shell; confirm both in the first sitting before any data depends on it. Pushing into that folder (to seed test data) is also unverified |
| **A ready marker** | Present in logcat from an earlier run | Scope the read to the new pid and clear logcat before launch |
| **A generated build stamp** | The second build is marked dirty by the first | The stamp file is gitignored and excluded from the dirty check with a `:(exclude)` pathspec; the APK's stamp line is what you check, not `git status` |
| **`-Compile` or EditMode run** | A `.java` plugin or a new file without its `.meta` is not exercised | A new file under `Assets/` needs its `.meta` committed; the first compile of Java is the APK build |
| **A setup method run twice** | OpenXR features not enabled the second time, or enabled only after a refresh | Make `ProjectSetup` idempotent, refresh features first, enable by id, and **assert the final state** before every build |

Add to the final checklist at Phase 6: the APK's version name and code, the build stamp line, the manifest verdict, the dex verdict, the signing certificate fingerprint against the one in the handoff, and the ready marker from a desk launch. A pass of all of them on the host is "the artifact is what we think it is". It is not "the app works on a headset".
