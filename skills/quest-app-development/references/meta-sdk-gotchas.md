# Meta SDK Gotchas (Core SDK, MRUK, Depth, Passthrough Camera)

What the Meta XR packages do that their docs and samples do not say, found by reading the installed package source and by
building. Meta's own `hz-unity-*` skills hold the API detail (setup steps, class tours, sizing tables); load them for that
(task-to-skill routing: `references/ecosystem.md` sections 2 and 3; for example scene and anchors in `hz-unity-meta-core-sdk`
(its spatial-anchors reference), rooms in `hz-unity-meta-mixed-reality-utility-kit`, camera frames in
`hz-unity-passthrough-camera-access`, upgrades in `hz-unity-sdk-upgrade`). This file holds the traps, the exact property names that were checked, and the sensor facts
no one has measured yet. Where the two disagree on tooling or privacy, this skill wins; on an API signature, the installed
source wins over both.

**Confidence labels.** **Build-verified**: compiled and ran in batch mode, or checked in package source at the pinned version.
**Doc-cited**: Meta or Android documentation, with the page date where known. **UNVERIFIED on device**: never seen on a
headset; the line says what would verify it. Package file and line references are valid for the pinned set only (Core SDK
and MRUK 210.0.0 at the 2026-12-12 pin, see `references/platform-currency.md`); re-read every one on any SDK bump.

**Contents**

