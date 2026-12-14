# Performance and stability on Quest (Unity)

This file holds the frame-time, threading, IO and memory rules for a Unity app on a Quest headset, plus the crash traps
that come from native calls and GPU readback. It matters most for apps that record sensors (camera, depth, RF, poses) for
a long time, because one stall or one lost frame inside a recording is a defect in the data and a comfort problem for the
wearer. Most numbers here were found by static audit of a real app and by build checks; almost none were measured on a
headset. Each rule says which. Treat every threshold as a starting point and measure it on the first device run
(§12). SDK API detail is in the `hz-unity-*` skills (`references/ecosystem.md`); sensor-specific traps are in
`references/meta-sdk-gotchas.md`.

**Contents:**
[1 Frame budget](#1-frame-budget-and-rendering-settings) ·
[2 Measuring frame time](#2-measuring-frame-time-honestly) ·
[3 Main-thread rules](#3-main-thread-rules) ·
[4 Disk IO and fsync](#4-disk-io-and-fsync) ·
[5 GPU readback](#5-gpu-readback-never-wait-for-it) ·
[6 Paths with no further frame](#6-paths-with-no-further-frame) ·
[7 Pooled buffers and worker encoding](#7-pooled-buffers-and-worker-encoding) ·
[8 JNI and Java workers](#8-jni-and-java-workers) ·
[9 One owner per queue](#9-one-owner-per-queue) ·
[10 GC cuts, logging cost, UI](#10-gc-cuts-logging-cost-and-ui) ·
[11 Sensor frames: PCA and depth](#11-sensor-frames-pca-and-depth-readers) ·
[12 Device signals and the first run](#12-device-signals-thermal-memory-battery) ·
[13 Crash-safe recording](#13-crash-safe-recording) ·
[14 Compute shaders](#14-compute-shaders-and-depth-conversion) ·
[15 Traps table](#15-quick-reference)

## 1. Frame budget and rendering settings

Quest runs at 72, 90 or 120 Hz. At 72 Hz one frame is 13.89 ms. One garbage collection, one synchronous file operation
or one blocking native call is enough to drop a frame, and dropped frames cause discomfort.

Rendering settings that must be right (doc-cited from Meta's review guidance; the Project Setup Tool and
`references/project-setup-and-build.md` enforce most of them):

| Setting | Value | Why |
|---|---|---|
| Render pipeline | URP | Meta's tooling and samples target it |
| Graphics API | Vulkan first (only) | Depth API needs it; wrong order fails the setup rule |
| Colour space | Linear | Required for Meta XR Core SDK with Unity OpenXR |
| Stereo mode | Single Pass Instanced (multiview) | Other modes roughly double GPU cost |
| HDR, post-processing, screen-space effects | Off unless needed | Fill-rate cost on a mobile GPU |
| Real-time shadows | Only if essential | Same |
| Physics timestep | Equal to the display period; simple colliders; 4-6 solver iterations | Avoids physics steps that straddle frames |

Draw-call guide for Quest 3 and 3S (profiling starting points, not limits): about 200-300 is busy, 400-600 medium,
700-1000 light; 1.3-1.8 million triangles.

Apps that use passthrough features are capped at CPU level 3 and GPU level 2; levels 4 and 3-4 are available only
without passthrough (doc-cited, Meta CPU/GPU levels page, updated 2026-11-30). A mixed-reality app therefore has less
headroom than a VR sample suggests.

**UNVERIFIED on device:** the combined cost of depth, two camera streams and encoding. Meta publishes no figures. Measure
frame-time p95, queue backpressure, thermal status and battery drain per minute on the headset before committing to
capture rates (§12).

## 2. Measuring frame time honestly

**Rule: compute frame intervals from `Time.unscaledTimeAsDouble` (or your own Stopwatch clock), never from float
`Time.unscaledTime` differences.**
**Why:** a float second counter quantises to about 15 microseconds from 128 s of uptime (about 61 microseconds at 1000 s;
1/128 s only after about 18 h). That alone is enough to make a "p95 <= 13.9 ms" gate (limit 11 microseconds over the
13.889 ms period) pass or fail at random on a perfectly paced 72 Hz app, depending on how long it has been running.

```csharp
// Called once per Update. Keep the previous value in a double field.
double now = Time.unscaledTimeAsDouble;
double frameMs = (now - _lastFrameTime) * 1000.0;
_lastFrameTime = now;
bool dropped = frameMs > 1.5 * _periodMs;   // judge on dropped frames, not on p95 alone
```

Rules for the metric itself:

- **Read the real display rate** once at start (`OVRPlugin.systemDisplayFrequency`, claim checked against Core SDK 210
  source) and write it to the output. Treat 0 as unknown: record null and log a warning. Thresholds follow the actual
  rate (72, 90 or 120).
- **A gate of "p95 <= period" cannot pass.** A 72 Hz period is itself 13.89 ms, so normal jitter exceeds it. Even in double
  precision, a limit 11 microseconds above the period is not achievable. Use p95 as characterisation only and gate on
  dropped-frame rate: intervals longer than 1.5 periods, counted per second.
- **A single dropped frame hides** in a p95 over 120 frames and in a ">50 ms" counter (27.8 ms and 41.7 ms are drops at 72
  Hz). Count "seconds containing a dropped frame" (`frame_ms_max > 1.5 x period`) as well.
- **Name the metric correctly.** An Update-to-Update interval is "main-thread Update interval". It does not capture app GPU
  time or compositor stale and dropped frames. Cross-check with the OVR Metrics Tool during the run. Sampling
  `XRDisplaySubsystem.TryGetDroppedFrameCount` at 1 Hz is attractive but **UNVERIFIED on device** (Quest 3, OpenXR); write
  an empty cell and one warning when it returns false.
- **Include the first sample.** The start-of-run hitch is in row 0; skipping it hides the largest stall.
- **Exclude pauses explicitly** (focus loss, permission dialog, headset removed) plus a short settle (about 1 s after
  resume), and require a floor on analysed time. A run that was paused almost all the time must not pass because the
  excluded windows left nothing to fail on.

Proposed stats row at 1 Hz (thresholds PROPOSED, not device-verified): frame count, p95, max, frames over 50 ms,
dropped-frame seconds, resident memory, native heap, queue depths, thermal status, battery, free storage, and an `io_ms`
column recording what the main thread spent on IO that second (§4). Require zero stalls (a frame over 50 ms outside pause
windows) and a non-positive memory slope after the first 60 s.

## 3. Main-thread rules

- **No allocations in `Update`.** No string concatenation, `FindObjectsOfType`, LINQ or new lists per frame. Cache and
  reuse `StringBuilder` and `List<T>`; use indexed `for` loops over `IList`.
- **Move file IO, image encoding and GPU readback off the main thread** or spread them across frames (§4, §5, §7).
- **No per-pixel managed loops** over camera or depth data. Use a compute shader or bulk native copies.
- **Do not hash or seal whole output folders on the main thread.** Hash each file once, where its bytes are already in
  hand (encoder thread for images, an `IncrementalHash` wrapper on append streams). Finish the manifest on a plain
  background thread that only hashes files nobody hashed. That thread must not call JNI-backed logging (§8); it hands
  its findings to the main thread through a poll.
- **Do not `??` on `UnityEngine.Object`.** Destroyed objects are "fake null" and `??` keeps them. Use `== null`.
- **Culture:** format dates and numbers with `CultureInfo.InvariantCulture`. The device culture otherwise leaks into
  timestamps and CSV cells.

## 4. Disk IO and fsync

**Rule: keep `fsync`, file create, rename and memory-info calls off the main thread. Where that is not yet possible,
stagger the fsyncs and measure them.**
**Why (audit finding, not measured on device):** an audit found a 5 s fsync of all open streams on the main thread, about
26 stalls from depth-frame commits inside one 60 s rate window, and a per-second memory-info call inside the frame window
being measured. Each of these lands in the very window the stall gate reads.

- `FileStream.Flush(false)` is cheap: call it about every 1 s.
- `FileStream.Flush(true)` is an fsync and is a visible hitch on Quest storage. Run it about every 5 s, **one stream per
  tick** (round robin, starting about half a period early so each stream still syncs within the period), not all streams
  in one frame.
- Time every fsync with a `Stopwatch` and record it (`io_ms`) so the stall is measured, not inferred.
- Final checkpoint and finish may fsync synchronously.
- **Never move a `FileStream` to another thread.** It is not thread-safe. Give one writer thread ownership of its streams
  from creation, and talk to it through a bounded queue.
- Order flushes so a crash leaves dangling references in one direction only: events, then JSONL, then CSV (the file that
  refers to the others last).
- Commit large per-frame files (depth, images) on a bounded background writer thread: create, write, flush, fsync and
  rename together cost about 1 s of continuous stutter per spot when done on the main thread.

## 5. GPU readback: never wait for it

`AsyncGPUReadback` callbacks are delivered by a later step of the player loop. Anything that blocks the main thread while
waiting for them can never succeed.

**Rule: never `Sleep`, `Wait`, `Join` or drain on the main thread while a worker (or the main thread itself) waits for an
`AsyncGPUReadback` result.**
**Why:** an audit found stop paths that slept the main thread for 3 s then 4 s and joined a thread for 2 s while waiting
for readbacks that the same thread had to service. The stop hitched, the last frames were lost, and the loss was
reported as encode failures. On pause and destroy paths this is also an ANR risk (the Android input-dispatch limit is
5 s).

Do not rely on `AsyncGPUReadback.WaitAllRequests()`: Unity documents that it stalls CPU and GPU and does not say that
callbacks run. Use it only as a short last-resort fallback on pause or destroy.

**Pattern: make stop a multi-frame state.** Keep calling `Update` while a pump drains the readbacks, with a wall-clock
deadline after which whatever is left is failed loudly.

```csharp
enum Phase { Running, Finishing, Sealing, Done }

void RequestStop() { OnStopRequested(); _phase = Phase.Finishing; _deadline = Time.unscaledTimeAsDouble + 3.0; }

void Update()
{
    if (_phase != Phase.Finishing) return;
    bool idle = PumpFinishing();                     // drain writers and completed readbacks; true when nothing pending
    if (idle || Time.unscaledTimeAsDouble > _deadline)
    {
        if (!idle) AbortPending("ended before the GPU readback completed");  // fail through the normal failure path
        _phase = Phase.Sealing;                      // hand the folder to the background sealer
    }
}
```

A worker that waits for a readback must also leave its wait loop on a volatile stop or abort flag, not only on a timeout:
`while (!req.done && !_stop && !_abortPending && waited < ReadyTimeoutMs)`.

**Teardown:** set a `_disposed` flag first; check it in every readback callback and release the buffer there. Do not
`Release()` a `ComputeBuffer` a readback may still be reading (Unity's behaviour is undocumented) and do not call
`WaitAllRequests()` in `Dispose`.

## 6. Paths with no further frame

On `OnApplicationPause`, focus loss, headset removal and `OnDestroy` there is no guaranteed next `Update`.

**Rule:** do one pump, fail every still-pending readback with a reason, write counters only after that, and wait for the
sealer thread with a bounded timeout so the output folder is not left half written.

- Suggested bounds: about 2 s on pause, 5 s on destroy, about 0 on focus loss. Keep the sum of bounded waits under about
  4 s.
- **Why:** without the wait the folder stays marked "recording" and the final log marker is never emitted.
- **UNVERIFIED on device:** whether Horizon OS keeps non-main threads running while the app is paused. The design must not
  depend on either answer: seal from the main thread's last pump plus a bounded wait, and treat a missing marker as a
  crash on recovery (§13).
- **UNVERIFIED on device:** whether the frame loop keeps running while a runtime permission dialog is open. If it is
  suspended, an adb stop broadcast may not reach the app until the dialog closes.

## 7. Pooled buffers and worker encoding

Camera frames are large: a 1280x1280 RGBA frame is about 6.5 MB, and two eyes at about 30 Hz is on the order of 60 copies
per second. Allocating one array per frame produces large-object garbage and visible stutter.

**Rule: pre-allocate a buffer pool before the measurement window, rent in the readback callback, copy, release. On
exhaustion fail loudly and count it. Never silently `new byte[]`.**
Check the pool size against the headset heap (20 buffers of 6.5 MB is 130 MB per eye size).

```csharp
// Start the request only when a consumer accepts the frame; otherwise skip it and count the skip.
AsyncGPUReadback.Request(tex, 0, TextureFormat.RGBA32, req =>
{
    if (_disposed || req.hasError) { _failed++; return; }
    var buf = _pool.TryRent();                       // pre-allocated byte[] with a length field
    if (buf == null) { _poolExhausted++; return; }   // loud: counted and reported, never allocated here
    req.GetData<byte>().CopyTo(buf.Bytes);           // NativeArray is valid only inside this callback
    _encoder.Enqueue(buf);                           // the encoder thread returns it to the pool
});
```

- **Bound every queue.** A hard cap on the encode queue (8 was used) plus a ready-timeout; report overflows as events and
  counters.
- **Encode on a dedicated worker thread** with `ImageConversion.EncodeArrayToJPG(raw, format, width, height, 0, quality)` (for example
  `GraphicsFormat.R8G8B8A8_UNorm, (uint)w, (uint)h, 0u, 75`; the third and fourth sizes are `uint`, rowBytes 0 means
  tightly packed), not `Texture2D.EncodeToJPG` on the main thread. **UNVERIFIED:** Unity does not document `EncodeArrayToJPG` as
  thread-safe off the main thread; the reference app used it that way and had no device failure reports. Verify on the
  headset and keep a main-thread fallback switch.
- **Completion callbacks marshal back** to the main thread through a queue drained in a `Pump()`.
- **A naive 16-bit PNG encoder** makes about 0.6-1.1 MB of garbage per eye frame. Reuse an encoder-owned raw buffer and one
  `MemoryStream`, write chunks into one pooled output buffer with an incremental CRC, reduce Adler-32 in 5552-byte
  blocks, and throw (do not grow) when a pool buffer is too small.
- **Camera frames are privacy data** (§11 and `references/permissions-and-data.md`): heavy processing stays on the
  device and off the render thread, and any off-device transmission falls under Meta's data policy.

## 8. JNI and Java workers

Two ways to run Android work safely. Prefer the first.

### 8a. Java owns the worker thread; C# drains once per frame

**Rule: put Wi-Fi, Bluetooth and other blocking Android calls in a Java plugin
(`Assets/Plugins/Android/*.java`, compiled by Gradle) that runs on its own `HandlerThread` and fills a
`ConcurrentLinkedQueue`. C# drains it with one JNI call per `Update`.**
**Why:** the Unity thread never blocks on binder or IO calls, and Java-owned threads avoid the JNI attach problem
entirely. Design from one app. Build-verified 2026-12-13: Gradle compiled such a plugin into a non-Development APK,
and its classes were present in `classes.dex`. Its behaviour and per-frame cost on a headset are **UNVERIFIED on
device**, and only synthetic C# runs exercised the drain. If you turn on Minify for release, check the plugin classes
are still in the dex after the first minified build. If they are missing, add keep rules in the project's custom ProGuard
file (Player Settings, Publishing Settings; not exercised on the reference app).

- **Cap the drain** per frame by entries and by characters (2000 entries and 400000 characters were used) and **cap the
  queue** itself (200000 records). Count dropped and late records.
- **Close intake atomically in `stop()`** under a lock so late callbacks cannot reach the next run. A race that let one
  record in at stop marked a healthy run as lossy.
- **Generation guard:** keep a generation counter under a lock; every `Runnable` and callback captures it and returns if
  stale. On await timeout call `removeCallbacksAndMessages(null)` and refuse `start()` while the old worker is alive.
  Otherwise a timed-out `stop()` leaks teardown into the next run.
- **Nothing thrown into Unity.** Catch every exception in the plugin and emit it as a record (`SecurityException` or
  `NoSuchMethodError` as "call failed", anything else as "read failed"). Give a stop-teardown timeout its own record
  so it is not misreported as a call failure.
- **Queue records as text** with free text escaped.
- **Time every JNI call** with a `Stopwatch` on the main thread, write the times to a file, and gate on
  p95(call + process) at or below 2000 microseconds. Without a per-call timing file the main-thread cost criterion can
  pass with nothing measured. Synthetic runs gave p95 541 microseconds; device numbers are not known.
- Pure Java logic goes in plain classes with no Android imports and a `main()` self-check, because `-Compile` and
  EditMode runs do not compile `.java` plugins (`references/project-setup-and-build.md`).

### 8b. A managed thread must attach before calling Java

A `System.Threading.Thread` that calls `AndroidJavaClass` (for example `android.util.Log`) must first call
`AndroidJNI.AttachCurrentThread()` and call `DetachCurrentThread()` in a `finally` on every exit path.
**UNVERIFIED on device:** whether an unattached call aborts the process on this Unity version; Unity's documentation says
a custom thread must attach first, and the reference app's encoder thread logged through JNI with no attach anywhere.

Simpler and safer: **make the logger thread-aware.**

```csharp
static int _mainThreadId; static AndroidJavaClass _androidLog;
public static void InitOnMainThread()               // call once, eagerly, from Awake on the main thread
{
    _mainThreadId = Thread.CurrentThread.ManagedThreadId;
    _androidLog = new AndroidJavaClass("android.util.Log");
    Application.SetStackTraceLogType(LogType.Log, StackTraceLogType.None);
}
public static void Write(string line)
{
    Debug.Log(line);                                 // thread-safe
    if (Thread.CurrentThread.ManagedThreadId == _mainThreadId) _androidLog.CallStatic<int>("i", Tag, line);
    else Pending.Enqueue(line);                      // ConcurrentQueue<string>
}
public static void DrainOnMainThread() { while (Pending.TryDequeue(out var l)) _androidLog.CallStatic<int>("i", Tag, l); }
```

Call `DrainOnMainThread()` from `Update` and once more at the end of a run. The template is
`templates/unity/Runtime/MainThreadLog.cs`. **Why:** the marker lines that `scripts/install-and-launch.ps1` greps for
would otherwise be lost or crash the app.

**Do not move `StatFs` or memory reads to a background thread** without attaching the thread (§10, §12).

## 9. One owner per queue

**Rule: every drainable queue (poses, events, the adb command channel) has exactly one consumer. Make ownership an
explicit switch, and fail loudly if a second consumer drains in the same frame.**
**Why:** a base class that also drained and discarded samples ran before the orchestrator that owned the drain, so the
session's pose log and segment list stayed empty with no error. Two consumers of one queue starve each other silently.

Likewise keep exactly one consumer of the adb command queue (`templates/unity/Runtime/CommandChannel.cs`).

## 10. GC cuts, logging cost and UI

- **Typed row writers.** A generic string-building CSV row cost about 4.2 KB of garbage per row (12 KB per frame for a
  per-frame pose log). Write rows with a typed formatter into a reused `byte[]`
  (`double.TryFormat(span, out n, "R", CultureInfo.InvariantCulture)` into a reused `char[]`). Throw on NaN, overflow
  or column-count mismatch rather than truncating. Use static byte tokens for device names, and swap-buffer lists for
  pose drains. .NET 9 formatting in a shadow test project may differ from Unity's Mono and IL2CPP, so run such a test
  once as an EditMode test as well.
- **Logging cost.** On the device build call `Application.SetStackTraceLogType(LogType.Log, StackTraceLogType.None)` and
  keep `ScriptOnly` for `Error` and `Exception`: resolving a script stack trace for every `Debug.Log` line is a
  per-line cost. Emitting each marker both through JNI `android.util.Log` and `Debug.Log` doubles logcat output; decide
  which one is the grep target. Rate-limit any log site that fires per frame or per record (first occurrence, then every
  Nth, count the rest), especially inside `Application.onBeforeRender`.
- **Aggregate repeated failures.** A bad drain of sensor records can emit thousands of malformed-record lines. Log the
  first per record type, then every 100th with a count, and keep the full detail in the session event file.
  Distinguish "redacted by the platform" from "failed to parse" and count them separately.
- **`StatFs`.** `android.os.StatFs` through `AndroidJavaObject` allocates Java objects on every call. Cache the root path
  string and one `StatFs` object, call `restat(path)` for a fresh value, and read it at 1 Hz at most (reuse the value
  for stats rows). `restat` can throw `IllegalArgumentException`, which surfaces as `AndroidJavaException`: convert it to
  a loud application error.

```csharp
_stat = new AndroidJavaObject("android.os.StatFs", root);   // once
// at most once per second:
_stat.Call("restat", root);
long free = _stat.Call<long>("getAvailableBytes");
```

- **Dirty-driven UI.** Rebuilding uGUI text every frame forces canvas and mesh rebuilds. Do placement per frame, but
  rebuild text only when a cheap key changes (selection, mode, references of the status, detail and summary strings)
  with a 4 Hz backstop. Reuse one `StringBuilder`, avoid boxing in counter formatting, and assign `Status` only when the
  displayed text changes (once per displayed second for countdowns). Panel sizing and placement are in
  `references/headset-ux.md`.
- **Render-time work.** Glowing overlays, alpha-blended full-field effects and extra passes are the biggest remaining
  GPU risk in such an app; only a headset run with the frame-time probe confirms them.

## 11. Sensor frames: PCA and depth readers

Sensor-specific API facts live in `references/meta-sdk-gotchas.md`. These are the timing and threading rules that belong
with performance because getting them wrong shows up as stutter, mismatched data or lost frames.

### Passthrough Camera Access (PCA)

- **Poll once per `Update`, and make the poll idempotent on `Time.frameCount`.** A second call registers the same image
  twice.
- **When the component reports an update this frame, cache immediately:** timestamp, camera pose, intrinsics and texture
  reference. A later call returns the next image's pose.
- **Poll after PCA's own update.** PCA runs at `DefaultExecutionOrder(-100)`; your poll must run later in the same frame.
- **Frame metadata for the newest image is often null.** Retry for a few `Update`s and report late arrivals. Never drop
  them silently. Exposure and ISO of zero mean "not reported", not zero.
- **Validate the pose** (finite, unit quaternion) before using it.
- **One `PassthroughCameraAccess` per camera position** (Left and Right may run together). A second instance for the
  same position logs an error and fails to play, so the new one is disabled. To change resolution, disable and release the old one, wait one frame, then create the new one. Whether stop and play on the same
  camera index in the same frame is safe is **UNVERIFIED on device**; the reference app restarted one `Update` later.
- **Read pixels with `AsyncGPUReadback` (§5, §7), not `GetColors()`,** which blocks.
- **Combined cost** of two cameras at 1280x1280 or 1728x1728 plus depth plus encoding is **UNVERIFIED on device**; Meta
  documents about 1-2 percent GPU per streamed camera and about 45 MB (Meta pca-overview; checked 2026-11), nothing
  combined.

### Environment depth: two readers

You can read depth through your own `XROcclusionSubsystem` with `EnvironmentDepthManager` disabled (reader A), or with
the manager enabled, shaders mode `None`, and a read-only `TryGetFrame` (reader B). **Which is safe from double-acquire
errors is UNVERIFIED on device.** Meta says not to acquire more than once per frame. Rules that hold for both:

- **Snapshot** timestamp, per-eye pose, field of view and near/far planes in the same `Update` that observes a new native
  texture pointer. Otherwise metadata can belong to a newer frame than the pixels.
- **Read Meta's reprojection matrices** (global `_EnvironmentDepthReprojectionMatrices`) in `Application.onBeforeRender`,
  after the manager's own `onBeforeRender`, and confirm the frame did not change between `Update` and
  `onBeforeRender`. Whether your callback runs after the manager's is **UNVERIFIED on device**.
- **`TryGetFrame` returning false after the first frame** means "no new frame yet".
- **The Meta `DepthTextureAccess` building block is not usable for capture:** it resamples to a fixed size, has no
  timestamp, overwrites its matrix array while a readback is pending, hands the same array to every callback and reports
  the RGB camera pose. Snapshot descriptors at dispatch time and attach them on readback completion.
- **Treat a missing capture time as "not measured", never zero.** Do not invent timestamps or zero poses.
- **Record depth row order as "unknown" until measured**, and never record zero for a failed readback; count
  `readback_failed`.

## 12. Device signals: thermal, memory, battery

All of these are **UNVERIFIED on Horizon OS** until a headset run returns real data. Check each on the device before
depending on it.

| Signal | How to read it | Rule |
|---|---|---|
| Thermal status | `PowerManager.getCurrentThermalStatus()` at 1 Hz (0 NONE ... 6 SHUTDOWN), plus an `OnThermalStatusChangedListener` through an `AndroidJavaProxy` | If unavailable, write an empty cell and one warning event. Report "no OS thermal warning" as *not measured*, never as a pass |
| Resident memory | `Debug.getPss` (JNI) | A return of 0 is a failure, not a measurement. It can be slow: do not call it once a second on the main thread inside the window you measure |
| Native and managed heap | `Profiler.GetTotalAllocatedMemoryLong` and friends | Cheap, but returns 0 when the profiler is unavailable |
| Free storage | `StatFs` (§10) | 1 Hz at most |
| Battery | `SystemInfo.batteryLevel`/`batteryStatus` (the signal `references/meta-sdk-gotchas.md` section 9 uses for the charger pause; use the Android battery intent only if you read it consistently with that spec; what an unplugged Quest reports is UNVERIFIED) | Record drain per minute; a general-use life of about 2.2-2.5 h is uncited, UNVERIFIED |
| Dropped frames | `XRDisplaySubsystem.TryGetDroppedFrameCount` | §2 |

For memory reads: cache the `AndroidJavaClass` for the adapter's life and dispose it, wrap each source in its own `try`
(one failing must not discard the other), record the read duration as a column, never repeat a stale value silently, and
ideally sample on a Java `HandlerThread` at 1 Hz that exposes volatile values. If a managed thread must read them, attach
it (§8b), cache the JNI handles and detach.

**The first device run is a measuring run, not a verdict.** Log `fsync_ms`, `io_ms`, memory-read time, JNI call time and GC
counts, so the estimates in this file become data. A combined-load run (storage, thermal, memory and stalls together, 45
minutes was used) needs a duration floor on analysed time, a thermal reading and the memory slope. All thresholds
in this file were PROPOSED, none device-verified.

## 13. Crash-safe recording

A run killed by a crash, a flat battery or a force-stop is normal on a headset. Plan for it.

- **Write headers and start-of-run files in the first frame.** Flush and fsync once at start. Mark clean ends in the
  manifest.
- **Flush every 1 s and fsync every 5 s** so a crash or `am force-stop` loses at most about 5 s (§4).
- **Mark a recording complete only after every queued image write has finished.** An audit found a stop path that could
  mark a recording complete first.
- **Recover on the next start.** A session found "paused" or "recording" at app start is treated as crashed; say that the
  photos were kept. Untransferred sessions are the main data-loss risk, especially across uninstalls
  (`references/permissions-and-data.md`).
- **The analyser classifies damage as data loss,** not as a violation or a fake failure.
- **Stop rule for adversarial review of a recording format.** Ten review rounds on one analyser rewrote its contract ten
  times, and most findings were corner cases of crashed runs. Agree at the start that review stops when only low
  findings remain.

## 14. Compute shaders and depth conversion

- **NaN checks can be optimised away.** A NaN test in a compute shader that converts depth to millimetres was removed by
  the compiler (the build raised a warning). Test with bit patterns instead.
- **Convert depth with a compute shader** at native resolution, read back asynchronously, and pack two `u16` values per
  `uint` so the readback is one bulk `NativeArray.CopyTo(byte[])`. Verify the kernel on a GPU first and keep a managed
  fallback. The `u16` packing and whether `AsyncGPUReadback` of compute output works on Vulkan are **UNVERIFIED on
  device**.
- **Decide early whether CPU depth readback is fast enough.** It was the plan's top risk. Make it a feasibility probe
  (`references/testing-and-bugs.md`) before building the pipeline around it, and name the fallback (a global scene mesh
  plus photogrammetry).
- **Whether a compute kernel can sample the swapchain depth `Texture2DArray`** is **UNVERIFIED on device**.

## 15. Quick reference

| Symptom or risk | Cause | Section |
|---|---|---|
| Frame-time gate fails at idle | Float time, or limit equal to the period | 2 |
| Stop hitches or loses last frames | Main thread waits for a readback | 5 |
| Folder stuck "recording" after pause | No further frame; no bounded seal | 6 |
| Periodic multi-frame stalls while recording | fsync or file create on the main thread | 4 |
| GC spikes every second | Per-frame string, list or array allocation | 3, 7, 10 |
| Log lines missing or process abort at stop | JNI from an unattached managed thread | 8b |
| Pose log empty, no error | Two consumers of one queue | 9 |
| Depth pixels do not match depth pose | Metadata read later than pixels | 11 |
| Second camera instance silently off | PCA allows one instance | 11 |
| Run passes with no thermal data | Missing reading counted as pass | 12 |
| Recording unreadable after force-stop | No early header; completion flagged too early | 13 |
| NaN depth values slip through | Compiler removed the check | 14 |
