# Unity project setup and the APK build for Quest

How a Unity 6 + Meta XR + OpenXR project is configured **by code**, built into a sideloadable APK, and checked
before it goes anywhere near a headset. The build-time half of the Meta SDK lessons: packages and registry, OpenXR
features, `OVRProjectConfig`, the Android manifest and the two Meta injections that leak into builds. API behaviour at
run time (MRUK, depth, passthrough camera, anchors) is in `references/meta-sdk-gotchas.md`; Meta's own `hz-unity-*`
skills cover API detail and are listed in `references/ecosystem.md`. Pins are in `references/platform-currency.md`.
The host tools that run all of this are in `references/toolchain-windows.md`.

**Contents:** [1 · Packages and the Meta registry](#1--packages-and-the-meta-registry) ·
[1a · Bootstrap an empty repository](#1a--bootstrap-an-empty-repository) ·
[2 · Code layout and testing without Unity](#2--code-layout-and-testing-without-unity) ·
[3 · The settings that must be true](#3--the-settings-that-must-be-true) ·
[4 · OpenXR set up by code](#4--openxr-set-up-by-code) ·
[5 · Idempotent project setup](#5--idempotent-project-setup) ·
[6 · OVRProjectConfig](#6--ovrprojectconfig) ·
[7 · The manifest](#7--the-manifest) ·
[8 · Two Meta injections to neutralise](#8--two-meta-injections-to-neutralise) ·
[9 · The build method](#9--the-build-method) ·
[10 · The artifact gate](#10--the-artifact-gate) ·
[11 · Unity file hygiene](#11--unity-file-hygiene) ·
[12 · Tests in batch mode](#12--tests-in-batch-mode)

Labels: **verified** means resolved, compiled, set up and built a non-Development APK in batch mode on the pin set in
`platform-currency.md` (2026-12-12, Unity 6000.3.30f1, Meta XR 210). **UNVERIFIED on device** means it compiled or
was read from source but a headset never confirmed it. File references of the form `core-210.0.0 <path>` are inside
the installed package (`Library/PackageCache`, see §11), valid for that version only; re-read them on every SDK bump.

Templates this file names: `templates/unity/Editor/ProjectSetup.cs`, `BuildScript.cs`, `BuildGuard.cs`,
`GradleManifestGuard.cs`, and `templates/quest-app.json` (the per-project configuration the scripts read).

---

## 1 · Packages and the Meta registry

- **Meta XR packages are not on the Unity registry.** Add a scoped registry to `Packages/manifest.json`:

  ```json
  "scopedRegistries": [
    { "name": "Meta XR", "url": "https://npm.developer.oculus.com", "scopes": ["com.meta.xr"] }
  ]
  ```

  A registry or network failure shows up as unresolved packages and a wall of compile errors inside batch mode, far
  from the cause. Preflight checks reachability (`toolchain-windows.md` §9).
- **Pin every package to an exact version and never write "latest".** The pin set that resolved and built
  (verified 2026-12-12; it will have moved, re-verify with `platform-currency.md`): Unity 6000.3.30f1,
  `com.meta.xr.sdk.core` and `com.meta.xr.mrutilitykit` 210.0.0, `com.unity.xr.openxr` 1.19.0,
  `com.unity.xr.meta-openxr` 2.7.0, `com.unity.xr.management` 4.7.0, `com.unity.xr.arfoundation` 6.6.0,
  `com.unity.inputsystem` 1.14.0, `com.unity.test-framework` 1.6.0 (needed for EditMode runs, §12) and `com.unity.ugui` 2.0.0
  (world-space UI). The full direct dependency list, including the built-in modules, is in `platform-currency.md` §1.
  **Why:** the `latest` dist-tag of `com.unity.xr.openxr` pointed at a 1.18.1 patch
  newer by date than the 1.19.0 minor, and Meta's docs listed a stale "recommended" OpenXR version.
- **Do not install `com.unity.xr.oculus`** (the Oculus XR Plugin, deprecated by Meta) and do not install
  `com.meta.xr.sdk.all`. Assert the first is absent in the project setup (preflight does not check it). **Why:** OpenXR is the supported path; the legacy depth
  provider is used only with the Oculus plugin.
- **Add three built-in modules by hand:** `com.unity.modules.animation`, `com.unity.modules.assetbundle` and
  `com.unity.modules.physics2d` as direct entries. Core SDK 210 scripts reference those types and the first compile
  fails with CS1069 without them. Transitively resolved at the pin and not to be added by hand: `com.unity.xr.hands`
  1.7.3, `xr.compositionlayers` 2.6.1, `com.unity.ai.navigation` 2.0.17, `nuget.newtonsoft-json` 3.2.2,
  `textmeshpro` 5.0.0.
- **`com.unity.modules.unityanalytics` cannot be removed:** AR Foundation 6.6 depends on it. A local-only app turns
  analytics, crash reporting and performance reporting off in `ProjectSettings/UnityConnectSettings.asset`
  (`m_Enabled: 0`) and proves the built APK has no `INTERNET` (§10). The module being present is not itself egress.
- **Commit `packages-lock.json`.** It is also how to find installed source without an Editor (§11).
- **Meta's Project Setup Tool under batchmode is UNVERIFIED** (Meta, Tools, Project Setup Tool; see
  `references/platform-currency.md` §3). Replicate its required rules in code (§5) and have a human run the tool once in
  the Editor and record the result. The
  reference project's batch setup passed its own assertions but the official tool's result stayed an open item.

---

## 1a · Bootstrap an empty repository

The scripts assume a layout; nothing else in the skill creates the first Unity project, so do it once, in this
order. The layout the templates expect (`templates/quest-app.json`): the Unity project in `unity/`
(`unityProjectDir`), the pins document at `docs/VERSIONS.md` (`pinsDoc`), editor scripts under
`Assets/<App>/Editor/`, and the scripts and config at the repository root. **UNVERIFIED:** the reference project has
this layout, but the order below was not replayed from an empty folder; the `-createProject` flag is **doc-cited**
(Unity command-line arguments).

1. **Human:** Editor and Android modules installed, licence active (`references/toolchain-windows.md` §2, §3).
2. Write `docs/VERSIONS.md` (the pin set from `references/platform-currency.md`) and copy `templates/quest-app.json`
   to the root, filled in.
3. Create the project with the pinned `Unity.exe`, from a script file, with a timeout and an absolute path:
   `Start-Process -PassThru` with `-batchmode -nographics -quit -createProject "<abs>\unity" -logFile <abs log>`, then
   `WaitForExit`. It writes `ProjectSettings/ProjectVersion.txt`, which `scripts/QuestCommon.psm1` requires before
   any other mode runs.
4. Replace `Packages/manifest.json` with the pinned set and the Meta scoped registry (§1). Add `Packages/` and
   `ProjectSettings/` to git, not `Library/`.
5. Write the first `.gitignore` and `.gitattributes` (`references/releasing.md` §4) **before** the first `git add`.
6. Copy `templates/unity/Editor/*` and the asmdefs (§2) into the project, then run `scripts/unity-build.ps1 -Compile`
   once. **Why first:** it resolves the packages and imports the project, which takes many minutes; `-Setup` on an
   unresolved project fails with a wall of compile errors far from the cause.
7. Run `-Setup`, then `-Compile` again, then commit (including `packages-lock.json` and every `.meta`).

---

## 2 · Code layout and testing without Unity

Agents and CI often have no editor, no licence, or an editor locked by someone else. Lay the code out so most logic
is testable without Unity.

- **A Domain assembly with no engine references.** Pure logic (state machines, text rules, maths, file formats,
  timing) lives in an `.asmdef` with `noEngineReferences: true`. A plain .NET test project ("the shadow project")
  compiles the same source files by link and runs `dotnet test`:

  ```xml
  <Compile Include="../Assets/<App>/Domain/**/*.cs" LinkBase="Domain" />
  ```

  Use `net9.0` with xunit, `LangVersion` 9.0 to match Unity's C#, and `TreatWarningsAsErrors`. Add an edge test that
  fails if any file under the Domain folder contains `using UnityEngine`, `Meta` or `Oculus`. The reference project
  ran 230+ shadow tests in seconds with no licence and no editor lock; worktree workers can run them, and cannot run
  Unity.
- **One Platform assembly holds every Meta and Unity XR call.** Adapters (pose, camera, depth, permission) stay thin
  and are verified on the headset. **Why:** it limits the blast radius of an SDK change and keeps the Domain
  assembly testable. Classify each platform fact as platform-level or Unity-specific when you record it.
- **Caveat:** .NET 9 can differ from Unity's Mono and IL2CPP (for example `double.TryFormat("R")`). Duplicate such
  tests as EditMode tests and run those once.
- **Annotate watched API calls.** Put a trailing comment on every call into a Meta or Unity API you rely on:
  `// verified: <package> <file>:<line>` (checked against installed source) or `// UNVERIFIED <doc url>`. An EditMode
  audit test fails when a watched line has neither. **Why:** authoring without a headset leaves many assumptions; the
  audit keeps every unconfirmed call visible until a compile or a device run closes it. At last count the reference
  project had 103 watched sites with none unannotated (one app, for scale only).
- **Assembly references (case-sensitive; take the name from the package's own `.asmdef`, not memory).** A wrong
  name gives CS0246 on the first compile. Names that resolved and compiled on the pin set (**verified** 2026-12-12,
  one app's assemblies):

  | Assembly | References |
  |---|---|
  | Domain | none (`noEngineReferences: true`) |
  | Platform (runtime) | Domain, `Oculus.VR`, `meta.xr.mrutilitykit` (lowercase), `Meta.XR.EnvironmentDepth`, `Unity.XR.Management`, `Unity.XR.ARSubsystems`, `Unity.XR.OpenXR`, `Unity.XR.MetaOpenXR`, `Unity.Collections` |
  | UI | Domain, Platform, `Oculus.VR`, `Unity.InputSystem`, `UnityEngine.UI` |
  | Editor (`includePlatforms: ["Editor"]`) | the above plus `Oculus.VR.Editor`, `Unity.XR.Management.Editor`, `Unity.XR.OpenXR.Editor`, `Unity.XR.OpenXR.Features.MetaQuestSupport` |
  | Tests (Editor only, `overrideReferences: true`, precompiled `nunit.framework.dll`, define constraint `UNITY_INCLUDE_TESTS`) | Domain, Platform, `UnityEngine.TestRunner`, `UnityEditor.TestRunner` |

  Reference only what a file uses, and keep Meta types out of Domain.
- **Fake-null:** destroyed `UnityEngine.Object`s compare `== null` but `??` and `?.` keep them. Use `== null`.
- **Edit serialized fields through `SerializedObject`** (`FindProperty("_field")`, `ApplyModifiedProperties`,
  `MarkSceneDirty`, `SaveScene` with an explicit path, `SaveAssets`), never reflection: reflection changes only the
  in-memory object and is lost on prefab instances. Backing fields are often `_camelCase`; iterate `GetIterator()` to
  discover them.
- **Java plugins are not compiled by `-Compile` or by EditMode runs.** They are first compiled by the Gradle APK
  build, so a Java-writing worker cannot check its work. Put pure logic in plain Java classes with no Android imports
  and a `main()` self-check that runs on a plain JDK, or test it from the C# side.
- **A JNI call from a managed worker thread needs `AndroidJNI.AttachCurrentThread()`** (and `DetachCurrentThread()` in
  a `finally`), otherwise route logging to a main-thread queue (`templates/unity/Runtime/MainThreadLog.cs`). Whether
  an unattached call aborts the process is **UNVERIFIED on device**; Unity's documentation says a custom thread must
  attach first.
- **Generate the scene from code** (`EditorSceneManager.NewScene`, add `OVRCameraRig`, `OVRManager`,
  `OVRPassthroughLayer`, an MRUK object, the app object, a world-space canvas) and register it in
  `EditorBuildSettings.scenes`. **Why:** reviewable, rebuildable by an agent, survives deleting `Library/`.

---

## 3 · The settings that must be true

Applied by `ProjectSetup.cs` (§5), asserted before every build. Values match the reference project's `ProjectSettings.asset` and the Core SDK rules (read 2026-12-12).

| Setting | Value | Why |
|---|---|---|
| Build target | Android | |
| Scripting backend | IL2CPP | Core SDK rule *Required* when ARM64 is the target, *Recommended* otherwise (`core-210.0.0 Editor/Rules/AndroidCompatibility.cs:84-103`) |
| Architecture | ARM64 only | Core SDK rule *Required* (`AndroidCompatibility.cs:105-114`) |
| Minimum API level | 32 | Core SDK rule *Required* |
| Target API level | 34 | Core SDK *Recommended*; the store-policy date for apps needing 34 is **doc-cited** (a Meta blog post, "apps created after 2026-03-01"): re-check before a store submission; sideload is not bound |
| Graphics API | Vulkan only: `SetUseDefaultGraphicsAPIs(Android, false)` then `SetGraphicsAPIs(Android, new[]{ Vulkan })` | Depth API rule needs Vulkan first |
| Stereo rendering | Single Pass Instanced (`OpenXRSettings.RenderMode.SinglePassInstanced`) | Depth API requirement (`ProjectSetupDepthAPI`) |
| Colour space | Linear | |
| Android TV compatibility | Off (`PlayerSettings.Android.androidTVCompatibility = false`) | Core SDK rule *Required*: the store does not accept it (`AndroidCompatibility.cs:116-126`) |
| Application entry (Unity 2023.2+, so Unity 6) | `GameActivity` (`PlayerSettings.Android.applicationEntry`) | Core SDK rule *Required* (`AndroidCompatibility.cs:128-143`), with a *Recommended* carve-out to `Activity` on Unity versions with the GameActivity ANR regression (`:146-165`; check the pin against that list). The manifest sample in §7 uses `UnityPlayerGameActivity` |
| `forceInternetPermission` / `forceSDCardPermission` | false (but see §8: false is **Auto**, not never) | |
| Build output | APK, not AAB | adb cannot install an AAB |

- `forceInternetPermission = false` is Unity's *Auto*. See §8 for what that still adds.
- **`templates/unity/Editor/ProjectSetup.cs` sets and asserts both rows** (`AssertPlayerSettings`; `QuestBuildConfig.UseGameActivity`
  is the ANR carve-out switch). Compiled, not run. The reference project never set `applicationEntry` explicitly and its
  `ProjectSettings.asset` has no such line (the Unity 6 default happened to match); do not rely on that.
- **Passthrough clear flags (doc-cited; UNVERIFIED on device).** Passthrough shows only where the eye buffer alpha is 0. Set every eye camera to `clearFlags = SolidColor` and
  `backgroundColor = (0,0,0,0)`. `OVRCameraRig` is `[ExecuteInEditMode]` and builds its cameras in `Awake`
  (`core-210.0.0 Scripts/OVRCameraRig.cs:42,216`), so whether the eye cameras exist in an editor-built scene is
  **UNVERIFIED** (the reference project assumed run time only). Use the small runtime component
  `templates/unity/Runtime/PassthroughClear.cs`, which retries each frame until the centre eye camera exists, and it works
  either way. Scene rig: `OVRCameraRig` + `OVRManager` (`isInsightPassthroughEnabled = true`) +
  `OVRPassthroughLayer`. **Why:** an opaque clear gives a black background. No headset confirmed this on the
  reference project; a run with passthrough on would verify it.

---

## 4 · OpenXR set up by code

This is where a fresh project fails silently, so it is done in code and asserted twice (after setup, and again inside
the build entry point, which refuses to build on a wrong feature set).

1. Create `XRGeneralSettingsPerBuildTarget` if missing (namespace `UnityEditor.XR.Management`), then assign the
   loader and the render mode:

   ```csharp
   XRPackageMetadataStore.AssignLoader(gs.Manager, "UnityEngine.XR.OpenXR.OpenXRLoader", BuildTargetGroup.Android);
   OpenXRSettings.GetSettingsForBuildTargetGroup(BuildTargetGroup.Android).renderMode =
       OpenXRSettings.RenderMode.SinglePassInstanced;
   ```

   In XR Management 4.7 use `XRGeneralSettings.settingsKey`; `k_SettingsKey` is obsolete.
2. **Refresh features first:** `FeatureHelpers.RefreshFeatures(BuildTargetGroup.Android)`. On a fresh project
   `OpenXRSettings.features` is empty until the package scans feature types for the target; without this, setup fails
   with *OpenXR feature com.meta.openxr.feature.metaxr is not available for Android*.
3. **Enable features by id**, with `FeatureHelpers.GetFeatureWithIdForBuildTarget`. **Never**
   `GetFeature<MetaOpenXRFeature>()`: that is a base class, not a feature, and returns whichever derived feature
   comes first.
4. **Required on:** Meta XR Feature, Meta Quest Support (`MetaQuestFeature`), AR Session, AR Occlusion (depth), and
   the **Oculus Touch Controller Profile**. Without the last, `<XRController>` trigger and thumbstick Input System
   bindings never resolve under OpenXR.
5. **Explicitly off:** Colocation Discovery; AR Camera when passthrough camera access goes through MRUK. **Why:**
   an enabled AR Camera feature with camera image support makes `com.unity.xr.meta-openxr` inject
   `com.oculus.permission.USE_PASSTHROUGH_CAMERA`, `android.hardware.camera` and `android.permission.CAMERA` into the
   manifest (`meta-openxr-2.7.0 Editor/ModifyAndroidManifest.cs:20-76`, read 2026-12-12), which re-adds the avatar-camera
   permission the app denies (§7, §10); the artifact gate catches it. Assert both features off.
6. Feature id example: `com.meta.openxr.feature.metaxr`. Read ids from the installed `com.unity.xr.meta-openxr`
   source, not memory.

The tool-visible feature names to expect in the Editor: *Meta XR feature group*, *Meta XR Feature*, *Meta Quest:
Session*, and for depth *Meta Quest: Occlusion*.

---

## 5 · Idempotent project setup

One `-executeMethod` (`ProjectSetup.Apply`, run by `scripts/unity-build.ps1 -Setup`) configures everything in §3, §4,
§6 and §7, so setup survives deleting `Library/`, works in a new worktree and is reviewable.

- **Every step throws on failure and `Apply` exits 1 in batch mode.** Failures are loud.
- **Idempotent:** running it twice changes nothing. Run it after every package change.
- **Assert, then build.** `AssertFeatures()` and the permission assertions (§7) run after setup *and* at the top of
  the build entry point.
- **Batch runs dirty the scene.** `-Setup` and `-Build` rewrite the generated scene asset, which then shows as
  modified. After any batch run revert it (`git checkout -- <scene>`); tell parallel workers to revert that file and
  nothing wider.
- **MRUK, when the app manages rooms itself:** add the MRUK object, set `EnableWorldLock = false` if world locking is
  toggled at run time, and set the serialized property `SceneSettings.LoadSceneOnStartup = false` through
  `SerializedObject` when the app must never auto-load rooms or launch Space Setup (`mruk-210.0.0
  Core/Scripts/MRUK.cs`, around lines 314, 521, 551). Run-time handling is in `meta-sdk-gotchas.md`.
- After a **Meta SDK feature change in `OVRProjectConfig`**, always regenerate the manifest (§7); never hand-edit the
  entries it manages.

---

## 6 · OVRProjectConfig

Set through the config object, then commit it:

```csharp
var c = OVRProjectConfig.CachedProjectConfig;
c.targetDeviceTypes = new List<OVRProjectConfig.DeviceType> { OVRProjectConfig.DeviceType.Quest3 };
c.sceneSupport = OVRProjectConfig.FeatureSupport.Required;
c.insightPassthroughSupport = OVRProjectConfig.FeatureSupport.Required;
c.isPassthroughCameraAccessEnabled = true;
c.disableBackups = true;
c.horizonOsSdkDisabled = false;
c.minHorizonOsSdkVersion = 74;      // 74 for Passthrough Camera Access; Meta's default is 60
c.targetHorizonOsSdkVersion = 210;
OVRProjectConfig.CommitProjectConfig(c);
```

(Field names from `core-210.0.0 Editor/OVRProjectConfig.cs` lines 152-224; the enum type names are read from source,
not remembered.) Plus `c.anchorSupport = OVRProjectConfig.AnchorSupport.Enabled` for a scene or anchor app (a separate enum from
`FeatureSupport`; `OVRProjectConfig.cs:96-100`), and boundary visibility support **Supported** only if the app suppresses
the boundary in a capture mode.

**Why:** these fields drive which permissions and `uses-feature` entries the manifest generator injects:
`USE_ANCHOR_API` when anchor support is enabled or scene support is not None (`OVRManifestPreprocessor.cs:855-868`); `BOUNDARY_VISIBILITY` when boundary
visibility support is not None.

- **Meta version naming:** the SDK packages are `2xx` ("SDK 210.0.0"); the OS is written "Horizon OS v2.10 (build
  210)"; Meta's docs write OS 2.9 as "v209" and older levels as "v74". Never write a bare `vNN`. The `horizonos:`
  numbers in the manifest are SDK levels. Whether OS v2.10 maps to level 210 on a headset is **UNVERIFIED on
  device**; read the OS version from the headset (Settings, General, Software update).
- The saved asset's path (`ProjectSettings/OculusProjectConfig` or similar) was not confirmed; find it by
  committing a change and checking `git status`.

---

## 7 · The manifest

**Only the built APK's manifest is the truth.** Unity, Meta's build hooks, AARs and merge rules all rewrite it after
your source manifest. Meta's own docs say the same about permissions Horizon OS prohibits: review the *final* manifest.

**Generate, then post-edit, then assert.**

1. `OVRManifestPreprocessor.GenerateOrUpdateAndroidManifest(true);` (`true` = silent, no modal that blocks a batch
   run) writes `Assets/Plugins/Android/AndroidManifest.xml` from `OVRProjectConfig`. It is regenerated each build:
   **git-ignore it.**
2. Edit it with `XmlDocument` in `ProjectSetup`: set `android:allowBackup="false"` and, if user data must survive an
   uninstall prompt, `android:hasFragileUserData="true"` on `<application>`; insert extra `uses-permission` entries
   before `<application>`; remove `usesPermissionFlags` from `BLUETOOTH_SCAN` if `neverForLocation` would filter
   wanted beacons. Add only what the generator omits, and write down why.
3. **Assert:** every required permission present, every forbidden one absent (including substring patterns such as
   `COLOCATION` and `SHARED_SPATIAL`); save the document even on failure so the problem can be inspected.
4. **Keep two copies of the required and forbidden lists with identical shipped defaults:** `QuestBuildConfig` in
   `ProjectSetup.cs` (the Unity side does not read the JSON) and `quest-app.json` (the host scripts). The APK check
   from the host scripts is authoritative; edit both together so they cannot drift apart.

An **abridged** manifest for a Quest 3 mixed-reality app. The generator adds more than this (for example
`android:installLocation`, `com.oculus.useForwardHeadPose`, `com.oculus.ossplash.background`, the telemetry project
guid, `android:exported`, theme and `configChanges` on the activity), and the permission order differs. These lines
are **post-edits** by `ProjectSetup`, not generator output: `allowBackup="false"`, `hasFragileUserData`, and the
`HEADSET_CAMERA` permission:

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
          xmlns:tools="http://schemas.android.com/tools"
          xmlns:horizonos="http://schemas.horizonos/sdk">
  <uses-permission android:name="com.oculus.permission.USE_SCENE"/>
  <uses-permission android:name="com.oculus.permission.USE_ANCHOR_API"/>
  <uses-permission android:name="horizonos.permission.HEADSET_CAMERA"/>
  <uses-feature android:name="android.hardware.vr.headtracking" android:required="true"/>
  <uses-feature android:name="com.oculus.feature.PASSTHROUGH" android:required="true"/>
  <horizonos:uses-horizonos-sdk horizonos:minSdkVersion="74" horizonos:targetSdkVersion="210"/>
  <application android:allowBackup="false" android:hasFragileUserData="true">
    <activity android:name="com.unity3d.player.UnityPlayerGameActivity" android:launchMode="singleTask">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
        <category android:name="com.oculus.intent.category.VR"/>
      </intent-filter>
    </activity>
    <meta-data android:name="com.oculus.vr.focusaware" android:value="true"/>
    <meta-data android:name="com.oculus.supportedDevices" android:value="quest3" tools:replace="android:value"/>
    <meta-data android:name="unityplayer.SkipPermissionsDialog" android:value="false"/>
  </application>
</manifest>
```

- **`HEADSET_CAMERA` can be dropped on upgrade.** Meta's generator adds it when `isPassthroughCameraAccessEnabled` is
  true and passthrough support is not None (`OVRManifestPreprocessor.cs:1186-1192`, build-verified in the reference
  project); Meta's passthrough-camera document says to add it manually and reports a Unity 6 update removing it
  (doc-cited). Add it by hand only if the flag is off or a build shows the generator failing. After any Unity or package update, re-check the built manifest for
  `horizonos.permission.HEADSET_CAMERA` (the automatic gate in §10 does this). Use `HEADSET_CAMERA` only, never
  `android.permission.CAMERA` (which also exposes the avatar camera and which MRUK's component does not accept).
- **The `horizonos` SDK range:** `minSdkVersion` 74 when using passthrough camera access (default 60), alongside
  Android `minSdkVersion` 32. Assert both on the built APK.
- **The Core manifest always injects** `com.oculus.telemetry.project_guid`; a manifest cannot switch Meta SDK
  telemetry off. Say so in the privacy statement (`references/permissions-and-data.md`).
- `hasFragileUserData`'s effect on the Horizon OS uninstall dialog is **UNVERIFIED on device**; test on a throwaway
  application id before relying on it, and see `releasing.md` §3 for why it matters.
- **If your app scans Wi-Fi or Bluetooth** (**UNVERIFIED on Horizon OS**; one app's feasibility probe declared
  these and no headset confirmed that the OS honours them): the permissions involved are `ACCESS_FINE_LOCATION` with
  `ACCESS_COARSE_LOCATION`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_STATE`, `ACCESS_NETWORK_STATE` and `BLUETOOTH_SCAN`
  (without `neverForLocation` if positions are derived, which is step 2's `usesPermissionFlags` removal).
  `ACCESS_BACKGROUND_LOCATION` is on Meta's prohibited list; keep it, `NEARBY_WIFI_DEVICES` and `BLUETOOTH_CONNECT` out
  unless needed.
- **Do not use `BOUNDARYLESS_APP` for the whole app**: it forbids immersive modes.

### The "Auto" INTERNET trap (verified)

`PlayerSettings.Android.forceInternetPermission = false` is Unity's **Auto**: Unity still adds
`android.permission.INTERNET` whenever managed code references networking APIs, and Meta's packages do. The first real
build of the reference project carried `INTERNET` although its template had none. To ship without it, use
`templates/unity/Editor/GradleManifestGuard.cs`:

- an `IPostGenerateGradleAndroidProject` with `callbackOrder` **above** Meta's `OVRGradleGeneration` (99999; the
  template uses 100000);
- it removes the permission from `unityLibrary/src/main/AndroidManifest.xml` and adds
  `<uses-permission android:name="android.permission.INTERNET" tools:node="remove"/>` to
  `launcher/src/main/AndroidManifest.xml` (declare `xmlns:tools`), so an AAR that declares it is dropped at merge;
- it **fails the build** (`BuildFailedException`) if either generated path is missing, which means Unity changed
  its Gradle layout;
- afterwards the APK had 4 permissions and no `INTERNET`. Never trust the hook: verify on the built APK (§10).

---

## 8 · Two Meta injections to neutralise

The DevAgent finding was found in the first real build; the XR Operator one is **verified in package source and the AAR
manifest** (core-210.0.0, 2026-12-12), not by a build: no Development Build was ever built. Both are version-specific to Core SDK 210; re-read the listed source on every
bump, because the set of injected permissions and markers changes.

### XR Operator in Development Builds

`core-210.0.0 Editor/MetaXROperator/MetaXROperatorBuildProcessor.cs` (around lines 45 and 109-124) adds the AAR
`XrApiLayer_METAX_operator_unity_android` (package `com.meta.agenticxr`, class
`AgenticMediaProjectionService`) **only when the build is a Development Build**. It brings
`android.permission.INTERNET`, `FOREGROUND_SERVICE_MEDIA_PROJECTION` and a MediaProjection service, and the build is
debuggable. The source prints *Excluding XrApiLayer_METAX_operator_unity_android.aar from Release build* for other builds (a
string in the source, `:117-120`; no run was seen to log it). `debuggable` comes from the Development Build itself, not
from the AAR.

- **A data-holding or privacy-sensitive app is never a Development Build.** XR Operator can capture the composited
  passthrough and list room and furniture entities, so this is a privacy leak path as well as a permission change.
- **Enforce it in an `IPreprocessBuildWithReport`** (`templates/unity/Editor/BuildGuard.cs`), not only in the batch
  entry points, so *File, Build* from the Editor menu cannot bypass it: refuse a Development Build under the
  data-holding application id; refuse a `.dev` id that is not a Development Build; refuse when
  `EditorUserBuildSettings.development` disagrees with the id.
- **Desk-only variant:** a separate application id with a `.dev` suffix, with `-Dev` as an explicit switch of
  `unity-build.ps1`. `install-and-launch.ps1` accepts its `INTERNET`, `debuggable` and media-projection permission
  only for an id ending in `.dev`, and only with the full desk-only command (`templates/quest-app.json.md`, "Installing the
  desk-only dev build"): `-AllowDebuggable`, `-AllowDexMarker <each forbidden dex marker the dev build carries>` and one
  `-AllowPermission` per injected permission. `unity-build.ps1 -Build -Dev` runs **no** artifact gate; the install step runs it.
- **Do not open Meta's Window, Meta, Tools, AI Tools panel** (AI Agent Bridge, XR Operator MCP, Immersive Debugger
  assistant) in a project that holds private data. Its markers are denied by the dex scan (§10).

### DevAgent writes the build PC's LAN address and a token into the APK

`DevAgentBuildProcessor` (`callbackOrder` 1; `core-210.0.0 Editor/ImmersiveDebugger/DevAgent/
DevAgentBuildProcessor.cs` around lines 34-70) writes the build machine's LAN address and an Agent Bridge access
token into `Assets/Resources/DevAgentSettings.asset` at the start of **every** Android build, release included, and
`Resources/` is packed into the APK. The first build log showed *[DevAgent] Build: injected fallback server address
... and access token*.

- **Scrub it in memory:** `BuildGuard.cs` has an `IPreprocessBuildWithReport` at a higher `callbackOrder` (1000)
  that clears `enabled`, `serverAddress`, `serverPort`, `accessToken` and `witClientAccessToken` through
  `SerializedObject` (the asset is `DevAgentSettings`, under `Assets/Resources/`, which is why it is packed), and
  re-reads them. Meta's own postprocess restores only the address and the token afterwards; the guard saves and restores
  the other fields it cleared itself. Git-ignore the asset.
- **Do not make the build refuse on the file's contents.** An early version did, and it blocked every build because
  Meta writes the values before your hook runs. Scrub, do not reject.
- Meta never creates the asset during a build (`OVRRuntimeAssetsBase.cs` around line 96), so scrub the existing
  object; absence means nothing is packed.
- **If Meta renames the properties**, fail with a message naming the field instead of passing silently.
- **Verify by scanning the finished APK** for the LAN address and the token (assets and `global-metadata.dat`);
  the reference build found both absent after the guard.
- The Remote Agent server's auto-start is off by default; firewall rules appear only from the AI Tools setup panel.

---

## 9 · The build method

`templates/unity/Editor/BuildScript.cs`, run by `unity-build.ps1 -Build`:

- **APK, not AAB:** `EditorUserBuildSettings.buildAppBundle = false` (restore in `finally`). Pass the enabled scenes
  from `EditorBuildSettings`, take the output path from `QuestBuildConfig` (the template does not read `-buildOutput`; the
  wrapper takes the path from the marker line), call
  `BuildPipeline.BuildPlayer(scenes, output, BuildTarget.Android, BuildOptions.None)`, then
  `EditorApplication.Exit(report.summary.result == BuildResult.Succeeded ? 0 : 1)`.
- **Exit non-zero on any error, including in `catch`.** Delete the previous output first and verify the APK exists
  after `Succeeded`. Print a marker line the wrapper greps:
  `<TAG>|build|ok|<apk path>|applicationId=<id>|development=False` (the wrapper reads the path; the extra fields are for
  people and are not compared).
- **Restore `PlayerSettings` immediately after `BuildPlayer`** (`applicationIdentifier`, `productName`) and before
  `Exit`: `Exit` can end the process before a `finally` runs, which would leave the project on a dev or throwaway id.
- **Build stamp.** Write a build-info resource (git short hash, `+dirty` flag, UTC time) into
  `Assets/<App>/Resources`, which the app logs at start. Git-ignore it and its `.meta`, and exclude it from the dirty
  check with `:(exclude)` pathspecs in `git status --porcelain`, otherwise the first build marks the second dirty.
  Make release-candidate APKs from a clean tree. **Why:** a device result must be traceable to a commit.
- **Distinct application ids per variant** (data-holding; `.dev` desk-only; a throwaway id per experiment) so builds
  with different signing or different policy never collide with the data-holding install
  (`releasing.md` §3).
- Read the application id from `ProjectSettings/ProjectSettings.asset` (`applicationIdentifier`, Android) when a
  script needs it, and from `quest-app.json` otherwise.

---

## 10 · The artifact gate

After every non-Development build, run the checks below on the **APK**, inside `unity-build.ps1` and again inside
`install-and-launch.ps1` (the same code in `QuestCommon.psm1`). Exit 12 on manifest policy, 13 on a forbidden marker.

```powershell
aapt2 dump badging <apk>                                   # package id, versions (install-and-launch reads the package id)
aapt2 dump permissions <apk>
aapt2 dump xmltree --file AndroidManifest.xml <apk>        # debuggable, allowBackup, hasFragileUserData, flags
```

- **Permissions** against the allow and deny lists in `quest-app.json`. Typical deny list for a privacy-first app:
  `INTERNET`, `android.permission.CAMERA`, `RECORD_AUDIO`, `WRITE_EXTERNAL_STORAGE`,
  `FOREGROUND_SERVICE_MEDIA_PROJECTION`, `com.oculus.permission.IMPORT_EXPORT_IOT_MAP_DATA`. A dynamic receiver adds
  `<package>.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`, which counts toward the total.
- **Flags:** `debuggable` absent or false (a Development Build is debuggable), `allowBackup=false`,
  `hasFragileUserData` as intended, no `usesPermissionFlags` on `BLUETOOTH_SCAN` if you need unfiltered beacons.
- **Expected result line:** `PASS manifest <pkg>: N permission(s), debuggable=<x>` from `unity-build.ps1`
  (`install-and-launch.ps1` prints `N permissions, allowBackup=..., debuggable=...`); a forbidden `INTERNET` is a
  `FAIL` line, not part of the PASS text. One probe build had 11 permissions before the hook and 4 after (one app,
  with its own probe permissions); the count is a regression signal for your app, not a target.
- **Dex scan for forbidden SDKs.** Read `classes*.dex` as Latin-1 text and match **type descriptors in slash form**,
  never dotted names: `com/google/firebase`, `com/unity3d/services/analytics`, `crashlytics`, `io/sentry`,
  `com/facebook/appevents`, `com/appsflyer`, `com/adjust/sdk`, `com/mixpanel`, `com/amplitude`, and
  `com/meta/agenticxr` (XR Operator). **Why:** every Unity 6 Android build contains the string
  `com.google.firebase.analytics.FirebaseAnalytics` inside Unity's own `FirebaseIdentifiersHelper` (a reflective
  lookup only), so a dotted match fails a clean build; found in the first real APK. Throw if the APK has no
  `classes*.dex`.
- **The dex scan covers the Java layer only.** Managed IL2CPP code (for example `OVRSpatialAnchor.ShareAsync`) is not
  in the dex; add a Unity-side static check that fails the build on calls to sharing or colocation APIs in an app
  that must stay local.
- **`aapt2` booleans** appear as typed integers in some versions (`toolchain-windows.md` §6): accept both forms.
- **Prove the gate.** Keep synthetic manifests, one per violation (has `INTERNET`, has `CAMERA`, has `RECORD_AUDIO`,
  has media projection, missing `HEADSET_CAMERA`, `debuggable=true`, `allowBackup=true`, `allowBackup` absent), with the
  expected exit in a table, and run them in `-SelfTest`. A guard never seen to fail is not a guard.
- **The gate does not prove the app works on the headset.** It proves the artifact matches policy.

---

## 11 · Unity file hygiene

- **Git-ignore:** `Library/`, `Temp/`, `Builds/`, `Logs/`, `UserSettings/`, `Assets/Plugins/Android/AndroidManifest.xml`,
  `Assets/Resources/DevAgentSettings.asset` (and `.meta`), the build-info resource, `.utmp/` (native build scratch
  with absolute local paths), keystores and licence files. Keep Editor logs outside the repo.
- **Scan generated assets before the first commit** of a new project: `ProjectSettings`, `Assets/Resources/*Settings.asset`
  and Meta runtime settings can hold the user name, absolute paths, LAN addresses, `cloudProjectId`, organisation ids
  and tokens. The reference scan was clean after the DevAgent scrub. A pre-commit and CI guard rejects such formats
  (`templates/pipeline/idscan.py`).
- **Every new file under `Assets/` needs its `.meta` committed**, including `Plugins/Android/*.java`.
- **Find installed SDK source** from `packages-lock.json` without an Editor:
  `Library/PackageCache/com.meta.xr.sdk.core@<version-or-hash>/`, an embedded `Packages/<dir>`, or a `file:` path.
  In an Editor, `PackageInfo.FindForAssetPath("Packages/com.meta.xr.sdk.core/Scripts/OVRManager.cs").resolvedPath`.
  Read installed source before calling an API: docs and the installed version differ, and the source is the authority
  for the pin. Never paste more than a line into a repo or a conversation (`references/context-economy.md` §3a;
  licence boundary in `engine-and-licensing.md`).
- **Unity batch mode with a stale scene:** see §5.

---

## 12 · Tests in batch mode

EditMode tests through the wrapper (`unity-build.ps1 -EditMode`):

```powershell
Unity.exe -batchmode -nographics -projectPath <proj> -runTests -testPlatform EditMode `
  -assemblyNames <Tests asmdef> -testResults <xml outside repo> -logFile <log outside repo>
```

Do not pass `-quit`. The reference project ran 44 of 44 EditMode tests this way (exit 0). PlayMode and anything that
touches the headset need a wearer; see `references/testing-and-bugs.md`.

What each check can prove:

| Check | Needs | Proves |
|---|---|---|
| `dotnet test` on the shadow project | .NET SDK | Domain logic |
| `unity-build.ps1 -Compile` | Editor, licence | It compiles, `Script error` lines clean |
| `-EditMode` | Editor, licence | Editor-side code, audit tests |
| `-Build` plus the artifact gate | Editor, licence, Android modules | The APK matches policy |
| `install-and-launch.ps1` | Headset | It installs, starts, prints the ready marker |
| Everything on the headset | Wearer | Permissions, scene loading, input, lifecycle |

A clean compile can still fail at run time because of serialized prefab mappings and manifest changes. After an SDK
upgrade compile after each slice, require a fresh clean compile after the last edit, and treat package version, the
bundled OVRPlugin version, Unity version and XR provider as four separate version axes.