1. [Read the source, not the docs](#1-read-the-source-not-the-docs)
2. [Core SDK project settings that drive the manifest](#2-core-sdk-project-settings-that-drive-the-manifest)
3. [Passthrough rendering](#3-passthrough-rendering)
4. [MRUK: loading, singleton, world lock](#4-mruk-loading-singleton-world-lock)
5. [Scene data format, labels, UUIDs, limits](#5-scene-data-format-labels-uuids-limits)
6. [Depth API](#6-depth-api)
7. [Passthrough Camera Access](#7-passthrough-camera-access)
8. [Anchors, Space Setup, boundary](#8-anchors-space-setup-boundary)
9. [Headset health signals](#9-headset-health-signals)
10. [Frame conventions and recording what is unknown](#10-frame-conventions-and-recording-what-is-unknown)
11. [Telemetry and OS services you cannot switch off](#11-telemetry-and-os-services-you-cannot-switch-off)
12. [Wi-Fi and BLE scanning on Quest (UNVERIFIED)](#12-wi-fi-and-ble-scanning-on-quest-unverified)
13. [Meta build-time injections](#13-meta-build-time-injections)
14. [Open questions](#14-open-questions)

---

## 1. Read the source, not the docs

**Rule: before calling a Meta API, read it in the installed package. Cite file and line for every SDK claim in the spec.**

**Why:** in the reference app (a room-scanning app) a validation pass of the spec against the shipped 210 source found 4
critical and 104 high findings out of 265 verified claims (one project's numbers, not a benchmark): the scene JSON format, the depth read path, the camera
permission and the frame conventions were all wrong in the first draft. Meta's docs lag the packages and omit depth texture
size, format and rate, camera distortion and many behaviours.

Find the source without the Editor, from `Packages/packages-lock.json`:

| Package source in the lock | Where the files are |
|---|---|
| registry version or hash | `Library/PackageCache/com.meta.xr.sdk.core@<version-or-hash>/` |
| embedded | `Packages/<dir>/` |
| `file:` | the path in the lock |

Inside the Editor: `PackageInfo.FindForAssetPath("Packages/com.meta.xr.sdk.core/Scripts/OVRManager.cs").resolvedPath`.
Never paste more than a line of package source into the conversation (`references/context-economy.md`).

Keep a ground-truth ledger, one row per device fact: the fact, an evidence tag (`SRC` package file:line, `DOC` URL with its
last-updated date, `BIN`, `INFERRED`, `UNVERIFIED`), and a separate device-measured table that overrides documented values.
Enforce it: an EditMode test can flag calls into watched Meta APIs that carry no evidence annotation.

Meta moved its docs from `developers.meta.com/horizon` to `/vr`; the `/vr/llmstxt/` tree serves markdown copies
(for example `essentials/metavr-install.md`). **Check the date on the page before quoting it.**

**SDK upgrades.** Package, compile, build and device are four separate evidence levels. Upgrade the package topology first,
compile, migrate producer and consumer together, compile again, and require a fresh clean compile after the last edit. Treat
the Meta package version, the bundled OVRPlugin version, the Unity version and the XR provider as separate version axes. A
clean compile can still fail on a headset (serialised prefab mappings, manifest changes); permissions, scene loading, input
and lifecycle show only on a device. Use Meta's `hz-unity-sdk-upgrade` for the runbook.

## 2. Core SDK project settings that drive the manifest

**Rule: set features through `OVRProjectConfig`, then regenerate the manifest. Never hand-edit entries the generator owns.**

Build-verified at 210 (`Editor/OVRProjectConfig.cs`, `Editor/OVRManifestPreprocessor.cs`), set from editor code through
`OVRProjectConfig.CachedProjectConfig` then `OVRProjectConfig.CommitProjectConfig`:

| Setting | Value for a Quest 3 scene + passthrough + camera app | Drives |
|---|---|---|
| `targetDeviceTypes` | `{ Quest3 }` (add 3S deliberately, see the intake) | `com.oculus.supportedDevices` |
| `sceneSupport` | Required | `USE_SCENE`, scene feature flag |
| `anchorSupport` | Enabled | `USE_ANCHOR_API` (also added when `sceneSupport != None`) |
| `insightPassthroughSupport` | Required | `com.oculus.feature.PASSTHROUGH` |
| `isPassthroughCameraAccessEnabled` | true | `HEADSET_CAMERA`, added by the generator when this is true and `insightPassthroughSupport` is not None (`Editor/OVRManifestPreprocessor.cs:1186-1192`, build-verified) |
| `boundaryVisibilitySupport` | Supported only if a capture mode suppresses the boundary | `BOUNDARY_VISIBILITY` |
| `disableBackups` | true | `allowBackup=false` on the generated application only |
| `horizonOsSdkDisabled` | false | the `horizonos:uses-horizonos-sdk` tag |
| `minHorizonOsSdkVersion` | 74 when using camera access (Meta's default is 60) | `horizonos:minSdkVersion` |
| `targetHorizonOsSdkVersion` | current SDK level (210 at the pin) | `horizonos:targetSdkVersion` |

After any change call `OVRManifestPreprocessor.GenerateOrUpdateAndroidManifest(true)` (the `true` is silent mode; without it
a modal dialog blocks batch mode). The result is `Assets/Plugins/Android/AndroidManifest.xml`. The generator always adds
`com.oculus.telemetry.project_guid`. The config is saved as `Assets/Oculus/OculusProjectConfig.asset` (build-verified: `OVRProjectConfig.cs:331-334` builds the path
and the file exists there in the reference project, 2026-12-12). It lives under `Assets`, so commit it and make sure the
project `.gitignore` does not exclude it. The final APK manifest, not `Assets/Plugins/Android`, is what counts: Unity and merged
plugin manifests can add permissions Horizon OS prohibits, so read the built APK (`references/project-setup-and-build.md`).

**Why:** a missed regeneration ships without the permission or feature flag; a hand edit is overwritten by the next
generation. Hand-add an entry only when the generator omits it, and write down why next to it.

**Unity 6 drops `horizonos.permission.HEADSET_CAMERA` on upgrade** (doc-cited: Meta's camera-access page; not visible in
package source, where the generator adds it as above), so regenerate the manifest and a manifest guard must assert it is
present after every upgrade and build (`references/project-setup-and-build.md`).

Version naming: SDK packages jumped from 85 to 201 when Meta tied versioning to the OS. Write the OS as "Horizon OS v2.10
(build 210)" and packages as "SDK 210.0.0"; Meta's pages also write "v74", "v83", "v209". Never write a bare `vNN`; "needs
OS SDK >= 74" is unreadable otherwise. The mapping of OS v2.10 to horizonos SDK level 210 was never confirmed on a device
(**UNVERIFIED on device**; read it from the headset and `adb shell getprop`, and record which property works).

Android levels: `minSdkVersion` 32 (Core SDK rule: required); `targetSdkVersion` 34 (store policy requires 34 for apps
created after 2026-03-01; a sideloaded app is not bound). Source: `Editor/Rules/AndroidCompatibility.cs`.

## 3. Passthrough rendering

- **The eye cameras must clear to transparent black.** Passthrough is an underlay and shows only where the eye-buffer alpha
  is 0. Set every eye camera to `clearFlags = SolidColor` and `backgroundColor = new Color(0,0,0,0)`.
  **Why:** an opaque clear gives a black background. `OVRCameraRig` is `[ExecuteInEditMode]` and builds its cameras in `Awake`
  (`Scripts/OVRCameraRig.cs:42,216`), so the reference project's belief that the eye cameras exist only at run time is
  **UNVERIFIED**. Do the clear in a runtime component that retries each frame until the centre-eye camera exists
  (`templates/unity/Runtime/PassthroughClear.cs`; `Scripts/OVRCameraRig.cs:691`), which works either way.
- Scene rig: `OVRCameraRig` + `OVRManager` with `isInsightPassthroughEnabled = true` + an `OVRPassthroughLayer` on the rig.
  A stock `OVRCameraRig` leaves passthrough off.
- **"Initialised" is not "visible".** Treat passthrough as showing only when the layer is enabled, not hidden, its
  `textureOpacity > 0`, and the eye camera clears to alpha 0. A safety rule ("passthrough always rendered while the wearer
  walks") has to test all four.
- Depth and camera access both need passthrough running (sections 6 and 7).

## 4. MRUK: loading, singleton, world lock

Build-verified against `mruk-210.0.0 Core/Scripts/MRUK.cs` for 4.1-4.4 except where an item says otherwise; 4.5 is doc-cited.

**4.1 Never let MRUK launch Space Setup.** `LoadSceneFromDevice(bool requestSceneCaptureIfNoDataFound = true, bool
removeMissingRooms = true, SceneModel sceneModel = SceneModel.V1)` defaults the first argument to true, which launches Space
Setup and pauses the app when no rooms are found. `SceneSettings.LoadSceneOnStartup` also defaults to true and requests
`USE_SCENE` in `Awake`. So:

```csharp
// editor setup (SerializedObject on the MRUK component): SceneSettings.LoadSceneOnStartup = false
var result = await MRUK.Instance.LoadSceneFromDevice(requestSceneCaptureIfNoDataFound: false, removeMissingRooms: true);
// open Space Setup only on an explicit user action: OVRScene.RequestSpaceSetup()
```

**Why:** a surprise Space Setup breaks a controlled flow and can disturb the household's saved rooms.

**4.2 Map every `LoadDeviceResult` to a screen state.** Do not collapse to success and failure. The 14 values:
`Success`, `NoScenePermission`, `NoRoomsFound` (say: run Space Setup yourself, then retry), `DiscoveryOngoing` (wait, retry),
`Failure`, `StorageAtCapacity`, `NotInitialized`, `FailureDataIsInvalid`, `FailureInsufficientResources` (retry),
`FailureInsufficientView` (look around), `FailurePermissionInsufficient`, `FailureRateLimited` (retry), `FailureTooDark`,
`FailureTooBright`. Only one discovery runs at a time. **Why:** a silent empty result is otherwise indistinguishable from an
empty house. Read the enum in the pinned package; numeric values beyond the first three were not recorded. An empty string
from `SaveSceneToJsonString` is an error, fail loudly.

**4.3 MRUK needs an `OVRCameraRig` and is a singleton.** One `MRUK` GameObject; the scene must contain the rig before MRUK
`Awake` (it logs an error when `OVRCameraRig.Instance` is null, `MRUK.cs:584-587`). `MRUK.Instance` can be null or destroyed
during `OnDestroy`; use Unity's overloaded null check as truth, and log "restore skipped" instead of throwing.

**4.4 World lock moves the tracking space every frame.** `EnableWorldLock` defaults to true and MRUK rewrites the rig's
`TrackingSpace` each frame (`MRUK.cs:306-330`), overriding your own changes. Unity world poses are therefore not raw
tracking poses while it is on. If you capture or map in your own frame, set `EnableWorldLock = false`, log the
`TrackingSpace` pose, `IsWorldLockActive` and every recenter, and re-test depth against camera frames with it off. Related:
`TrackingSpaceOffset`, `SetCustomWorldLockAnchor(OVRSpatialAnchor, Pose)`; MRUK keeps its world-lock anchor in
`mruk_config.dat` under `persistentDataPath` (native-string evidence, not in C# source; confirm with a file listing on a device).

`EnableWorldLock` is a public field. A feature that toggles it must record it at start (refuse to start if `MRUK.Instance`
is null, never record a false), restore it in a `finally`, and **open a new pose segment on every toggle** because the
coordinate frame changed. **Why:** an audit found a probe that left it changed for the next probe.

**UNVERIFIED on device:** whether `PassthroughCameraAccess.GetCameraPose()` composes with `TrackingSpace`, and the pixel
agreement between depth and camera frames with world lock off.

**4.5 Editor over Link is a convenience.** Camera access in the Editor over Link needs Link v85+ and Horizon OS v85+; scene
data over Link needs the Link setting "Spatial Data over Meta Quest Link"; Space Setup cannot be run over Link. Package
source sets camera access `enabled = false` when it cannot play (`PassthroughCameraAccess.cs:442-448, 470-474`), which looks
like a code bug without that version floor. Acceptance is the standalone sideloaded APK on the headset; scene discovery can
behave differently standalone (errors `-2` runtime failure and `-10035` package untrusted were flagged; **UNVERIFIED on
device**).

## 5. Scene data format, labels, UUIDs, limits

**5.1 Export format.** `MRUK.SaveSceneToJsonString(bool includeGlobalMesh = true, List<MRUKRoom> rooms = null)` always writes
protobuf-JSON `openxr.scene.Scene` in the OpenXR frame (right-handed, +Y up, -Z forward, metres); the overload that takes a
`CoordinateSystem` is obsolete. `LoadSceneFromJsonString` accepts both that and the legacy Unity-frame JSON, which is
input-only. `includeGlobalMesh = true` adds the key `triangleMeshMETA`. Package fixtures are legacy format.

- Write a project-owned, versioned scene schema and a parser from the OpenXR export. Do not depend on the legacy shape.
  **Why:** the first spec assumed legacy; a house-data guard built for the legacy keys could not see the real export and was
  rewritten.
- Generate new-format fixtures in the Editor without a headset: load a hand-authored legacy JSON, then save. Never commit
  fixtures derived from Meta's package (licence, see `references/engine-and-licensing.md`); author synthetic rooms.
- **UNVERIFIED on device:** the base space of serialised poses (raw tracking or world-locked), the `type` and `version`
  strings, and the packed layout of `bytes` fields (vertices as float32, indices as uint32 were assumed).

**5.2 Map labels by name, never by number.** The serialised enum (21 values) numbers `WALL_FACE` as 3; Core's
`OVRSemanticLabels` numbers `WallFace` as 2. The JSON adds `CHAIR`, `OTHER_ROOM_FACE` and `OPENING`, which
`MRUKAnchor.SceneLabels` lacks; the legacy reader accepts `DESK`, `WALL_OPENING`, `PLAYSPACE`. Unknown names map to `OTHER`
with a warning.

**5.3 Invisible walls are not walls.** `MRUKRoom.WallAnchors` includes `INVISIBLE_WALL_FACE` anchors, and Core also sets
`WALL_FACE` on them. Test `INVISIBLE_WALL_FACE` first; exclude `INNER_WALL_FACE` from wall lists. **Why:** an open-plan
boundary would export as a real wall.

**5.4 UUID byte order differs.** New-format JSON writes lowercase canonical strings in raw `XrUuid` byte order, which is
what MRUK's `Utilities.ReverseGuidByteOrder(anchor.Uuid).ToString()` produces (`Utilities.cs:566-575`). That helper is
`internal`, so app code cannot call it: reimplement it (reverse bytes 0-3, 4-5 and 6-7 of `Guid.ToByteArray()`, leave 8-15) in
the project's frame-conversion library with a unit test, and keep the citation as the reference for the behaviour. `.NET Guid.ToString()` of
`OVRAnchor.Uuid` is byte-swapped in the first three groups; legacy JSON uses 32 uppercase hex characters without hyphens.
Generate your own record ids and keep MRUK UUIDs only as references in one canonical form. **Why:** cross-referencing
anchors between device logs, JSON and C# otherwise fails silently.

**5.5 Limits to assume at 210.** No room names. No storey, level or stairs concept. `SceneModel.V2` (High-Fidelity) is
disabled ("V1 will always be loaded") and archived in Meta's docs; no code may depend on it; log `IsHighFidelity`. Room
membership: `MRUKRoom.IsPositionInRoom`; `GetCurrentRoom()` returns the last room entered and is never null once rooms load.
Space Setup caps at 15 rooms and Meta's anchor design envelope is about 200 m2 (doc-cited, one platform page read 2026-12; recorded, not enforced). Levels,
names and overflow beyond the cap must be app data. Treat the scene model as a semantic aid and app-captured geometry as the
source of truth. Re-check on each SDK bump.

## 6. Depth API

Quest depth is a stereo computer-vision estimate, not LiDAR. Devices: Quest 3, 3S and later; not Quest 2 or Pro. Minimum
useful range about 0.2 m, useful to about 4-5 m (community figures).

**6.1 Environment depth needs passthrough running and `USE_SCENE` granted.** `EnvironmentDepthManager` (EDM) is a
one-instance component in `Meta.XR.EnvironmentDepth`; `IsSupported == false` disables it and logs an error (under OpenXR it
needs the Meta Quest: Occlusion feature). EDM does not request `USE_SCENE` itself, and its "waiting for permission" warning
is compiled out of release builds, so a missing permission is a silent hang. After headset sleep the texture can be null and
`IsDepthAvailable` resets: re-await it. For raw capture set `OcclusionShadersMode = None` (soft occlusion adds a per-frame
GPU pass), keep `MaskMeshFilters` empty (masking replaces the texture), and `RemoveHands = false` unless you want hands cut
out.

**6.2 EDM gives no timestamp.** Its frame descriptors carry no timestamp, pose or FOV reachable from app code, and the legacy
`createTime` reads 0. For timestamps, poses, FOVs and near/far use the Unity OpenXR: Meta occlusion subsystem
(`com.unity.xr.meta-openxr` >= 2.5.0 and `XR_META_environment_depth` revision >= 2):

```csharp
var sub = XRGeneralSettings.Instance.Manager.activeLoader.GetLoadedSubsystem<XROcclusionSubsystem>();
// sub.TryGetFrame(...), frame.TryGetTimestamp / TryGetPoses / TryGetFovs / TryGetNearFarPlanes
// log OpenXRRuntime.GetExtensionVersion("XR_META_environment_depth") at start
```

Never invent a timestamp or a zero pose. A missing capture time is "not measured" and is recorded as such. **Why:** an audit
found invented timestamps and zero poses in depth records; without a capture time depth cannot be paired with camera frames.

Do not use Meta's `DepthTextureAccess` building block for capture (doc-cited, one project's lesson): it resamples to a fixed
320x320, carries no timestamp, overwrites its matrix array while a readback is pending (matrices can belong to a newer frame
than the pixels), shares one array across callbacks and reports the RGB camera pose. Snapshot descriptors at dispatch as in 6.4;
detail in `references/performance-and-stability.md`.

**6.3 Two readers; test which works.** Variant A: your own `XROcclusionSubsystem` with EDM disabled, a compute pass and
`AsyncGPUReadback`. Variant B: EDM enabled (`OcclusionShadersMode.None`) plus a read-only `TryGetFrame`; Meta says not to
call `xrAcquireEnvironmentDepthImageMETA` more than once per frame, so B risks a double acquire. Which works is
**UNVERIFIED on device**, as are sampling the swapchain depth `Texture2DArray` from a compute kernel and `AsyncGPUReadback`
on Vulkan. Schedule a device spike for these before building features on either.

**6.4 Frame timing.** Snapshot timestamp, per-eye pose, FOV and near/far in the same `Update` that sees a new native texture
pointer. Meta's reprojection matrices are the shader global `_EnvironmentDepthReprojectionMatrices`; read them in
`Application.onBeforeRender` after EDM's own `onBeforeRender`, and confirm the frame did not change between `Update` and
then. `TryGetFrame` returning false after the first frame only means no new frame yet. **Why:** otherwise the metadata can
belong to a newer frame than the pixels. Log per-eye projection, view and reprojection matrices so an independent host-side
check can recompute the round trip. Record the `TrackingSpace` pose with every frame, reading `worldToLocalMatrix` from the
transform rather than rebuilding it.

**6.5 Linear depth maths** (derived from the projection formulas, not device-checked). Raw texel `r` in [0,1]; `ndc = 2r - 1`; finite far: `z = 2fn / ((f+n) - ndc(f-n))`; infinite far:
`z = n / (1 - r)` (`r >= 1` is invalid). Infinite far means `far == +inf` **or** `far < near`; check both. Meta's own helpers
disagree (one checks both, one only `IsInfinity`; `_EnvironmentDepthReprojectionMatrices[eye]` tests only `IsInfinity(far)`),
so a rebuilt projection can differ. `z` is perpendicular view-space distance, not radial range; compare tape and laser
measurements accordingly. Store linear view-space Z as uint16 millimetres.

Texture size, format and rate are undocumented (community: 320x320 per eye, two-slice array, about 25 Hz). Read them at
runtime and hard-code nothing. **UNVERIFIED on device:** row 0 orientation (record "bottom", "top" or "unknown" and mark it
assumed until measured), the depth timestamp's lead over display time, and whether the capture time is present on the target
OS.

## 7. Passthrough Camera Access

Meta's component is `Meta.XR.PassthroughCameraAccess` (MRUK 81 and later; namespace `Meta.XR`, **not**
`Meta.XR.MRUtilityKit`). Use it, not the AR Foundation camera feature (keep `ARCameraFeature` disabled; the two conflict).
Needs horizonos SDK >= 74 and Quest 3 or 3S.

**7.1 Permission.** Request only `horizonos.permission.HEADSET_CAMERA`. The Unity component checks that one;
`android.permission.CAMERA` alone does not satisfy it and also exposes the avatar cameras. The supported-resolution list is
empty and the component waits forever without the grant. Enable in `OVRProjectConfig` (`isPassthroughCameraAccessEnabled`)
and in `OVRManager` (Passthrough Support, Enable Passthrough Camera Access), regenerate the manifest, verify the
permission, then request it at runtime when the feature starts.

**7.2 One instance per camera side.** One component per eye (Left, Right); a second for the same side fails and gets turned
off. `Destroy(gameObject)` is deferred to the end of the frame, so creating the replacement in the same frame lets the old
component's deferred `OnDisable` switch the new one off. To change resolution:

```csharp
pca.enabled = false;            // OnDisable -> Stop, clears the instance slot, synchronously
Destroy(pca.gameObject);
// next Update: new inactive GameObject -> AddComponent<PassthroughCameraAccess>(); enabled = false;
// set CameraPosition, RequestedResolution, MaxFramerate; then SetActive(true); enabled = true
```

`RequestedResolution` and `MaxFramerate` can be set only while the component is disabled. **Why:** an audit confirmed a
resolution switch turned the second instance off. **UNVERIFIED on device:** whether native `CameraStop` then `CameraPlay`
on the same index in one frame is safe (the app avoids it by restarting one `Update` later); Meta's docs do not describe
changing camera or resolution at runtime.

**7.3 Frame handling.**

- Poll exactly once per frame, idempotent on `Time.frameCount` (a second call registers the same image twice). Run after
  the component's own `DefaultExecutionOrder(-100)` update.
- When `IsUpdatedThisFrame` is true, **in that same `Update`** cache `Timestamp`, `GetCameraPose()`, `Intrinsics` and the
  texture. A later call returns the next image's pose.
- `GetFrameMetadata` for the newest image is often null: retry for a few `Update`s and report late arrivals, never drop
  silently. Exposure or ISO of zero means "unreported".
- Validate the pose (finite, unit quaternion) before use. Read frames with `AsyncGPUReadback`, never the blocking
  `GetColors()`.
- `Timestamp` is a UTC `DateTime`. The monotonic `XrTime`-based value (same base as depth capture time) is the private
  `_timestampNsMonotonic`. Either reflect on it (fragile: pin MRUK) or measure the realtime-to-`XrTime` offset on a headset
  with a fast yaw test. **UNVERIFIED on device.**

**7.4 Geometry.**

- Intrinsics (`FocalLength`, `PrincipalPoint`, `SensorResolution`, `LensOffset`) are in **sensor pixels** with no
  distortion coefficients. The delivered image is a centred crop of the sensor scaled to the requested size (inferred). The
  conversion below is derived, not device-checked:
  `sx = W/Sw`, `sy = H/Sh`, `m = max(sx, sy)` (normalise by it); `x0 = Sw(1-sx)/2`, `y0 = Sh(1-sy)/2`, `cw = Sw*sx`,
  `ch = Sh*sy`; `fx_img = fx*W/cw`, `cx_img = (cx - x0)*W/cw` (same for y). Derive FOV from intrinsics, not display FOV; do
  not hard-code Quest 3 intrinsics. Whether a pinhole model suffices and whether images are already undistorted are
  **UNVERIFIED on device**.
- When projecting pixels into the world use the optical axis as the plane normal. Corner rays from `ViewportPointToRay` give
  a non-rectangular quad, and `2*d*tan(fov/2)` gives wrong sizes when the principal point is offset (Meta's
  `principal-point-offset` reference).
- Validate your own pinhole projection against `PassthroughCameraAccess.WorldToViewportPoint` (`PassthroughCameraAccess.cs:625`)
  with a projection-check file (25 sample points per frame at 1, 2 and 3 m; agreement target 0.5 px). The API's viewport `v`
  is flipped relative to image rows (`image v = (1 - vy) * H`). The native layer flips the texture vertically
  (`flipPcaTextureVertically = true`), so a JPEG encoded from the readback should come out upright (inferred).

**7.5 Documented figures** (Meta, checked 2026-10-30 and 2026-11-10; re-read before relying): 60 Hz, 20-40 ms latency, about
1-2 percent GPU per camera, about 45 MB memory, YUV420. Resolutions: 1280x960 default; 1280x1280 from v83; 1728x1728 from
v209; the image is smaller than what the wearer sees. Record per camera: `GetSupportedResolutions`, `CurrentResolution`,
intrinsics, `LensOffset`, fps, metadata rate. Combined cost of two cameras plus depth plus encoding (thermal, frame time,
battery) is undocumented and **UNVERIFIED on device**.

**7.6 Known issues.** After the first install on a freshly flashed v74 OS the RGB channels may flip (bluish skin): reboot the
headset before debugging colour code. The Meta XR Simulator has no camera access. Validate camera access per account age
group through the real distribution path; a sideloaded build does not establish production permission behaviour.

## 8. Anchors, Space Setup, boundary

- **Space Setup is household state. The app never deletes or edits it.** "Clear physical space history" also erases the
  app's spatial anchors; resuming Space Setup discards manual edits; Meta is removing Space Setup editing (doc-cited, one page read 2026-12; re-check). The human runs
  Space Setup; an app opens it only when the user taps. Never tap "Clear physical space history" while testing.
- **Pulling and pushing app data is UNVERIFIED on device:** that `adb pull` can read the app's external-files folder on a
  retail (non-debuggable) Horizon OS build, that `stat` and `find -exec` exist in the headset shell, and that `adb push`
  can write into `Android/data/<appId>/files` to seed test data (`references/permissions-and-data.md` section 6; the first
  wearer sitting confirms them before any data depends on them).
- Assume clearing space history, a Space Setup resume and a headset reset erase the app's spatial anchors including any
  origin anchor. Design a re-origin step. Known Meta issue: after sleep, saved rooms in multi-storey houses can shift by one
  or two storeys; check relocalisation on resume (**UNVERIFIED on device**).
- Anchors: create with `OVRSpatialAnchor` at an object's pose (`await WhenCreatedAsync()`); save with `SaveAnchorAsync` /
  `SaveAnchorsAsync` and persist the UUID app-side; load with `LoadUnboundAnchorsAsync`, which processes only the first 50
  UUIDs per call, then `LocalizeAsync(timeout)` and `BindTo`. Needs `USE_ANCHOR_API`. `SaveResult.FailureInsufficientResources`
  means no storage. To delete a persisted anchor call `EraseAnchorAsync()` (`OVRSpatialAnchor.cs:643`), then remove its row.
  Keep the UUID-to-content map app-side as a small index file (lowercase canonical UUID strings), written atomically
  (`references/permissions-and-data.md` section 5). Whether saved anchors survive reboot and relocalise in a new session is
  **UNVERIFIED on device**. API detail: the spatial-anchors reference of `hz-unity-meta-core-sdk`. Rooms on other levels may not localise from the current level.
- Local-only apps must never call the sharing and colocation APIs (`ShareRoomsAsync`, `LoadSceneFromSharedRooms`,
  `OVRSpatialAnchor.ShareAsync`). Add a static check that fails the build; keep `ColocationDiscoveryFeature` disabled.
- Boundary suppression needs `com.oculus.permission.BOUNDARY_VISIBILITY` and works only while passthrough renders, and only
  while a capture mode is on (**UNVERIFIED on device**: whether the boundary still blocks movement when not suppressed). A
  feasibility probe should not suppress the boundary; it observes the OS reaction (warning, focus change, pause) instead.
  Do not use whole-app `BOUNDARYLESS_APP`; it forbids immersive modes.
- Horizon OS updates cannot be reliably deferred or rolled back and change behaviour (camera resolutions, depth version,
  scene limits). Record SDK and OS versions in every output manifest and re-run the device probe after each update.

## 9. Headset health signals

A human wearer takes the headset off, opens the system menu and loses tracking. Do not run timed capture assuming continuous
focus. Read these every frame (all from Core SDK, doc-cited, not device-timed):

| Signal | Source | Meaning |
|---|---|---|
| Focus lost | `!OVRManager.hasInputFocus` | system menu, a permission dialog, the guardian |
| Headset removed | `!OVRPlugin.userPresent` | wearer took it off |
| Tracking lost | `!OVRPlugin.GetNodePositionTracked(OVRPlugin.Node.EyeCenter)` | pose invalid |
| Recenter | `OVRManager.display.RecenteredPose` event | new coordinate segment |
| Relocalisation | `TrackingSpace` moves more than 0.2 m in one frame | new coordinate segment |

**Focus handling is doc-cited and UNVERIFIED on device.** Meta documents that the app is paused on focus loss; the order of
`OnApplicationFocus`, `OnApplicationPause` and `hasInputFocus` changes, whether sensors, `AsyncGPUReadback` and background
threads keep running while paused, and what happens on headset sleep were never observed. A wearer sitting that takes the
headset off, opens the system menu, answers a first-install permission dialog and lets the headset sleep, while the app logs
a timestamped line for each of those callbacks and signals, would verify all of it.

Hold the relocalisation flag longer than your watchdog window (4 s against a 3 s watchdog) so the watchdog cannot miss it.
Open a **new pose segment** on tracking-origin change, world-lock toggle, recenter and relocalisation, and never mix poses
across segments. **Why:** these events silently change the frame of every pose logged after them. Flush state on pause and
write atomically (`references/permissions-and-data.md` section 5); the OS stops the process without warning.

Battery, thermal and charger: `SystemInfo.batteryLevel` is -1 when unsupported (treat as null, never 0). A cable can report
`Charging`, `Full` or `NotCharging`; treat all three as "charger connected" and `Unknown` as "not measured" (warn once, do
not read as unplugged). Thermal status through `PowerManager` and `OVRManager.cpuLevel/gpuLevel` (deprecated; report "not
measured"): see `references/performance-and-stability.md`. **UNVERIFIED on device:** whether an unplugged Quest ever reports
`NotCharging`, and how a USB cable, powered strap or power bank report.

## 10. Frame conventions and recording what is unknown

Unity is left-handed (+Z forward); OpenXR is right-handed (+Y up, -Z forward). Quest data mixes both. Put every conversion
in one library with unit tests and define your own world frame in the spec (for example: right-handed, +Y up, +X
right, -Z forward, origin on the floor). **Why:** frame-chain errors were the highest-risk class
in the feasibility gates (camera-to-depth consistency), and one review found a gate metric that could not detect them at
all. Turn world lock off for long captures that rely on your own anchoring.

**Record what you do not know as a measured fact, never as an assumption.** Depth row order, timestamp base, the depth lead
over display time, compute-shader u16 packing, the clock base of Wi-Fi and BLE scan timestamps (elapsed-realtime or uptime;
indistinguishable until the headset has slept long since boot) and `XrTime` conversion
(`xrConvertTimespecTimeToTimeKHR` on a `CLOCK_MONOTONIC` read may be unavailable): write the field as `unknown`/empty and tag
it assumed until a device run measures it. Stamp everything with one session clock
(`SystemClock.elapsedRealtimeNanos`). Tag every Android or Horizon behaviour not yet seen on a headset as **UNVERIFIED** in
code comments and data-format docs, with the doc URL, the fetch date and what would verify it, and keep a table.
**Why:** many calls were documented for stock Android only; the tag stopped reviewers treating guesses as facts.

## 11. Telemetry and OS services you cannot switch off

- MRUK and Core emit unified telemetry events (scene load, world lock, camera start) through OVRPlugin. Consent is
  `OVRPlugin.UnifiedConsent`, but `project_name_hash` is sent regardless, and the manifest always carries
  `com.oculus.telemetry.project_guid`. `Meta.XR.Telemetry.TelemetryBackend.Register/Unregister` can replace the backend.
  Meta's Editor-side and Unity's analytics paths exist even when the APK has no INTERNET permission.
- Horizon OS services outside any app's control (for example "Enhanced spatial services", which can share point clouds, and
  Wi-Fi geolocation) cannot be toggled from the app. List them in the privacy disclosure and ask the owner to check the
  headset setting (the menu path, recalled as Settings, Privacy and safety, Device permissions, is **UNVERIFIED on device**:
  it came from a setup list, and menu names move between Horizon OS releases; confirm on the headset and record the real path). Do not try to switch them from code.
- Say "the app has no INTERNET permission and no analytics SDK" (checkable, `references/project-setup-and-build.md`
  artifact gate), not "nothing leaves the headset". Observe real egress on the router or a PC hotspot with four 5-10 minute
  runs (idle, app capturing, Enhanced spatial services on and off, SDK telemetry consent on and off) and delete the raw
  capture after summarising. **UNVERIFIED on device:** whether SDK or OS telemetry produces egress at runtime, whether a
  Quest joins a Windows hotspot, and whether the Meta XR Simulator sends telemetry (check before using it on a private
  project).

## 12. Wi-Fi and BLE scanning on Quest (UNVERIFIED)

No Meta document or developer report confirms any of this works in a sideloaded app on Horizon OS. Run a short feasibility
probe on a headset before building a feature on it. Everything below is stock Android 12+ behaviour carried over.

| Need | Permissions | Notes |
|---|---|---|
| Wi-Fi scan and results | `ACCESS_FINE_LOCATION` + `ACCESS_COARSE_LOCATION` requested together, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_STATE`, `ACCESS_NETWORK_STATE` | the device Location switch must be on; approximate-only location makes scans fail |
| BLE scan | `BLUETOOTH_SCAN` **without** `usesPermissionFlags="neverForLocation"`; `BLUETOOTH_ADVERTISE` only if you transmit | `neverForLocation` makes Android filter out beacons used for positioning; a merged library manifest can add it, so the APK check must look for it. No legacy `BLUETOOTH` at minSdk 32 |
| Never declare | `INTERNET`, `ACCESS_BACKGROUND_LOCATION` (on Meta's prohibited list), `NEARBY_WIFI_DEVICES`, `BLUETOOTH_CONNECT` | device names come from the scan record |

Meta lists `CHANGE_WIFI_STATE` and the Bluetooth permissions as review-required for store apps (pages dated 2025-11-26 and
2025-04-30 at the time of reading; re-check). Quest has no GPS and locates by Wi-Fi geolocation, so the OS may also send
scan data.

- Android 10+ throttles foreground Wi-Fi scans to about 4 per 2 minutes (all background apps combined: 1 per 30 minutes).
  `SCAN_RESULTS_AVAILABLE` fires for every full scan by the platform or any app; `EXTRA_RESULTS_UPDATED == false` means the
  scan failed and results may be stale. A developer toggle (`wifi_scan_throttle_enabled`) may not exist on Horizon OS; change
  it only with the owner's OK and restore it (`references/permissions-and-data.md` section 3). Receivers for this protected
  system broadcast need no export flag at targetSdk 34.
- `WifiInfo` RSSI can be about 3 s stale; `INVALID_RSSI` is -127 (hard-code it, it is a system API); `getLinkSpeed` returns
  -1 when unknown. Link rate is not throughput; throughput needs traffic and so INTERNET.
- BLE: starting scans too often fails silently (no `onScanFailed`). Keep at least 10 s between starts, add a no-results
  watchdog (restart after 30 s without results), set scan settings explicitly (`setLegacy(true)`, report delay 0 so one
  result arrives per callback, no `onBatchScanResults`). Write the scan-start row together with the watchdog row so a restart
  cannot leave a watchdog row without its start row. Record a beacon only after the advertising-set callback and log the TX
  power the controller chose. Read Bluetooth LE capabilities only while Bluetooth is on.
- Treat a redacted or unparseable SSID as its own counted case. Log reasons as a closed set (`permission_denied`,
  `approximate_location_only`, `location_off`, `wifi_off`, `bluetooth_off`, `no_adapter`, `security_exception`,
  `method_missing`, `call_failed`).
- SSIDs, BSSIDs, Bluetooth addresses and neighbour device names are household data (`references/permissions-and-data.md`
  section 6): never in logcat, never opened by the agent.

## 13. Meta build-time injections

Two Core SDK 210 build processors put surprises in an APK. Both are checked in package source and caught in real builds; the
guards and checks live in `references/project-setup-and-build.md` and `templates/unity/Editor/`.

| Injection | Where | What it does | Rule |
|---|---|---|---|
| Meta XR Operator (`MetaXROperatorBuildProcessor.cs:45,109-124`) | Development Builds only; AAR `XrApiLayer_METAX_operator_unity_android`, package `com.meta.agenticxr` | adds `INTERNET`, `FOREGROUND_SERVICE_MEDIA_PROJECTION`, a media-projection service, `debuggable` | never run or ship a data-holding build as a Development Build; scan the dex for `com/meta/agenticxr`. Release builds log "Excluding ... from Release build" |
| DevAgent (`DevAgentBuildProcessor.cs:34,49-70`, `callbackOrder` 1) | every Android build, release included | writes the build PC's LAN address and an Agent Bridge token into `Assets/Resources/DevAgentSettings.asset`, which is packed into the APK | scrub it with your own `IPreprocessBuildWithReport` at a later order (1000) |

**Why it matters for this file:** XR Operator can capture composited passthrough and list room and furniture entities, so a
Development Build is a privacy leak path as well as a permission change. Meta's in-Editor "AI Tools" panel (AI Agent Bridge,
XR Operator MCP server, Immersive Debugger AI Assistant) can send such data to a cloud model. For an app that holds private
captures: never open that panel, never enable those tools, deny their markers in the install script, and let the agent read
derived numbers only (`references/permissions-and-data.md` section 6).

DevAgent details: clear `serverAddress`, `accessToken`, `witClientAccessToken`, `serverPort` and `enabled` through
`SerializedObject` **in memory**, then re-read them. Meta never creates the asset during a build (`OVRRuntimeAssetsBase.cs:96`),
so an absent asset means nothing is packed, and the scrub must edit the existing object. Do not make the build refuse on the
file contents (that blocked every build); instead verify by scanning the finished APK for the address and token. Restore
Meta's saved values in the post-process step, and fail with a message naming the field if Meta renames a property. Re-read the
set of injected permissions on every SDK upgrade; whether newer versions change these injections is **UNVERIFIED**. Menu
"File > Build" bypasses batch entry points, so the guard must hook the build processor, not just your build method.

## 14. Open questions

Not answered by any source read; each needs a headset or a primary-source check.

- Which `adb shell getprop` property reports the Horizon OS version, and how it maps to the SDK 2xx numbering.
- Depth texture size, format, rate, row-0 orientation and revision of `XR_META_environment_depth` on the target OS.
- Depth variant A against B (section 6.3); `onBeforeRender` ordering against EDM.
- Whether camera and depth frames agree with world lock off; the camera-to-`XrTime` offset; pinhole sufficiency.
- Scene JSON pose base space and `bytes` layout (section 5.1).
- Whether `LoadSceneFromDevice` returns V1 only, and whether `LoadSceneOnStartup = false` still triggers system UI with no
  captured room.
- Standalone scene discovery errors `-2` and `-10035` against Link, and whether a verified developer organisation fixes
  `PACKAGE_UNTRUSTED`.
- Everything in section 12.
- Combined depth plus two cameras plus encoding thermal, frame time and battery over a 45-minute run.
- Whether SDK telemetry or OS services produce egress.
- Meta's Project Setup Tool result for the pinned set (whether it runs under batchmode is unverified; run it once in the Editor and record the output).
- Whether Meta's developer-mode enablement fails on some 2026 builds, and the workaround.
