# Templates

Starting points to copy into a Quest app repository and rename. Each is generalised from a working reference app (a
room-scanning app) on Unity 6000.3.30f1 with Meta XR 210, verified 2026-12-12. **Confidence:** the pipeline scripts,
`CommandChannel.cs` and `MainThreadLog.cs` were run after generalising (self-test, a dotnet harness, a throwaway-clone
rehearsal). The Unity C# files (Editor and Runtime) were **compiled 2026-12-13** against Unity 6000.3.30f1 plus the Meta XR 210
package assemblies (0 errors, 0 warnings) and `CommandReceiver.java` with javac 17 against android-37.0 (one expected deprecation warning,
`Bundle.get(String)`); none of it has been **run** since renaming, and compiling does not prove runtime behaviour. Compile the project once
after copying anyway, and fix `using` lines first.
Where a line cites a Meta package path it says so; re-check those after every Meta SDK bump.

## What to copy and rename

| Template | Copy to | Rename or edit | Explained in |
|---|---|---|---|
| `quest-app.json` (+ `quest-app.json.md`) | repo root | every value (package, tag, markers, permission lists, dex markers, paths). `setupMethod`, `buildMethod` and `buildDevMethod` must name the namespace you gave the Editor files (the default templates are `Quest.Build.*`) | `references/project-setup-and-build.md`, `SKILL.md` |
| `unity/Editor/ProjectSetup.cs` | `Assets/<App>/Editor/` | **Edit `QuestBuildConfig` first**: `LogTag`, `ApplicationId`, product names, scene and output paths, SDK numbers, `AnchorSupport`, permission lists (and `PermissionsWithoutFlags`), OpenXR feature ids (forbidden list is TODO comments: Colocation, AR Camera), `RequiredPluginFiles` (rename the entry if you rename the Java file). Replace `BuildScene` with your scene. Namespace `Quest.Build` is shared by all four Editor files | `references/project-setup-and-build.md` sections 4 to 7 |
| `unity/Editor/BuildScript.cs` | same folder | nothing project-specific; keep the batch method names in step with `buildMethod`, `buildDevMethod` and `setupMethod` in `quest-app.json` | same, section 9 |
| `unity/Editor/BuildGuard.cs` | same folder | nothing; `DevAgentSettingsPolicy` is reusable by a script that scans a built project | same, section 8 |
| `unity/Editor/GradleManifestGuard.cs` | same folder | `QuestBuildConfig.StripPermissions` and `AssertRequiredInGradleManifests` | same, section 7 |
| `unity/Plugins/Android/CommandReceiver.java` | `Assets/Plugins/Android/` (commit its `.meta`) | `package`, `TAG`, `ACTIONS` | `references/testing-and-bugs.md` section 3a |
| `unity/Runtime/CommandChannel.cs` | a runtime assembly folder | `Actions`, `JavaClassName` (must match the Java package and class) | same; `references/performance-and-stability.md` section 9 |
| `unity/Runtime/PassthroughClear.cs` | same folder | nothing, unless you rename the namespace (`ProjectSetup.BuildScene` adds the component by name). Keeps the eye cameras clearing to transparent so passthrough shows | `references/meta-sdk-gotchas.md`, `references/project-setup-and-build.md` section 3 |
| `unity/Runtime/MainThreadLog.cs` | same folder | `Tag`, `ReadyLine` (same as `logTag` and `readyMarker` in `quest-app.json`) | `references/performance-and-stability.md` section 8 |
| `pipeline/` | `tools/pipeline/` | `pipeline.json` (all keys), the marked rules block in `integration-suite.ps1`, the `TODO:` lines in `integrate.md` (copy it to `.claude/commands/`) |
| the skill's `scripts/` folder (with `QuestCommon.psm1`) | `quest_scripts_dir` from `pipeline.json` (default `tools/quest`) | nothing; the suite's `scripts` and `unity` checks are INFRA until it is there | `references/parallel-development.md` sections 5 and 6 |

## Keep these in step

- The permission lists in `QuestBuildConfig` and in `quest-app.json`: they are **two copies**, the Unity side does not read the json. The
  shipped defaults match (required, forbidden, forbidden patterns, flags); edit both. The first fails the Editor build early; the second is what
  `scripts/unity-build.ps1` and `scripts/install-and-launch.ps1` check on the **built APK** with aapt2, which is the authoritative check.
- `LogTag` (C#), `TAG` (Java), `MainThreadLog.Tag`, `logTag` and the two markers in `quest-app.json`. A mismatch means the install script never sees the ready marker.
- The actions in `CommandReceiver.ACTIONS` and `CommandChannel.Actions`.

## Assembly definitions

Either use none: Editor files land in `Assembly-CSharp-Editor` and Meta's `Oculus.VR` and `Oculus.VR.Editor` are `autoReferenced`
(core-210.0.0 `Oculus.VR.asmdef:22`, `Oculus.VR.Editor.asmdef:40`), and `Runtime/` lands in `Assembly-CSharp`, which the Editor code sees.
Or give the Editor folder an Editor-only asmdef referencing `Oculus.VR`, `Oculus.VR.Editor`, `Unity.XR.Management`, `Unity.XR.Management.Editor`,
`Unity.XR.OpenXR`, `Unity.XR.OpenXR.Editor`, `Unity.XR.OpenXR.Features.MetaQuestSupport` (the reference app's list), and the Runtime folder a runtime asmdef that
references nothing from Editor; then also reference that runtime asmdef from the Editor one (`ProjectSetup.BuildScene` uses `PassthroughClear`).
`GradleManifestGuard.cs` is wrapped in `#if UNITY_ANDROID` as Meta's own hook is; it needs the Android module installed.

## Checking a copy

- **Editor files and Java:** `scripts/unity-build.ps1 -Compile` compiles the C#. It does **not** compile `.java`; only an APK build does.
- **`CommandChannel.cs` and `MainThreadLog.cs`** compile in a plain dotnet project when `UNITY_ANDROID` is not defined
  (`MainThreadLog` needs a stub of `UnityEngine.Debug`); `CommandChannel` needs nothing from Unity there, so its parser and stale-entry
  policy can go in a shadow test project (`references/project-setup-and-build.md`, domain assembly and shadow tests).
- **Pipeline:** `pwsh -NoProfile -File tools/pipeline/integration-suite.ps1 -SelfTest` and `python tools/pipeline/idscan.py --self-test`
  (or `uv run python ...`), then a rehearsal in a throwaway clone before the first real batch.

## What is not proven

Nothing here has run on a headset in a pipeline. Items marked **UNVERIFIED** in file headers stay marked: the Gradle-manifest
required-permission assertion (added in the template, not in the reference app), and whether `android.permission.DUMP`-guarded
runtime receivers get `adb shell am broadcast` on Horizon OS.
