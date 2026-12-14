# Permissions and Data on Quest

Standalone Quest reference: which permission strings a
Quest app declares and requests, how the permission dialog behaves in a headset, how to test the denied path without a
person, where data lives on the headset, how to get it off without losing it, and how to keep headset data (it describes a
home) out of git and out of the agent conversation. The general doctrine in brief: classify every permission as essential or
enhancing, write a degradation contract for each denial, and give a permanently denied permission a visible route. Where it
differs from phones: on Quest, request once at launch rather than in context, because the dialog steals focus (section 2).
This file adds what Horizon OS and a headset change.

**Confidence labels** as in `references/meta-sdk-gotchas.md`: build-verified, doc-cited, or **UNVERIFIED on device**. Almost
every device-behaviour claim here was designed and unit-tested without a headset run; the unverified items are listed in
section 9 so a first headset session can settle them.

**Contents**

1. [Permission strings and Unity ids](#1-permission-strings-and-unity-ids)
2. [Requesting at launch; the dialog steals focus](#2-requesting-at-launch-the-dialog-steals-focus)
3. [Testing the denied path with pm revoke](#3-testing-the-denied-path-with-pm-revoke)
4. [Never destroy data on the headset](#4-never-destroy-data-on-the-headset)
5. [Storage, atomic writes, crash-safe sessions](#5-storage-atomic-writes-crash-safe-sessions)
6. [Getting data off: pull, ledger, verify](#6-getting-data-off-pull-ledger-verify)
7. [Keeping headset data out of git and out of the conversation](#7-keeping-headset-data-out-of-git-and-out-of-the-conversation)
8. [Camera images and scene data are household data](#8-camera-images-and-scene-data-are-household-data)
9. [Open questions](#9-open-questions)

---

## 1. Permission strings and Unity ids

| Feature | Permission | When granted | Notes |
|---|---|---|---|
| Scene / MRUK rooms, environment depth | `com.oculus.permission.USE_SCENE` | runtime | Unity id via `OVRPermissionsRequester.ScenePermission` (Core `Scripts/OVRPermissionsRequester.cs:97`). Denied: zero anchors, no error |
| Passthrough camera frames | `horizonos.permission.HEADSET_CAMERA` | runtime | `OVRPermissionsRequester.PassthroughCameraAccessPermission` (`:107`). Denied: the camera waits forever. The generator adds it when `isPassthroughCameraAccessEnabled` is true and passthrough support is not None (`OVRManifestPreprocessor.cs:1186-1192`, build-verified); Meta's page says Unity 6 drops it on upgrade (doc-cited), so regenerate and assert it after every upgrade and build. Add by hand only if the flag is off or a build shows the generator failing |
| Spatial anchors | `com.oculus.permission.USE_ANCHOR_API` | install time | added by Core when anchor or scene support is on |
| Boundary suppression | `com.oculus.permission.BOUNDARY_VISIBILITY` | install time | works only while passthrough renders; skip it in feasibility probes |
| Hand tracking | `com.oculus.permission.HAND_TRACKING` | install time | optional |
| Wi-Fi / BLE scanning | see `references/meta-sdk-gotchas.md` section 12 | runtime | UNVERIFIED on device |

Use the `OVRPermissionsRequester` properties, not hard-coded strings. Check `Permission.HasUserAuthorizedPermission` before
asking. A generated manifest for a Quest 3 scene, passthrough and camera app also carries `android.hardware.vr.headtracking`
(required), `com.oculus.feature.PASSTHROUGH`, the `horizonos:uses-horizonos-sdk` tag (`xmlns:horizonos="http://schemas.horizonos/sdk"`,
`minSdkVersion` 74, `targetSdkVersion` the current level), activity category `com.oculus.intent.category.VR`, and meta-data
`com.oculus.vr.focusaware=true`, `com.oculus.supportedDevices`, `unityplayer.SkipPermissionsDialog=false`.

**Never request `android.permission.CAMERA` for the passthrough cameras.** Meta's native docs say either works for the
Camera2 route, but the Unity component checks `HEADSET_CAMERA`, and `CAMERA` also exposes the avatar cameras. Least
privilege and component compatibility agree.

**Forbidden in a privacy-first, local-only build** (assert these absent from the finished APK, not from the source
manifest, `references/project-setup-and-build.md`): `android.permission.INTERNET`, `CAMERA`, `RECORD_AUDIO`,
`WRITE_EXTERNAL_STORAGE`, `FOREGROUND_SERVICE_MEDIA_PROJECTION`, `com.oculus.permission.IMPORT_EXPORT_IOT_MAP_DATA`, and
`android:debuggable`. Also assert `allowBackup="false"` and a permission count equal to the number you expect. **Why:** Meta
packages and merged plugin manifests add `uses-permission` entries (one project's build had 11 injected); an AAR dependency can
add more; the manifest cannot be trusted by reading source. Meta also prohibits some permissions for the store; the final
APK manifest is what counts, even when sideloading.

**Classify under the doctrine, then cost it in a headset.** Scene and camera permissions are usually essential to a scanner
and enhancing to a game; decide per feature. The wearer cannot easily reach Settings with the headset on, so the denied path
must say what to do and where (section 2), and a permanently denied permission needs a route (the headset's app permission
settings, **UNVERIFIED on device**: path and whether "do not ask again" blocks a repeat).

## 2. Requesting at launch; the dialog steals focus

**Rule: request every runtime permission the session needs once, at launch, in one place, with one plain sentence per
permission before the OS dialogs. Do not start a feature while any dialog is open.**

**Why:** on Horizon OS a runtime permission dialog takes input focus. The app sees `OnApplicationFocus(false)` /
`OnApplicationPause` and `OVRManager.hasInputFocus == false`. If your lifecycle ends a run on focus loss (it should, for
the headset-removed and system-menu cases), the first Start press after install ends immediately as "app paused"; in the
reference app the end line read like the protocol's "done" cue and the operator took it as success.

- One component owns permissions (a `PermissionGate`). Request the group together
  (`Permission.RequestUserPermissions` with several ids). Meta's text says requests of different routes should not be
  combined; verify the current wording before quoting it, and keep scene and camera in separate calls if the OS shows
  trouble.
- Keep a "permission pending" flag. While it is set, refuse to start any feature and say "Answer the permission dialogs".
  Offer an "Ask for permissions again" action.
- A feature that must request mid-run suppresses the focus-loss ending only while its own request is open, plus about 3 s of
  focused time after the answer. **Headset removal and destroy are never suppressed.** Write the denied path as a first-class
  outcome, not an error.
- Any run that does not complete says **NOT DONE: <reason>. <what to press to run again>**; reserve plain "Done" for a normal
  end. Never let the text of a failure resemble the success cue.
- Missing permissions fail quietly (section 1), so give **each sensor stream its own timeout** and a visible reason on
  screen and in the log. Depth and the camera wait forever; scene loads return empty; EDM's warning is compiled out of
  release builds; requests silently fail if a dialog is already open.
- **Count the timeout in focused time only.** A fixed 5 s wall-clock timeout (`Time.realtimeSinceStartup`) fires while the
  wearer is still reading the dialog. Use 5 s of time with input focus, plus a hard cap (60 s absolute), plus about 3 s grace
  after a result. On timeout mark the group `timeout`, fail with an explicit reason, and drop the group so an unanswered one
  cannot block starts forever. Treat the first result as final. The reference values (5 s, 60 s, 3 s) were chosen in design,
  not measured. Time the controller-wake wait the same way (focused time), and show "wake or pick up a controller" as a live
  condition, not a latched error.
- Which thread Unity's `PermissionCallbacks` (granted, denied, denied-and-do-not-ask-again) run on is not documented; lock
  the shared state defensively.
- **UNVERIFIED on device:** whether the frame loop keeps running while the dialog is open (if it is suspended, an adb stop
  broadcast may not reach the app); whether Horizon OS shows a dialog at all for each permission or auto-grants some; the
  Settings path to re-enable a permission.

Wording rules for the explanation panel and denied states are in `references/headset-ux.md` (permissions UX).

**The degradation contract on Quest** (general form: the Android skill's `permissions-storage-cloud.md`, "The degradation
contract"). For every **enhancing** permission a denial must produce all four, and three of four is a defect:

1. **The surrounding workflow still completes** without that sensor (a capture with no depth still saves).
2. **A visible, honest statement of what is missing and why**, on the panel and in the log, never a blank value or a
   plausible default.
3. **A control in the same panel that asks again**, for example "Ask for permissions again"; recovery never requires the
   wearer to find Settings with the headset on.
4. **No hidden, silently disabled or do-nothing control.** A start button that does nothing because a permission is denied
   is a defect; refuse with a sentence instead.

An **essential** permission that is denied lands on a panel that says what the app cannot do, why, and how to grant it, plus
a route to whatever still works (settings, export). **UNVERIFIED on device:** how a permanently denied permission is
re-enabled on Horizon OS (section 9 lists it).

## 3. Testing the denied path with pm revoke

A denied permission needs a real denied state, and `pm clear` would delete the data you are protecting. So, with the owner's
OK in chat for each change:

```powershell
Import-Module scripts/QuestCommon.psm1
$adb = Find-QuestTool adb   # never rely on PATH
& $adb -s $serial shell pm revoke com.example.app horizonos.permission.HEADSET_CAMERA
# drive the scenario: install-and-launch, then the start broadcast (references/testing-and-bugs.md)
# wait for the app's own permission timeouts to elapse before any stop broadcast
& $adb -s $serial logcat -d -s <TAG>          # expect the named reason, not zero placeholders
& $adb -s $serial shell pm grant com.example.app horizonos.permission.HEADSET_CAMERA
& $adb -s $serial shell dumpsys package com.example.app | findstr /c:HEADSET_CAMERA   # read the grant back (unfiltered output is thousands of lines)
```

**UNVERIFIED on device:** whether `pm revoke` works on `horizonos.*` and `com.oculus.*` runtime permissions on Horizon OS (it
is stock Android behaviour); stock Android may kill the app process on revoke, so expect a restart and re-launch.

Rules:

1. **Owner OK first, restore after, read it back.** Any device-setting change by the agent (`pm revoke` / `pm grant`,
   `settings put global ...`, the keep-awake broadcast) needs an explicit yes in chat. Read the earlier value first, restore
   it afterwards, read it back, and record before, during and after in the run's JSON. Never change the headset Location
   setting; that is the wearer's step.
2. **Never `pm clear`, never uninstall.** If the stop marker is missing 10 s after a stop broadcast, the frame loop is
   probably suspended under a dialog and a wearer must answer it (**UNVERIFIED on device**).
3. **What a pass proves:** the app named the stream and the reason, wrote no zero placeholders, and offered the recovery
   action. It does not prove the dialog wording or that a person can find the Settings route; that is a wearer step.
4. Keep-awake for a desk test with nobody wearing the headset: the proximity sensor otherwise sleeps the device and the app
   pauses. Use the `prox_close` broadcast
   (`com.oculus.vrpowermanager.prox_close`, undo with `prox_far`; the action string was recalled, not captured:
   **UNVERIFIED on device**, confirm it). This skill does not run `metavr` (`references/ecosystem.md` section 5).
   With nobody wearing the headset a permission request simply times out.
5. Broadcasts and command channel: `references/testing-and-bugs.md`.

## 4. Never destroy data on the headset

**Rule: deploy with `adb install -r` only. Never `adb uninstall`, never `pm clear`, never change the signing key of an app
that holds data.**

**Why:** the app's external files directory is deleted on uninstall, and on a data-holding app (scans, captures, sessions)
that directory can be the only copy until it is pulled. The reference app's capture sessions were the irreplaceable asset.

| Failure | Cause | Fix |
|---|---|---|
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | signing key differs | **stop and ask the owner.** The only fix is uninstall, which deletes the data. Pull first, then decide |
| `INSTALL_FAILED_VERSION_DOWNGRADE` | `bundleVersionCode` not higher | raise the version code. `--downgrade` works only for debuggable apps; retail Horizon OS rejects it otherwise |
| `unauthorized` | USB-debugging prompt not accepted | the wearer accepts "Allow USB debugging" in the headset (only appears with it on) |
| several devices | | pass `-s <serial>` on every command; a script exits non-zero when it is not given and more than one device is attached |

The install script (`scripts/install-and-launch.ps1`) enforces this with exit codes: it refuses to install over a running
session (`adb install -r` and `force-stop` both kill the process mid-write), refuses while unpulled data exists
(pull ledger, section 6), contains no uninstall or `pm clear` at all, and makes every override an explicit switch that needs the
owner's yes in chat: `-Force` (install over a running app), `-AllowUnpulled` (un-pulled data, exit 14), and for a dev-suffix
build only `-AllowDebuggable`, `-AllowPermission`, `-AllowDexMarker`. Never `reboot` or `kill-server` in a wireless-adb helper either.

Signing keys: create one debug and one release keystore once, back them up outside the repo, always sign with the same
key, keep keystores and Unity licence files in `.gitignore` and reject them in a content guard. **A key change on a
data-holding app forces the uninstall that deletes the data.** Probes and throwaway builds use a different `applicationId`
suffix (`.dev` for a desk build, `.throwaway` for a probe) and the debug keystore, so a different-signature or different-policy build never collides with the
data-holding install; the build script saves and restores `applicationId` and `productName`. For an uninstall-dialog test,
use a separate throwaway id with a distinct launcher label, confirm it with `adb shell pm list packages`, and tell the
wearer to uninstall only that entry. Details: `references/releasing.md`.

Set `android:allowBackup="false"` (custom manifests must set it; Core's `disableBackups` covers only its own) and consider
`android:hasFragileUserData="true"`, which asks the user before deleting data on uninstall. Write both in the manifest
post-processing step and assert them on the built APK. **UNVERIFIED on device:** whether `hasFragileUserData` shows a
prompt or keeps data on Horizon OS, and whether Meta Cloud Backup includes app data (check: a throwaway id plus the
wearer reading out the backup settings screen). Until measured, treat uninstall as destructive regardless.

## 5. Storage, atomic writes, crash-safe sessions

**Where.** Write app output under `Application.persistentDataPath`, which on Quest is `/sdcard/Android/data/<appId>/files/`
and is readable over adb. Raw capture files are written once and never edited in place; analysis writes only to a separate
`analysis/` folder. Keep `StatFs` free-space checks and the "storage floor" pause in `references/performance-and-stability.md`.
Delete on the headset only after the PC verified and wrote an acknowledgement; **never auto-delete for space.** Prefer
adb transfer to adding `INTERNET`: a release APK with no `INTERNET` makes "nothing leaves the house" provable, and a build
with it makes that unenforceable. Whether adb can read app-private storage on non-debuggable retail builds, and whether
`adb push` can write into `Android/data/<appId>/files` (needed to seed test data), are **UNVERIFIED on device**; confirm on
the target OS before designing around either, and fall back to an in-app export if needed.

**Atomic writes.** A crash, a battery pull or an OS kill mid-write must leave the old file or the new file, never a torn one.

1. Write a complete file as `<name>.tmp`, `Flush`, `fsync`, then `File.Move` (or `File.Replace` over an existing file).
2. Treat a leftover `.tmp` in a finished folder as a hard error, and a file with its final name as complete.
3. Logs and per-frame streams are append-only: flush every 1 s and `fsync` every 5 s. Binary files go to `.tmp` then rename.
4. **UNVERIFIED on device:** `File.Replace` atomicity on Android/Mono, and the cost of `fsync` on the main thread (do the IO
   off the main thread, `references/performance-and-stability.md`).

**Missing is empty, never zero.** In device logs write a missing value as an empty CSV field (never `0`, `NaN` or a
placeholder), count empties in analysis, and for a stream that did not start write a header-only file **plus** an explicit
"unavailable" event with the reason. A header-only file without that event means "ran and saw nothing". Free text goes in
JSON, not CSV. **Why:** it separates "not measured" from "measured zero", and a recovery reader can trust a file with its
final name.

**Sessions must survive a crash.** Write an initial manifest with `status: recording` at begin, checkpoint it, and seal to
`complete` only at the end. A folder still saying `recording` (process killed, battery died, app updated mid-run) is the
defined **unclean** state that host-side readers must handle: truncate a cut final line (including a UTF-8 multibyte
character cut in half, which crashed one companion reader) and skip it with a flag. Define the app-update rule (close the
open session with reason `app_update`; never append across app versions) and make sure a long pause is not an unresumable
dead end.

**`end_reason` is the truth, not the manifest status.** A manifest says `complete` for any end, so write an explicit
`end_reason` (one app's choice, adapt the names: `completed`, `user_stopped`, `permission_denied`, `stream_unavailable`, `tracking_lost`, `app_paused`,
`error`) with an `end_detail`, and have every reader check it before trusting a folder. A run that ended early or lost
records is BLOCKED with the reason, never PASS or FAIL. Name folders `<kind>-<UTC>`, one per button press, never reused, and
group a sitting under a run id (one app's format, adapt: `run-YYYYMMDD-NN`; the day is UTC, so `NN` resets at UTC midnight). Record the app commit,
SDK versions and the OS build string in every run.

**Verify tool.** Provide a verify command that fails when a manifest-listed file is missing, has another size or hash, or an
app-written file is unlisted; make analysis recompute every counter from the files and report mismatches against the app's
own counters. A lost file tail inside a stated tolerance is data loss to report, not a violation.

## 6. Getting data off: pull, ledger, verify

Pull over adb (USB or Wi-Fi) into a **data root outside the repo**, one run folder at a time:

```powershell
pwsh scripts/quest-pull.ps1 -Folder <kind> -Serial <serial> [-OutDir <outside the repo>] [-AllowRunning]
```

Output lands in `<OutDir>/<RunId>/<Folder>/<child>` (the run id is the middle path segment; default `OutDir` is
`%LOCALAPPDATA%/quest-app/<package>/pulled`). The script refuses while the app is running (a folder in use may be incomplete)
unless `-AllowRunning`, and records `<Folder>/<child>` in the ledger. What it does internally, as raw adb:

```powershell
adb -s $serial shell "cd /sdcard/Android/data/com.example.app/files/<kind> && find . -type f -exec stat -c '%s %n' {} +"
adb -s $serial pull /sdcard/Android/data/com.example.app/files/<kind>/<folder> "$DataRoot\<kind>\<run-id>\"
```

1. Require every listed file to exist locally with the same size; throw on any unparsable listing line.
2. Append the folder to an append-only **pull ledger** (jsonl) with a SHA-256 of the sorted `<size> <path>` listing, then
   verify per-file SHA-256 against the app's manifest before analysis.
3. **Never overwrite a local folder, never delete on the device.** Deletion is a separate, owner-approved, ack-gated step.
4. `scripts/install-and-launch.ps1` reads the ledger and exits non-zero (14) while a folder on the headset is not recorded
   there. The guard compares the folder's **current** device listing hash with the ledger entry, so a folder that grew after
   its pull is un-pulled again; it lists names under the data dir (`-GuardFolder` narrows it), and an unset `pullLedger` in
   `quest-app.json` exits 14. "Sessions not yet transferred" is a blocker for any uninstall or key change.
5. Pull only a finished folder: the script's guard is that the app is not running; with `-AllowRunning`, first wait for the
   app's `done` marker (up to about 5 s after a stop).

**Why:** `adb pull` can partially succeed, and the headset is the only copy until the ledger says otherwise. The listing
parser and ledger were tested on canned text; `stat -c` and `find -exec` on the Horizon OS toybox shell, Wi-Fi pull
throughput, and surviving a headset reboot are **UNVERIFIED on device**. A pull script that is only self-tested must say so
in its header.

**UNVERIFIED on device, pull and push:** that `adb pull` can read the app's external-files folder on a retail
(non-debuggable) build, that `stat` and `find -exec` exist in the shell, and that `adb push` can write into
`Android/data/<appId>/files` to seed test data. The first sitting confirms them (`references/meta-sdk-gotchas.md` section 8,
`references/testing-and-bugs.md` section 4).

Wireless adb (the USB-C port is usually busy charging): see `references/toolchain-windows.md` and `scripts/adb-wifi.ps1`.
Two relevant data points here: a cable to a PC can make the headset report a charger and pause a charger-sensitive run, so
**unplug USB and use Wi-Fi adb before any walking test**; and `tcpip` mode resets on headset reboot.

## 7. Keeping headset data out of git and out of the conversation

Treat everything the headset produces as **household data**: room geometry, camera frames, depth, poses, a Wi-Fi name, a
neighbour's device. The repo may go public and the conversation persists.

**Agent rules (hold for any app that records a space):**

- Do not bring headset screenshots, screen recordings, pulled files, UI dumps or logcat containing user data into the
  conversation, unless the owner OKs that specific file. Never open real images, textures or splats without a per-file OK.
- The agent reads **derived numbers and share-safe logs** only. Analysis commands run on the PC and print counts and
  statistics. Identifiers (SSID, BSSID, Bluetooth address, device names) stay in jsonl files in the data root; analysis
  prints counts only; the agent never opens those files.
- Log only counts, ids and status markers, never content. **Never put coordinates, labels, file paths, device ids or
  identifiers in logcat**, which is visible over adb and ends up in transcripts. Marker shape: `<TAG>|<event>|k=v`.
- Do not use Meta's in-Editor AI tools or XR Operator on a project that holds private captures
  (`references/meta-sdk-gotchas.md` section 13); they can send composited passthrough or entity lists to a cloud model.
  Hostile or accidental: a Development Build brings `INTERNET` and a media-projection service (the install script refuses
  it).

**Repository guard (pre-commit and CI):** `templates/pipeline/idscan.py` and a content guard ban capture-like extensions
(`.png .ply .glb .mp4 .apk .bin` and similar), banned directories, files over 1 MB, Meta scene-JSON keys (legacy `Rooms` /
`Anchors`, and the MRUK 210 protobuf-style keys `spatialEntities`, `locatableMETA`, `bounded3DMETA`, `semanticLabelMETA`,
`triangleMeshMETA`), CSV headers with capture-stream columns, keystores and Unity licence files; with a short allow-list for
synthetic fixtures. Add global `.gitignore` patterns for the same. **Why:** the MRUK 210 JSON uses protobuf-style keys that
a naive filter built for the legacy shape misses. Never commit Meta package fixtures (licence); author synthetic rooms.

**Ground truth files** (laser or tape measurements) are written by the human or the PC, never the app. Keep the principle;
the columns are one app's choice, adapt them: `id`, `role`,
`kind`, `instrument`, `measured_m`, `entered_as`, `ref_a`, `ref_b`, `offset_m`, `entered_utc`, `note`; tag each row
calibration or validation and never let validation rows feed optimisation; reference walls by anchor UUID, and a row that
cannot be resolved is "not measured", never matched by guess.

## 8. Camera images and scene data are household data

- Camera frames and depth show the inside of a home and the people in it. Depth and camera need no network to be a privacy
  problem: the risk is the headset file, the pulled file, the screenshot and the log.
- **Declare the data model in the spec** (Phase 1): what is captured, where it lives (headset path, PC data root), how it
  gets off (adb pull, no `INTERNET`), who can read it, how it is deleted, and what the app does not control: OS telemetry,
  "Enhanced spatial services", Wi-Fi geolocation, Meta Cloud Backup (`references/meta-sdk-gotchas.md` section 11). Scope every
  "local-only" claim to what the app controls.
- Say plainly in the app and the README what a person must check in headset settings (Enhanced spatial services off, backup
  state); do not try to toggle them from code. Close Meta's welcome window without signing in on a build host, untick
  analytics and crash reports in Unity Hub, and answer firewall prompts with Cancel (`references/toolchain-windows.md`).
- The release gate is the APK: `aapt2 dump permissions` and `aapt2 dump xmltree` show no `INTERNET`, no `debuggable`, the
  expected permission count and `allowBackup="false"`; a dex string scan finds no analytics or crash-reporting SDK and no
  `com/meta/agenticxr`; a scan of assets finds no LAN address or token (`references/project-setup-and-build.md`). Expected
  result line: `PASS manifest <pkg>: <n> permission(s), debuggable=<x>`; the absence of `INTERNET` is a forbidden-permission check
  that fails the run (`FAIL manifest ...`), not a phrase in that line (`references/project-setup-and-build.md` section 10).
- Privacy that people can see (`app-development:product-ux.md` §9): an indicator while capturing, a way to delete a
  session in the app after it has been pulled, and the words in `references/headset-ux.md`.

## 9. Open questions

All **UNVERIFIED on device** unless noted; a first headset sitting should settle them and write the answers into the ledger.

- Whether each runtime permission shows a dialog on Horizon OS, whether "do not ask again" blocks a repeat, and the Settings
  path to re-enable. Which thread permission callbacks run on.
- Whether the frame loop keeps running under an open dialog (decides whether an adb stop broadcast reaches the app).
- Whether `hasFragileUserData` prompts or keeps data on uninstall; whether Cloud Backup includes app data.
- Whether adb can read app data on non-debuggable retail builds, whether `adb push` can write into `Android/data/<appId>/files`,
  and whether `stat -c` and `find -exec` exist on the Horizon OS shell.
- `File.Replace` atomicity on Android/Mono; whether non-main threads keep running while the app is paused (decides whether a
  background seal after `OnApplicationPause` can finish).
- Whether a USB cable, powered strap or power bank counts as `Charging`.
- Whether SDK or OS telemetry produces network egress (observe at the router, `references/meta-sdk-gotchas.md` section 11).
- Wi-Fi and BLE permission dialogs and results (`references/meta-sdk-gotchas.md` section 12).
