# quest-app.json: field reference

Copy `quest-app.json` to the repository root (or any folder above where you run the scripts) and edit it. The scripts
in `scripts/` find it by walking up from the current directory, or take `-Config <path>`. Relative paths resolve against
the folder that holds the file. `%VAR%` in a path expands from the environment. JSON has no comments, so this file
documents each field. A field left out takes the default shown. **A field that is not in this table is an error** (exit 1, the
field is named), so a misspelt policy list cannot silently leave the gate with no policy; when all four permission lists are empty
the manifest gate prints `WARN no required/forbidden permission policy configured` and checks only `allowBackup` and `debuggable`.

**The shipped values are one app's choices, not defaults to keep.** The permission, pattern and dex lists in `quest-app.json` are
the privacy-first policy of the app the skill was distilled from (a local-only scene scanner: scene, headset camera and anchor
permissions required; camera, microphone, internet, colocation and shared-spatial permissions forbidden). Rewrite them from your
spec's permission table (`references/permissions-and-data.md`). `requiredPermissions` and `QuestBuildConfig` default to the
camera-access set (`HEADSET_CAMERA`, Horizon OS min SDK 74). For a scene-only app with no camera access, drop it in three places: the
`requiredPermissions` list here, `QuestBuildConfig` in `ProjectSetup.cs`, and `HorizonOsMinSdk`. The method names default to
`Quest.Build.*`, the namespace of the four Editor templates; rename both together.

| Field | Default | Meaning |
|---|---|---|
| `package` | required | The applicationId of the data-holding build. |
| `unityProjectDir` | `unity` | Folder with `Assets/` and `ProjectSettings/`. |
| `pinsDoc` | none | Markdown file with the pinned versions. When set, its Unity Editor row must equal `ProjectSettings/ProjectVersion.txt` or `unity-build.ps1` stops. When unset, ProjectVersion.txt alone decides. |
| `pinsDocRowRegex` | `^\|\s*Unity Editor\s*\|\s*(\d+\.\d+\.\d+f\d+)` | Regex with one capture group that reads the version from `pinsDoc`. |
| `logTag` | required | Prefix of every machine-read log line the app and editor code print (`<TAG>\|setup\|ok`, `<TAG>\|build\|ok\|<apk path>`, `<TAG>\|build\|result=...`, `<TAG>\|build\|FAILED <text>`, `<TAG>\|setup\|FAILED <text>`, `<TAG>\|startup\|error=<text>`). |
| `readyMarker` | `<TAG>\|ready` | The logcat line that proves the app started. |
| `startupErrorMarker` | `<TAG>\|startup\|error=` | Logcat prefix of a startup failure; the text after it is reported. |
| `setupMethod` | none | Editor method for `-Setup` (idempotent project setup). |
| `buildMethod` | none | Editor method for `-Build` (the data-holding APK, never a Development Build). |
| `buildDevMethod` | none | Editor method for `-Build -Dev` (desk-only Development Build under `package + devPackageSuffix`). |
| `logDir` | `%LOCALAPPDATA%/quest-app/<package>/logs` | Where Editor logs and EditMode result files go. Must be outside the repository: logs can hold paths and data. |
| `requiredPermissions` | `[]` | Permissions the APK manifest must request. |
| `forbiddenPermissions` | `[]` | Permissions that must not appear (INTERNET is the usual one for an app that holds private data). |
| `forbiddenPermissionPatterns` | `[]` | Upper-case substrings; any requested permission containing one is a violation. |
| `permissionsWithoutFlags` | `[]` | Permissions that must not carry `usesPermissionFlags` (for example a scan permission declared `neverForLocation` filters results). |
| `requireAllowBackupFalse` | `true` | Require `android:allowBackup="false"` explicitly. |
| `forbiddenDexMarkers` | `[]` | Strings searched in `classes*.dex`. A marker with `/` is a package path matched as class code; the dotted form is not matched (Unity's own helper mentions Firebase class names reflectively). A marker without `/` matches anywhere. The dex holds Java and Kotlin only: C# and IL2CPP code (a Meta API method name such as a sharing call) is never in it, so list SDK package paths, not C# API names. |
| `devPackageSuffix` | `.dev` | Only a package ending in this suffix may use the relaxations (`-AllowPermission`, `-AllowDebuggable`, `-AllowDexMarker`). The data-holding id never does. See "Installing the desk-only dev build" below. |
| `expectedDeviceModels` | `["Quest 3"]` | `ro.product.model` values that count as the target headset in preflight. |
| `unityAndroidModules` | `["OpenJDK","SDK","NDK"]` | Folders required under the Editor's `AndroidPlayer`. |
| `metaRegistry` | `https://npm.developer.oculus.com` | Registry for the reachability check. |
| `metaCorePackage` | `com.meta.xr.sdk.core` | Package queried. |
| `metaCoreVersion` | none | When set, preflight requires the registry to return exactly this version. |
| `requiredTools` | `["dotnet"]` | Tools on PATH whose absence is exit 10. |
| `optionalTools` | `[]` | Tools reported when present, never required. |
| `busyStartMarker` | none | Logcat text that starts a long operation (a capture, a scan), for example `<TAG>\|probe_start`. `install-and-launch.ps1` reads the app's pid-scoped logcat: a running app with this marker and no `busyDoneMarker` after it is busy and the install is refused (exit 3). Unset: **any running app counts as busy**, and every redeploy after a launch needs the app stopped (or `-Force` with the owner's OK). |
| `busyDoneMarker` | none | Logcat text that ends the operation, for example `<TAG>\|probe_done`. |
| `dataDir` | `/sdcard/Android/data/<package>/files` | App data folder on the headset. Used by `install-and-launch.ps1` (the un-pulled data guard) and `quest-pull.ps1`; a dev-suffix package swaps its own id into the path. |
| `pullLedger` | none | Append-only record of pulls (JSON lines: folder, file count, bytes, SHA-256 of the sorted size-and-path listing). **Unset: `quest-pull.ps1` refuses to run and the install guard treats every data folder as un-pulled (exit 14)**, so set it for any app that writes data. A folder counts as pulled only while its current device listing still hashes to its ledger entry. |

The un-pulled data guard walks every folder under the data dir by default (each child of each top-level folder is one item). Narrow
it with `install-and-launch.ps1 -GuardFolder <name>` (repeatable); there is no config field for it.

## Installing the desk-only dev build

`unity-build.ps1 -Build -Dev` runs no manifest or dex gate: the dev APK is debuggable, carries the editor-agent classes (the template
lists `com/meta/agenticxr` as forbidden) and may carry injected permissions. The gate runs at install time, with each relaxation named
and valid only for a package ending in `devPackageSuffix`:

```powershell
pwsh scripts/install-and-launch.ps1 -ApkPath unity/Builds/app-dev.apk -AllowDebuggable -AllowDexMarker com/meta/agenticxr -AllowPermission android.permission.INTERNET
```

Pass one `-AllowPermission` per forbidden permission the dev build carries (run it without, read the `forbidden permission present`
lines, then add exactly those). The install step also fails if the APK's package is not `package + devPackageSuffix` or `package`.
