# Building and Publishing a Quest Release

Overlay for `app-development:releasing.md`. Read that first; this file adds only what is Quest-specific.

Section numbers match the general file's, so `§N` means the same section in both. A Quest app is a sideloaded APK
unless the owner has decided on store distribution; the store path was never exercised on the reference project and is
marked **UNVERIFIED** below. What matters most here is that a Quest app often holds data on the headset that an
uninstall deletes, so signing and application id mistakes cost data, not only time.

**Contents:** [1 · Version single-sourcing](#1--version-single-sourcing) ·
[2 · Tag-triggered release builds](#2--tag-triggered-release-builds) ·
[3 · Signing and application ids](#3--signing-and-application-ids) ·
[4 · Repo hygiene that only breaks on CI](#4--repo-hygiene-that-only-breaks-on-ci)

Confidence labels: **verified** means it ran during the reference project (a Quest 3 mixed-reality app, built 2026-12-12/13).
**UNVERIFIED** means it comes from Unity or Meta documentation, or is a recommendation no release ever exercised.

---

## 1 · Version single-sourcing

The two Android version fields are the same pair as on a phone: `bundleVersionCode` (an integer the system compares)
and `bundleVersion` (the text people read). In Unity they live in `ProjectSettings/ProjectSettings.asset`
(`AndroidBundleVersionCode`, `bundleVersion`) and are set by `PlayerSettings.Android.bundleVersionCode` and
`PlayerSettings.bundleVersion`.

- **Declare the version in one place and write both fields from it in the build method.** The shipped
  template only sets `bundleVersion` from one constant, `QuestBuildConfig.BundleVersion` in `ProjectSetup.cs` (marked
  TODO), and derives no code. The recommended form, **not yet in the templates**, is a `VERSION` file (or that one
  constant) read by the build method, which sets `bundleVersion` and derives
  `bundleVersionCode = major*10000 + minor*100 + patch` before `BuildPlayer`.
  **Why:** a hand-typed pair drifts, and a drifted pair is invisible: the headset compares the code, people read the
  name. **UNVERIFIED:** the reference project edited both by hand; the derived form is the general skill's rule applied
  to Unity.
- **Never lower `bundleVersionCode`.** A lower code installs only as `INSTALL_FAILED_VERSION_DOWNGRADE`, and
  `adb install -d` works only for debuggable apps. On a retail Horizon OS a release APK cannot be downgraded.
  **Why:** the only way back is an uninstall, which deletes the app's data on the headset (§3).
- **Also write the version into the build stamp** (`references/project-setup-and-build.md` §9: git short hash,
  `+dirty`, UTC time) and have the app log it once at start. **Why:** a logcat line or a pulled session then names the
  exact build, which is the Quest equivalent of the release tag matching the artifact.
- **Put the stamped version in the artifact gate (recommendation; no shipped script does it yet).**
  `scripts/install-and-launch.ps1` runs `aapt2 dump badging` but reads only the package id from it, and
  `unity-build.ps1` reads permissions and the manifest tree, not `versionName`. Add a check that compares
  `versionName` and `versionCode` from badging with the `VERSION` file and the tag, and fails on a mismatch. Do not
  warn. **UNVERIFIED:** not exercised on the reference project.
- **Companion apps (a PC tool that reads the headset's data) read the same `VERSION` file.** **Why:** the pulled data
  format and the reader must match; two versions in one release is undiagnosable.
- With parallel sessions the coordinator owns the version and the APK build (`references/lifecycle.md`,
  `app-development:parallel-development.md` §4). Workers never edit `VERSION`.

Write down in `CLAUDE.md` where the version lives. A later session that guesses will add a second mechanism.

---

## 2 · Tag-triggered release builds

**A hosted CI runner cannot build a Quest APK by default.** The build needs a licensed Unity Editor with the Android
module, and licence activation is a human step (`references/toolchain-windows.md` §3). Unity's own build action and a
licensing server or a Pro or Plus seat can do it; whether Unity Personal terms allow that is the owner's ruling
(`references/engine-and-licensing.md`). **UNVERIFIED:** the reference project never built in CI.

So the working release path today is a local one, run by the coordinator on the build host:

```powershell
git status --porcelain                       # must be empty: release-candidate APKs come from a clean tree
pwsh scripts/unity-build.ps1 -Build          # release APK, artifact gate, build marker
pwsh scripts/install-and-launch.ps1 -ApkPath <apk path printed by the build>   # installs, launches, waits for the ready marker
git tag v<version>; git push origin main v<version>
```

- **Tag after the build passes, not before,** and tag the commit the APK was built from (the build stamp names it).
  **Why:** a tag with no matching APK is the same silent mismatch as §1.
- **`git push` does not push tags;** push the tag by name. Never push more than three tags at once if a workflow is
  tag-triggered (`app-development:releasing.md` §2).
- **Attach the APK to the release only if the owner says so.** An APK built from a camera or room-scanning app is not
  sensitive in itself, but the reference app's build is signed with the owner's key and carries a build stamp with
  commit and time; attach it to a private release by default.
- **The gate is `scripts/unity-build.ps1`'s APK checks, not a separate CI step:** required and forbidden permissions
  (`aapt2 dump permissions`), `android:debuggable` false, forbidden dex markers
  (`references/project-setup-and-build.md` §10). The build method also prints `development=False` in its marker, but
  the wrapper does not compare it; the `debuggable` check is what catches a Development Build. A gate that warns is not a gate. Do not add `|| true`.
- **If a CI workflow is added later**, give it only what is true without the Editor (Python and `dotnet test` on the
  shadow project, the privacy scan). **Why:** a green CI that skipped the Unity build is worse than no CI when people
  read it as "the release builds".

---

## 3 · Signing and application ids

**The rule that costs data when broken:** an app that holds data on the headset (captures, sessions not yet pulled)
must keep the same signing key and the same application id across every update. A different key gives
`INSTALL_FAILED_UPDATE_INCOMPATIBLE`; the only fix is to uninstall, which deletes the app's external files.

- **Never change the signing key, uninstall, or `pm clear` on a data-holding app.** `scripts/install-and-launch.ps1`
  uses `adb install -r` only, refuses to continue on `INSTALL_FAILED_UPDATE_INCOMPATIBLE` and says why, and refuses to
  install over data that has not been pulled (`scripts/quest-pull.ps1` writes the ledger it checks). A signing change
  needs the owner's typed OK after the data is pulled and verified (`references/permissions-and-data.md` §4, the
  ledger in §6).
- **Decide the key before the first APK a person installs.** Two options, decide with the owner:
  - **The Unity debug keystore** (Unity's default when nothing is configured). **Verified** for probes and the first
    sideloaded builds of the reference project. It is fine for a personal sideloaded app, but it lives in the user
    profile of one machine: losing the machine loses the key, and a second build host signs with a different key.
  - **A project keystore** created once, kept outside the repository, with its password in the owner's password
    manager. Needed before a second build host, before sharing the APK with other people, or before any store
    submission. **UNVERIFIED:** not exercised on the reference project.
  Either way, record the certificate fingerprint (`apksigner verify --print-certs`, or the `aapt2`/`keytool` output
  the gate prints) in the handoff doc and compare it at every release. **Why:** drift is silent until the install fails.
- **Never commit a keystore, `.ulf` or `.alf` licence file, PEM private key, or passwords.** Keep one guard over all
  tracked files in the pre-commit hook and in CI: block `*.keystore`, `*.jks`, `*.p12`, `*.ulf`, `*.alf`, Java keystore
  magic bytes and `-----BEGIN ... PRIVATE KEY-----`. **Why:** a public repository leaks them permanently.
  **Verified** as a guard in the reference project (`templates/pipeline/idscan.py` carries the rules).
- **Keystore credentials come from the environment or Unity's keystore fields set by the build method,** never typed
  into a committed `ProjectSettings.asset`. Check `ProjectSettings/ProjectSettings.asset` for `AndroidKeystoreName` and
  `keystorePass` fields before the first commit.
- **Distinct application ids for variants.** The build method (`templates/unity/Editor/BuildScript.cs`) builds three:

  | Variant | Application id | Build type | Use |
  |---|---|---|---|
  | Data-holding app | `com.example.app` | Release, never Development | The real install |
  | Desk-only | `com.example.app.dev` | Development Build | Editor-side debugging with no real data |
  | Throwaway | `com.example.app.throwaway` | Release, own label | Experiments, uninstall-dialog tests, feasibility probes |

  **Why:** a different signature or policy under the real id would collide with the data-holding install and force an
  uninstall. The build method saves and restores `applicationIdentifier` and `productName` around `BuildPlayer`.
- **A Development Build never carries real data.** Meta XR Core SDK 210 injects Meta XR Operator into Development
  Builds, which brings `INTERNET`, `FOREGROUND_SERVICE_MEDIA_PROJECTION` and `debuggable` into the manifest
  (**verified in package source and the AAR manifest**, core-210.0.0, 2026-12-12; no Development Build was built; details
  and the neutralisation in `references/project-setup-and-build.md` §8).
  `templates/unity/Editor/BuildGuard.cs` refuses `BuildOptions.Development` for the data-holding id, and the artifact
  gate fails a release APK that is debuggable or has a forbidden permission.
- **The variants install side by side, which is the point.** An agent testing the uninstall dialog or a destructive
  flow uses the throwaway id, confirms the target with `adb shell pm list packages` and the label, and never touches
  the real id.
- **Store distribution is UNVERIFIED.** A Horizon Store submission needs, at least, a developer account, an
  application registered in the developer dashboard, a store-compatible target API level and manifest, and Meta's
  content and privacy review. None of this was done on the reference project, so this skill cannot give steps. If the
  intake interview's distribution answer is "store", make the first plan milestone a read of Meta's current publishing
  requirements and record what was found in `references/platform-currency.md` style (date, source URL). Mark
  anything you cannot confirm.

---

## 4 · Repo hygiene that only breaks on CI

The general file's rules (`**/build/`, `.gitattributes`, executable bit) apply. Unity adds:

- **Git-ignore these and check that they are ignored before the first commit:** `Library/`, `Temp/`, `Obj/`, `Logs/`,
  `UserSettings/`, `Builds/`, `*.apk`, `*.aab`, `.utmp/` (native build scratch with absolute local paths),
  `Assets/Plugins/Android/AndroidManifest.xml` when the manifest is generated and post-edited, and the build-stamp
  resource and its `.meta`.
- **Commit `.meta` files for everything under `Assets/` and `Packages/`.** A missing `.meta` makes Unity generate a new
  GUID on the next machine and silently breaks prefab and scene references.
- **Pin line endings.** Add `.gitattributes` in the first commit. The reference project used `* text=auto`, `eol=lf`
  for `.cs`, `.asmdef`, `.md`, `.py`, `.json`, `.sh` and `.yml`, and `*.ps1 text eol=crlf` (**verified** as its file;
  it is the only configuration seen to work). A blanket `eol=lf` for PowerShell and a Unity-files-are-fine-as-LF
  claim are **UNVERIFIED**. Mark `*.apk` and `*.aab` binary, and keep per-file endings when scripting edits
  (`references/toolchain-windows.md` §10).
- **Scan the first commit for local identifiers.** Generated assets (`ProjectSettings/`, `Assets/Resources/*Settings.asset`,
  Meta runtime settings) can hold the Windows user name, absolute paths, LAN addresses, `cloudProjectId`, organisation
  ids and DevAgent tokens. `templates/unity/Editor/BuildGuard.cs` scrubs `DevAgentSettings` in memory;
  `templates/pipeline/idscan.py` scans tracked files. **Why:** **verified** that the scan was clean in the reference
  project only after the DevAgent scrub; before it, the settings asset held a LAN address and token.
- **Keep Editor logs outside the repo** (`scripts/unity-build.ps1` writes them under `%LOCALAPPDATA%`). **Why:** they
  contain absolute local paths.
