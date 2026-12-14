# Platform Currency: Pins, Naming, API Levels

The Quest toolchain moves in weeks: Unity patch releases, Meta SDK packages that jump a major number with each OS
release, Unity XR packages whose "latest" tag is not the newest minor. A cold session that scaffolds from memory
gets a project that does not resolve or does not compile. This file holds the dated pin set that was built and
installed end to end, how to re-verify every row from a primary source, how Meta names versions, and which API levels
go in the manifest.

**Contents**

- [1 · The pin set](#1--the-pin-set) - verified 2026-12-12
- [2 · How to re-verify](#2--how-to-re-verify) - Unity, Meta registry, Unity registry, the lock file
- [3 · What is not installed, on purpose](#3--what-is-not-installed-on-purpose)
- [4 · Version naming: SDK 2xx vs Horizon OS](#4--version-naming-sdk-2xx-vs-horizon-os)
- [5 · Android and Horizon OS API levels](#5--android-and-horizon-os-api-levels)
- [6 · What moved, and when to re-check](#6--what-moved-and-when-to-re-check)
- [7 · Plain English to numbers](#7--plain-english-to-numbers)

Toolchain install and the build wrapper are in `references/toolchain-windows.md`. Project setup by code is in
`references/project-setup-and-build.md`.

---

## 1 · The pin set

**Verified 2026-12-12.** This set resolved, compiled, was configured by an editor script and built a non-Development
APK in batchmode on a Windows host. It was not run on a headset at the time of writing: **UNVERIFIED on device**
means the pins build, not that every feature behaves on a given Horizon OS build.

| Thing | Pin | Notes |
|---|---|---|
| **Unity Editor** | **6000.3.30f1** (Unity 6.3 LTS), changeset `2fdaaa454674`, released 2026-12-03 | With Android Build Support, OpenJDK and Android SDK & NDK Tools. 6.3 LTS support runs to Dec 2027 per unity.com/releases/unity-6-releases (checked 2026-12-12) |
| `com.meta.xr.sdk.core` | **210.0.0** | Meta scoped registry, published 2026-12-02 |
| `com.meta.xr.mrutilitykit` (MRUK) | **210.0.0** | Same registry. Only if the app reads the room |
| `com.unity.xr.openxr` | **1.19.0** | Pin the minor explicitly (see the trap below) |
| `com.unity.xr.meta-openxr` | **2.7.0** | Needs openxr >= 1.18.0, arfoundation >= 6.6.0, compositionlayers >= 2.4.0, core-utils 2.6.0, management 4.7.0. Depth timestamps need >= 2.5.0 |
| `com.unity.xr.management` | **4.7.0** | In 4.7, use `XRGeneralSettings.settingsKey`; `k_SettingsKey` is obsolete |
| `com.unity.xr.arfoundation` | **6.6.0** | Registry also shows 6.7.1; 6.6.0 is what resolved and built |
| `com.unity.inputsystem` | **1.14.0** | |
| `com.unity.test-framework` | **1.6.0** | In the verified manifest; needed for `unity-build.ps1 -EditMode` (`references/project-setup-and-build.md` §12) |
| `com.unity.ugui` | **2.0.0** | In the verified manifest; world-space canvases need it with `com.unity.modules.ui` |
| `com.meta.xr.sdk.interaction`, `com.meta.xr.sdk.interaction.ovr` | 210.0.0, **optional** | Same registry. For interactive UI wiring (`hz-unity-meta-quest-ui`). Not built or verified in the reference project |
| Built-in modules added by hand | `com.unity.modules.animation`, `assetbundle`, `physics2d` | Core SDK 210 scripts reference those types. Without them the first compile fails with CS1069 |

**Full direct dependency list that resolved** (reference project manifest, read 2026-12-13): the rows above, plus the
built-in modules `androidjni`, `audio`, `imageconversion`, `imgui`, `jsonserialize`, `physics`, `ui`, `unitywebrequest`,
`unitywebrequestaudio` and `xr` (all `1.0.0`). Which of these Unity's new-project template already carries and which
had to be added was not recorded: **UNVERIFIED** from an empty folder. Treat `test-framework`, `ugui` and `modules.ui` as
needed for EditMode runs and world-space UI, the rest as what the reference app used (audio, web request, image
conversion and JSON serialization are app-specific and optional). Bootstrap: `references/project-setup-and-build.md` §1.

Resolved transitively on that run (read them from `Packages/packages-lock.json`, do not pin by hand): core-utils
2.6.0, xr.hands 1.7.3, compositionlayers 2.6.1, legacyinputhelpers 2.1.13, mathematics 1.3.3,
nuget.newtonsoft-json 3.2.2, ai.navigation 2.0.17 (MRUK), textmeshpro 5.0.0.

**Fallback combo**, taken from Meta's own MRUK sample repository (MIT): Unity 6000.0.66f2, openxr 1.16.1,
meta-openxr 2.4.0, management 4.5.3. Use it only if the primary set hits an editor or package blocker, and record why.
Unity 6.0 LTS standard support ended Oct 2026 (unity.com, checked 2026-12-12), so do not start a new project there.

**Where the pin is enforced.** Exact `6000.x.yfN` in `ProjectSettings/ProjectVersion.txt`; every package version in
`Packages/manifest.json` and `Packages/packages-lock.json`; the same numbers in one human-readable pins file. The build
wrapper reads the editor version, locates that editor, and fails when `ProjectVersion.txt` disagrees
(`scripts/unity-build.ps1`). Never write "latest".

**Why:** Meta SDK, Unity OpenXR and the Unity editor are tightly coupled. A silent editor or package upgrade changes
the Gradle and manifest output that the build guards depend on, and Meta's SDK minimum Unity jumped from 2022.3.15f1
(SDK 201 and earlier) to 6000.0.66f2 (SDK 203 and later).

**Scoped registry** (`Packages/manifest.json`):

```json
"scopedRegistries": [
  { "name": "Meta XR", "url": "https://npm.developer.oculus.com", "scopes": ["com.meta.xr"] }
]
```

Do not install `com.meta.xr.sdk.all`. Add only the packages the app uses.

---

## 2 · How to re-verify

The pin table goes stale in weeks. **If the date in section 1 is more than a month old, re-verify before scaffolding.**
Read primary sources, never a blog or this file's memory. Write the result into the project's own pins file with the
date.

### 2.1 Unity editor

Unity's release API lists releases with changeset and date:

```powershell
$u = 'https://services.api.unity.com/unity/editor/release/v1/releases?stream=LTS&order=RELEASE_DATE_DESC&limit=10'
(Invoke-RestMethod $u).results | Select-Object version, releaseDate, stream, shortRevision, recommended | Format-Table
```

The changeset is the `shortRevision` field (6000.3.30f1 gives `2fdaaa454674`); ask for one version with
`...releases?version=6000.3.30f1`. The API and Hub can mark a newer minor (6000.7.0f1 on 2026-12-12) as `recommended`
LTS; the pin follows Meta's `package.json`, not that flag. The Unity 6 release page
(`https://unity.com/releases/unity-6-releases`) states the support end date per LTS.

Take the newest patch of the LTS the Meta SDK supports, not the newest editor. A newer editor (6000.7.0f1 existed on
2026-12-12) is **UNVERIFIED** with Meta SDK 210: Core 210's release notes mention only 6000.6. Verify by reading the
Meta package's `package.json` (next section), not by trying it.

### 2.2 Meta packages

Meta publishes to its own npm registry. Ask the registry for the fields that matter:

```powershell
npm view com.meta.xr.sdk.core@210.0.0 name version unity unityRelease dependencies --json --registry https://npm.developer.oculus.com
npm view com.meta.xr.sdk.core dist-tags --registry https://npm.developer.oculus.com
```

`unity` and `unityRelease` are the minimum editor. `dependencies` lists the Unity packages it needs (for example
`com.unity.xr.hands`). Read those before choosing the Unity XR package versions.

### 2.3 Unity packages

```powershell
npm view com.unity.xr.openxr versions --json --registry https://packages.unity.com
npm view com.unity.xr.meta-openxr@2.7.0 dependencies --json --registry https://packages.unity.com
```

**Trap, seen 2026-12-12:** the registry `latest` dist-tag for `com.unity.xr.openxr` pointed at a 1.18.1 patch (2026-12-08)
that is newer *by date* than the 1.19.0 minor (2026-10-26). `latest` is not "highest version". Pin the minor the
dependent package asks for, and record what actually resolved.

**Trap:** Meta's documentation lists a "recommended" OpenXR version that is stale. Trust the dependency list in the
`package.json` of the Meta and Unity packages over any docs page.

### 2.4 The lock file is the truth after the first resolve

After Unity resolves once, `Packages/packages-lock.json` holds every resolved version. Diff it against the pins file.
Read Meta package source from `Library/PackageCache/<name>@<hash>/` when a rule needs checking, citing `file:line`, and
never paste more than one line into a repo (`references/engine-and-licensing.md` §5).

### 2.5 Meta's sample repositories

Meta's sample repositories show a combination that Meta itself builds. Read their `ProjectSettings/ProjectVersion.txt`
and `Packages/manifest.json`. The MRUK sample (`oculus-samples/Unity-MRUtilityKitSample`) and the Depth API sample
(`oculus-samples/Unity-DepthAPI`, targets 6000.3.10f1 + Core SDK 210 at the time) are the useful ones.

**When a Meta skill (`references/ecosystem.md`) and this file disagree on a version, the primary source wins.** This file
is a snapshot.

---

## 3 · What is not installed, on purpose

| Package | Decision | Why |
|---|---|---|
| **Oculus XR Plugin** (`com.unity.xr.oculus`) | Do not install; have preflight assert it is absent | Meta marks it deprecated. Use OpenXR only. The Depth API legacy provider only works with it |
| `com.meta.xr.sdk.all` | Do not install | Pulls packages the app does not use, some with network surface |
| `com.meta.xr.sdk.platform`, `.voice`, Unity Services, Analytics, Cloud Diagnostics | Exclude in a local-only app | Network or account surface. `com.unity.modules.unityanalytics` is a hard dependency of AR Foundation 6.6 and cannot be removed; turn analytics, crash and performance reporting off in `ProjectSettings/UnityConnectSettings.asset` (`m_Enabled: 0`) and check the built APK has no INTERNET permission (`references/project-setup-and-build.md`) |

The OpenXR feature set to enable (by feature id, by code) is: Meta XR feature group, Meta XR Feature, Meta Quest:
Session and, for depth, Meta Quest: Occlusion. Also enable the Oculus Touch Controller Profile or controller bindings
never resolve. Details and the refresh-features ordering are in `references/project-setup-and-build.md`.

Meta's Project Setup Tool: the reference project replicated its rules in its own editor script and never ran Meta's
tool. Meta's skill (`hz-unity-meta-core-sdk`, `project-setup-tool.md`) documents programmatic access against a live
Editor (`OVRProjectSetup.FixAllAsync(BuildTargetGroup)` exists in Core SDK 210, doc-cited and source-read), but whether it
completes under `-batchmode -quit` is **UNVERIFIED** (a batchmode run of it would verify). Recommendation unchanged:
assert the same rules by code, then have a human run Meta > Tools > Project Setup Tool once and record the result.
**UNVERIFIED** for the pin set above: that result was never captured.

---

## 4 · Version naming: SDK 2xx vs Horizon OS

Meta's SDK packages jumped from 85 to 201 when Meta standardised versioning on OS versions. Docs now mix `v74`, `v83`,
`v209` for OS and SDK levels. Write them unambiguously (this file writes "OS SDK level >= 74", never "v74+"):

| Write | Means | Never write |
|---|---|---|
| **Horizon OS v2.10 (build 210)** | The headset's operating system release | a bare `v210` |
| **SDK 210.0.0** | A Meta package version (`com.meta.xr.sdk.core`) | `v210` for a package |
| **OS SDK level 74** | The `horizonos:minSdkVersion` value | `v74` |

Meta's docs write OS 2.9 as `v209`. A requirement such as "Passthrough Camera Access needs OS SDK >= 74" means the
manifest tag, not the SDK package number.

**Why:** the ambiguity breaks requirements and bug reports. The mapping of "OS v2.10" to "horizonos SDK level 210" was
**UNVERIFIED on device**: record the headset's real OS version in the first device report. Which `adb shell getprop`
property reports it was never pinned down. Doc-cited path: Settings > General > Software update (older builds:
System); **UNVERIFIED on device**. Record where you read it.

Three version axes are separate and must not be inferred from each other: the Meta package version, the native
OVRPlugin version (read through the managed `OVRPlugin` API), and the editor and XR provider version.

---

## 5 · Android and Horizon OS API levels

| Setting | Value | Source and status |
|---|---|---|
| Android `minSdkVersion` | **32** | Core SDK rule `AndroidCompatibility.cs`: Required. Verified in the SDK 210 source |
| Android `targetSdkVersion` | **34** | Recommended by the same rule. Meta store policy requires 34 for apps created after 2026-03-01 (blog post: "Meta Quest apps Android 14, March 1"). A sideloaded app is not bound, but use 34 anyway |
| `horizonos:minSdkVersion` | **74** if the app uses Passthrough Camera Access; Meta's default is 60 | `OVRProjectConfig` + `OVRManifestPreprocessor` in Core SDK 210; PCA doc. A lower number lets the APK install on OS builds that lack the API |
| `horizonos:targetSdkVersion` | **210** (default is the current SDK level) | Same files. Mapping to the OS release: UNVERIFIED on device |

Where the horizonos numbers are set: `OVRProjectConfig.minHorizonOsSdkVersion` and `targetHorizonOsSdkVersion` (by code,
then regenerate the manifest; `references/project-setup-and-build.md` §6). The default target is not the OS version: it
comes from the OVRPlugin wrapper's minor version (source-read, Core SDK 210 `OVRProjectConfig.cs`).

The generated manifest carries the tag:

```xml
<horizonos:uses-horizonos-sdk horizonos:minSdkVersion="74" horizonos:targetSdkVersion="210" />
```

with `xmlns:horizonos="http://schemas.horizonos/sdk"`. Assert both the Android and the horizonos values in the post-build
manifest check, not only in `ProjectSettings` (`references/project-setup-and-build.md` has the assert).

Other manifest facts that go with the pins (device-side behaviour is in `references/permissions-and-data.md`):

- Activity `UnityPlayerGameActivity`, `launchMode="singleTask"`, category `com.oculus.intent.category.VR`.
- Meta-data `com.oculus.vr.focusaware=true`; `com.oculus.supportedDevices` set to the headsets you target, pipe-separated
  (for example `quest3|quest3s`, with `tools:replace="android:value"`). `OVRManifestPreprocessor` generates it from
  `OVRProjectConfig.targetDeviceTypes` (source-read, Core SDK 210).
- `uses-feature android.hardware.vr.headtracking` required.
- The Core manifest always injects a `com.oculus.telemetry.project_guid` entry regardless of your settings.

**Quest 2 and Quest Pro are not Passthrough Camera Access devices.** PCA needs Quest 3 or 3S and OS SDK level >= 74.

---

## 6 · What moved, and when to re-check

| Event | Re-check |
|---|---|
| New Unity patch of the pinned LTS | Release notes for Android, Gradle and Vulkan changes. Rebuild, then re-run the manifest and dex asserts (`references/project-setup-and-build.md`). Meta's PCA doc says a Unity 6 update can drop `horizonos.permission.HEADSET_CAMERA` from the manifest (doc-cited; not observed in the reference project, which had one Unity version). Keep the manifest assert regardless |
| New Meta SDK major (every Horizon OS release, about monthly) | `npm view` for the minimum editor and dependencies; Meta's release notes for removed APIs; `hz-unity-sdk-upgrade` (`references/ecosystem.md`). Re-read what Core SDK injects: XR Operator permissions in Development Builds, and the DevAgent address and token on every build, because the injected set can change |
| New Horizon OS release on the headset | OS updates cannot be reliably deferred or rolled back. Re-run the device probe; time measurement windows right after an update. Record OS and SDK versions in every output manifest. PCA resolutions, depth version and scene limits have changed with OS releases |
| A newer Unity 6 minor (6000.7 and later) | Meta compatibility is unverified until Meta's `package.json` or release notes say so |
| Meta store policy | Meta's Android target requirement moved once (to 34 for new apps from 2026-03-01); read the store policy before any store submission. **Store submission itself is UNVERIFIED in this skill** |
| Unity Personal terms | Re-read before a public APK (`references/engine-and-licensing.md` §2) |
| Anything cited "checked <date>" | If the date is more than three months old, treat the claim as a lead, not a fact |

**Never pinned in the reference project:** the adb platform-tools version and the Oculus ADB driver version. Pin the
platform-tools folder you use, and record it (`references/toolchain-windows.md`).

---

## 7 · Plain English to numbers

The intake asks the person about headsets, not API levels (`references/intake-interview.md` Q4). Translate the answer:

| The person says | Headsets | Pins to use |
|---|---|---|
| "Just my Quest 3 (or 3S)" | `quest3` (and `quest3s`) | Section 1 as written. `supportedDevices` lists exactly the owned models, pipe-separated (`quest3\|quest3s`; section 5) |
| "Quest 3, 3S and the older ones" | Add Quest 2 / Pro | No Passthrough Camera Access, no camera-based features. Check each Meta feature's device list before promising it. Lower `horizonos:minSdkVersion` to what the oldest feature needs; keep Android min 32 |
| "Whatever Meta currently sells" | Quest 3 and 3S | Same as the first row; decide which one is the test device |
| "Needs the newest OS feature X" | Set by feature | Read the feature's minimum OS SDK level in Meta's docs, and put it in `horizonos:minSdkVersion` |

Say which you picked and why when the person answers "you choose": **Quest 3 and 3S, `minSdkVersion` 32, `targetSdkVersion`
34**, and `horizonos:minSdkVersion` set by the oldest API the app really calls.
