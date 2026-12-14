# Windows build host for a Quest app

The host half of a Quest project: installing the pinned Unity editor and its Android modules, who does the licence and
account steps, how batch mode is wrapped and its log read, how adb reaches a headset (USB or Wi-Fi), the preflight that
reports what is missing, and the Windows and shared-machine traps around all of it. Nothing here needs a headset except
the adb sections. The version numbers to install come from `references/platform-currency.md`; what the project settings
must contain is in `references/project-setup-and-build.md`.

**Contents:** [1 · Who does what](#1--who-does-what) ·
[2 · Install the editor and Android modules](#2--install-the-editor-and-android-modules) ·
[3 · Licence activation](#3--licence-activation) ·
[4 · Batch mode through one wrapper](#4--batch-mode-through-one-wrapper) ·
[5 · Reading the Editor log](#5--reading-the-editor-log) ·
[6 · Finding adb and aapt2](#6--finding-adb-and-aapt2) ·
[7 · Developer mode and the first USB connection](#7--developer-mode-and-the-first-usb-connection) ·
[8 · Wireless adb](#8--wireless-adb) ·
[9 · Preflight](#9--preflight) ·
[10 · PowerShell, Bash and encoding on Windows](#10--powershell-bash-and-encoding-on-windows) ·
[11 · Elevation](#11--elevation) ·
[12 · A shared build host](#12--a-shared-build-host)

Confidence labels: **verified** means it ran on a build host during the reference project (a Quest 3 mixed-reality app
built 2026-12-12/13). No headset was attached to that build host, so every device-side statement is documentation or
parsed canned text unless it says otherwise. **doc-cited** means taken from Unity or Meta documentation. **UNVERIFIED on device** means it was written from documentation or parsed from canned text and no
headset ever confirmed it; the sentence says what would.

---

## 1 · Who does what

An agent cannot do several of the steps below, and it must not try. Batch them into one numbered checklist for the
owner, then let `scripts/quest-preflight.ps1` report which are still open (§9).

| Step | Owner | Why not the agent |
|---|---|---|
| Sign in to Unity Hub, accept terms, activate a licence | Human | Identity and licence terms (§3) |
| Tick the Android SDK/NDK licence box in Unity Hub | Human | Licence acceptance |
| Create the Meta developer organisation, verify the account, turn on Developer Mode in the phone app | Human | Accounts, a phone, SMS or payment verification |
| Accept "Allow USB debugging" in the headset | Human, headset on head | The prompt appears only to a wearer |
| Install the Oculus ADB driver, if `adb devices -l` does not list the headset | Human or UAC-approved script (§11) | Driver install needs elevation; ask first |
| Reboot, or accept a pending restart | Human | Shared machine (§12) |

The agent writes the steps as numbered instructions. It does not simulate them, sign in "just to check", or click
through a licence dialog with a screen-control tool.

---

## 2 · Install the editor and Android modules

Install exactly the editor in the pin set (`references/platform-currency.md`), never "latest". The editor is about
4.2 GB to download (8.4 GB installed) and the Android modules add about 2.6 GB; first import of a project is many
minutes more.

**Look up the changeset through Unity's release API**, then hand the Hub a deep link:

```powershell
curl.exe -s "https://services.api.unity.com/unity/editor/release/v1/releases?version=6000.3.30f1"
Start-Process "unityhub://6000.3.30f1/2fdaaa454674"      # version/changeset from the API answer
winget install --id Unity.UnityHub -e                     # only if Hub itself is missing
```

(Version and changeset shown are the pin verified 2026-12-12; re-verify, see `platform-currency.md`.)

Modules to tick in the Hub dialog:

| Module | Hub id | Needed |
|---|---|---|
| Android Build Support | `android` | Yes |
| OpenJDK | `android-open-jdk-17.0.21+9` | Yes |
| Android SDK and NDK Tools | `android-sdk-ndk-tools` | Yes (NDK r27c, build-tools 36.0.0, platform-tools 37.0.1, platforms 34-37 at the pin) |
| Microsoft Visual Studio | | **No: untick it** |

- **Untick Visual Studio on a shared machine.** The pre-ticked module returned exit code 3010 (restart required) and
  left a pending reboot on a workstation where reboots need an explicit OK. Report 3010, never act on it.
  **Why:** a reboot drops every stream and session on a shared host.
- The Android modules are not optional extras. Without them the failure is late and misleading: *could not switch
  active build target to Android*, after a long import.
- If the official `unity` CLI is present, `unity doctor --ci --format json` is a cheap pre-build check, and
  `unity install <version> -m android --child-modules --accept-eula --yes` installs modules, but only after the owner
  has accepted the licences (**doc-cited**, Meta's `hz-unity-build-deploy` skill; not run here). The wrapper in §4 does
  not depend on the CLI.
- The editor path is normally `C:\Program Files\Unity\Hub\Editor\<version>\Editor\Unity.exe`. If it is not there, look
  in the Hub's `secondaryInstallPath.json`, then `editors-v2.json` or `editors.json` under `%APPDATA%\UnityHub`.
  Android support lives under `...\Editor\Data\PlaybackEngines\AndroidPlayer` with `OpenJDK`, `SDK` and `NDK` below it.
  Preflight checks those directories by name (§9).
- Use the JDK shipped in that `AndroidPlayer\OpenJDK` folder for any Java tool. Do not assume `java` is on `PATH`.

---

## 3 · Licence activation

Unity needs an activated licence for batch mode as well as the GUI. **Activation is a human step**; an agent never
signs in, accepts terms, passes licence arguments, or returns a licence. Whether Unity Personal is permitted for the
product is the owner's ruling, recorded with the quoted terms in `references/engine-and-licensing.md`, not decided here.

The human does: Unity Hub, Settings, Licenses, Add, Get a free personal licence (or the licence they hold).

**How to verify it worked, without activating anything:**

```powershell
Test-Path "$env:LOCALAPPDATA\Unity\licenses\UnityEntitlementLicense.xml"   # True after activation on one machine (seen once, doc-cited); a licensed machine was also seen with no such file
```

The entitlement file path is **doc-cited and seen on one machine only**; a Unity 6000.3.30f1 compile also completed
licensed with neither it nor `Unity_lic.ulf` present. `scripts/quest-preflight.ps1` checks the entitlement file and
`Unity_lic.ulf` and reads the newest editor log, and a log reporting no valid licence overrides any file. A batch-mode Editor log contains a line `Product: Unity Personal` (or
`Pro`, `Plus`) once a licence is active.

- **Do not rely on a `.ulf` file.** Newer Hubs keep the licence in their licensing client and write no
  `Unity_lic.ulf`, so a file-presence check gives false negatives. Prefer the entitlement file above or the
  `Product:` line in a recent log, and treat a log older than about 14 days as no evidence. Re-running
  `scripts/unity-build.ps1 -Compile` writes a fresh log.
- **Missing-licence strings** in the log: `No valid Unity Editor license`, `Unity has not been activated`,
  `no valid license`, `License is not active`. The wrapper turns any of them into exit 10 (BLOCKED) with the human
  steps, and does not retry.
- **Never commit** `*.ulf`, `*.alf`, keystores (`*.keystore`, `*.jks`, `*.p12`, Java keystore magic bytes) or PEM
  private keys. Enforce it with a pre-commit hook and the same check in CI over all tracked files
  (`templates/pipeline/idscan.py` covers identifiers; add the file-type rules to the repository's guard).
- Unity CI on hosted runners would need the owner's licence as a secret; keep CI to the engine-free parts (shadow
  tests, script self-tests) and never attach a self-hosted runner to a public repository.

---

## 4 · Batch mode through one wrapper

Wrap Unity once, in `scripts/unity-build.ps1`, and call only that. Exclusive modes:

| Mode | Does | Notes |
|---|---|---|
| `-Compile` | Open the project, compile, quit | The cheap "does it build" check; writes a fresh log |
| `-Setup` | `-executeMethod` the idempotent project setup | `references/project-setup-and-build.md` §5 |
| `-Build` | `-executeMethod` the APK build | Marker line plus artifact check |
| `-EditMode` | Run EditMode tests, XML result outside the repo | Do not pass `-quit` |
| `-SelfTest` | Parse canned Editor.log snippets; no Unity needed | Runs on CI |

The raw invocation, in essence (a build; run from a script file, not inline). The wrapper starts the process with
`-PassThru`, then `WaitForExit(timeout)` and `Kill($true)` on expiry, and passes no `-buildTarget`: `-Setup` switches
the project to Android and the build method builds for it:

```powershell
$p = Start-Process -FilePath $unityExe -PassThru -ArgumentList @(
  '-batchmode','-nographics','-quit',
  '-projectPath', "`"$projectDir`"",
  '-executeMethod','<Namespace>.BuildScript.BuildApk',
  '-logFile', "`"$logDir\unity-build.log`"")
if (-not $p.WaitForExit(3600000)) { $p.Kill($true) }
$p.ExitCode
```

Rules, each with the failure it prevents:

- **Use `Start-Process -PassThru`, wait with a timeout (`WaitForExit`),** and read `ExitCode`. Calling `Unity.exe` straight from a shell can return
  immediately (GUI binary) with no exit code.
- **Build with the editor named in `ProjectSettings/ProjectVersion.txt` (`m_EditorVersion`), and fail if it differs
  from the pin.** The wrapper locates the editor from that value, optionally cross-checked against the pins document
  row configured in `quest-app.json`. **Why:** a silent editor upgrade changes the Gradle and manifest output that
  the build guards depend on.
- **Use absolute paths for the project, the log and the output.** Relative paths resolve differently between the
  Unity CLI (shell cwd) and direct batch mode (project root).
- **Put the log on disk outside the repository** (`-logFile <abs file>`, never `-logFile -`), parse it, and print only
  a summary. **Why:** Editor logs contain local paths and user names, and are huge.
- **Success is a marker line your own method prints plus the artifact on disk, not the exit code.** Unity can exit 0
  after a failed compile or a build that did not do what you wanted. Require
  `Build completed with a result of 'Succeeded'` or your own marker, and the APK file.
- **Always call `EditorApplication.Exit(0|1)` from your `-executeMethod`, including in `catch`.** An exception that
  escapes gives *Aborting batchmode due to failure*. Delete the old output first, so a stale APK cannot pass.
- **A project open in another Editor is a distinct, hard failure** (§5), not a retry.
- **Give batch runs a timeout** (60 minutes is the default in the wrapper) and kill the whole process tree when it
  expires. A first import with no `Library/` takes many minutes: never use a short timeout, and never start a second
  build while one runs.
- **Run long builds in the background** with a completion notification and read the log tail; foreground `sleep` is
  blocked in agent shells. **Why:** a tool timeout mid-build leaves a locked `Library/` and a confusing
  second-instance error on the next run.
- **Unity exits and takes adb with it.** A batch run kills the adb server on exit, and a captured `adb devices` after
  it hangs (§6). The Editor's own *External Tools* preferences may cause the same on a wireless connection: untick
  *Kill external ADB instances* and *Kill ADB server on exit* (Edit, Preferences, External Tools), and keep Unity and
  the scripts on one adb binary (the SDK platform-tools). **UNVERIFIED on device:** the preference effect is from
  documentation and community reports; a wireless run with the box ticked and unticked would verify it.
- **One editor per project, and a worktree has no `Library/`** (several GB). Only the coordinator runs Unity; workers
  never do (`references/parallel-development.md`).
- **Never kill an Editor or all Unity processes without the owner's consent.** Unsaved scene work is lost. If the
  lock is held, ask the owner to save and close it.

Optional Meta agent tooling (a `unity` CLI `script run` bridge, `metavr`) is not required by any step here and is not
used by these scripts; see `references/engine-and-licensing.md` for the stance.

Exit codes of `unity-build.ps1` (the table is in the header of each script, `Get-Help` shows it; the code names live in
`scripts/QuestCommon.psm1`). The Android modules are checked by preflight (BLOCKED, or exit 10 only with `-Strict`),
not by this script:

| Code | Meaning |
|---|---|
| 0 | OK |
| 1 | Usage or config error, or a failed `-SelfTest` case |
| 10 | BLOCKED: pinned editor not found, or no licence |
| 11 | Build failed, compile errors, timeout, or project open in another Editor |
| 12 | Built APK failed the manifest check |
| 13 | Built APK failed the forbidden-SDK scan |
| 15 | EditMode tests failed |

---

## 5 · Reading the Editor log

Editor.log is `%LOCALAPPDATA%\Unity\Editor\Editor.log`, overwritten on each Editor start; `Editor-prev.log` holds the
run before a crash. The wrapper writes its own log, but the same patterns apply. **Fix the first error, not the
last:** later ones cascade.

| Pattern | Meaning |
|---|---|
| `file.cs(12,5): error CS1061: msg` | Compiler error. Strip the trailing `[Assembly-X]`, **deduplicate (Unity prints each twice)**, show the first ~25 and a count per CS code |
| `Script error (Class): Start() can not take parameters.` | Unity's own checker. **Compiles clean, fatal at run time** (below) |
| `Enable the built in package 'X'` | Add `com.unity.modules.X` to `Packages/manifest.json`; common cause of CS1069/CS0246 on a fresh project |
| `Multiple Unity instances cannot open the same project` | Editor lock: another Editor, or `Temp/UnityLockfile` held. Exit 11, tell the human |
| `No valid Unity Editor license` and siblings | Licence missing: exit 10 (§3) |
| `Aborting batchmode due to failure` | The `-executeMethod` threw, or was not found |
| `Gradle build failed`, `What went wrong`, `failed with output:` | Android build stage; read the block after `What went wrong` |
| `Build completed with a result of 'Succeeded'` | Necessary, not sufficient (§4) |

The compiler regex the wrapper uses:

```
^\s*(?<file>[^\s(][^()]*?\.cs)\((?<line>\d+),(?<col>\d+)\):\s*error\s+(?<code>CS\d+):\s*(?<msg>.*?)\s*(?:\[[^\]]*\])?\s*$
^\s*(Script error \([^)]+\):.*?)\s*$
```

**`Script error` lines compile cleanly and are fatal.** A MonoBehaviour message method declared with parameters
(for example `Start(Config c)`) compiles, then Unity logs `Start() can not take parameters` and never calls it, so
the startup path and its ready marker never run on the headset. With only an `error CS` filter the build reports
green. Fail the build on these lines, and grep once for lifecycle names declared with arguments:

```
# use the Grep tool (do not assume rg is on PATH); a pattern anchored to declarations, not calls:
(void|IEnumerator)\s+(Awake|Start|Update|LateUpdate|FixedUpdate|OnEnable|OnDisable|OnDestroy|OnGUI|Reset)\s*\([^)]   (glob *.cs under Assets)
```

The wrapper prints the deduplicated errors and the full-log path, never the log itself. A planted compile error is how
to prove the filter keeps the line (`references/context-economy.md` §6).

---

## 6 · Finding adb and aapt2

Discover tools; do not assume `PATH`.

- **Android SDK:** `ANDROID_HOME`, then `ANDROID_SDK_ROOT`, then `%LOCALAPPDATA%\Android\Sdk`, then the SDK inside
  the Unity `AndroidPlayer` folder (§2). `adb` is `platform-tools\adb.exe`.
- **aapt2:** `<sdk>\build-tools\<newest>\aapt2.exe`. Pick the newest by `[version]::TryParse` on the directory name, not
  by string sort.
- **Python** may be only the Microsoft Store stub, which opens the Store or exits silently. Use a real install, or
  Node. Validators that call `python3` may need a shim and `PYTHONUTF8=1`.
- **Record the adb platform-tools version in use** (`adb version`) in the pins document next to the editor pin, and keep
  one adb binary for Unity and the scripts (§4). **Why:** two adb versions kill each other's server.
- `scripts/QuestCommon.psm1` has the discovery functions; every script uses them, so the answer is the same
  everywhere.

**adb start-server hangs a captured PowerShell call.** If the adb server is down, `& adb devices 2>&1` never returns,
because the forked server inherits the redirected pipe. Seen right after every Unity batch run (Unity stops the
server); preflight hung for over ten minutes until fixed. Start the server explicitly first, with no redirection:

```powershell
$psi = [System.Diagnostics.ProcessStartInfo]::new($adb, 'start-server')
$psi.UseShellExecute = $false; $psi.CreateNoWindow = $true      # no output redirection
$proc = [System.Diagnostics.Process]::Start($psi)
if (-not $proc.WaitForExit(30000)) { $proc.Kill(); throw 'adb start-server timed out' }
```

Then call adb captured, and **give every adb call a timeout.** Reproduce with `adb kill-server` and run the script
under a 120 s limit; the fixed preflight finished in 4 s.

Parsing rules (the `-SelfTest` of each script covers them):

- `aapt2 dump xmltree` prints booleans as `true`/`false` or as typed integers
  `(type 0x12)0xffffffff` (true) and `0x0` (false), depending on version. Accept both and throw on anything else,
  rather than defaulting. A lenient parser would read `allowBackup=true` as absent. Stop reading application flags at
  the first non-`application` sibling element.
- Parse `adb devices -l` rows as `device`, `unauthorized` or `offline`. Throw on unparsable device output rather than
  skipping a row.

---

## 7 · Developer mode and the first USB connection

Most "no device" failures are one of three things, in this order of likelihood: a charge-only cable, Developer Mode
off, or an unaccepted prompt that only shows to someone wearing the headset.

1. **Human, once:** create a Meta developer organisation and accept its terms.
2. **Human, once:** verify the account (SMS 2FA or a payment method; organisation ID verification is for publishing only).
3. **Human, once:** turn on Developer Mode from the Meta Horizon phone app (headset settings, Developer Mode) with the
   same account.
4. **Human, with the headset on:** if the developer settings show an *MTP Notification* toggle, set it the way the owner
   wants (see the last bullet below); then plug in a data-capable USB-C cable.
5. **Human, with the headset on:** accept *Allow USB debugging*, ticking *Always allow*.
6. Check once with `adb devices -l`. Do not poll in a sleep loop.

- **With more than one device attached, pass `-s <serial>` on every adb command** (or set `ANDROID_SERIAL`), and make
  scripts refuse to run when several devices are attached and no serial is given (exit 2). **Why:** a phone or an
  emulator on the same host receives the install meant for the headset, and Gradle connected tasks hit whichever
  device is first.
- **Check the model:** `adb shell getprop ro.product.model` should name the headset the project targets (for example
  `Quest 3`). `quest-preflight.ps1`, `adb-wifi.ps1` and `install-and-launch.ps1` print a `WARN` on a mismatch; only
  preflight reports BLOCKED when no expected model is attached, and `install-and-launch.ps1` continues to install.
  **UNVERIFIED on device:** the exact model string was never read from a Quest 3 (only synthetic test data); run
  `adb shell getprop ro.product.model` on a real headset and put the answer in `expectedDeviceModels`.
- **Install-error table** (Horizon OS):

  | Error | Meaning and action |
  |---|---|
  | `INSTALL_FAILED_VERSION_DOWNGRADE` | Raise the bundle version code. `--downgrade` works only for debuggable apps |
  | `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | Signature differs. The only fix is uninstall, which **deletes the app's data**: stop and ask the owner (`references/releasing.md` §3) |
  | `unauthorized` | The wearer must accept the USB debugging prompt |

- **If Developer Mode will not turn on** (or the headset shows an *MTP Notification* toggle in its developer
  settings, which must be set the way the owner wants before adb is usable), record the gap as BLOCKED with the OS build
  and ask the owner. Developer-mode enablement was reported to fail on some 2026 builds and no workaround was found
  (**doc-cited**, 2026-12-12; not seen on a device).
- **Oculus ADB driver:** install only if `adb devices -l` does not list the headset, only with the owner's OK, and
  elevated (§11). Exit code 3010 from an installer means a restart is pending; report it, do not restart.
- Where an emulator or phone also serves as a test device for a companion app, start emulators headless
  (`-no-window -no-audio -no-snapshot`, fixed `-port`) when the desktop is locked or remote; a windowed emulator hung
  at Vulkan start-up over a locked desktop. Do not install onto an already-attached emulator you did not start.

---

## 8 · Wireless adb

Use it when the headset must stay on its charger (one USB-C port, used for power) or sits in another room. A USB cable
to the PC probably also makes the headset report a charger, which a charger-sensitive app may treat as a pause condition for
the whole run; unplug and go wireless before such a run. **UNVERIFIED on device:** read the charging state
with `adb shell dumpsys battery` once on USB and once wireless to confirm. `scripts/adb-wifi.ps1` implements the flows below; it never
runs `uninstall`, `pm clear`, `reboot` or `kill-server`.

| Route | Steps | Lasts until |
|---|---|---|
| `adb tcpip` (**UNVERIFIED on device**: `ip route`, `adb tcpip` and `adb mdns services` were only tested on canned text) | One USB device, once, then `adb -s <serial> shell ip route` (take `src` of the `wlan*` route; ignore `rndis`/`usb` routes), `adb -s <serial> tcpip 5555` (expects *restarting in TCP mode*), `adb connect <ip>:5555` | Headset reboot |
| Wireless Debugging | In the headset's developer settings open *Pair with pairing code*, then `adb pair <ip>:<pairport> <code>`, `adb mdns services` to find the `_adb-tls-connect._tcp` port, `adb connect <ip>:<port>` | The pairing code and pair port change each time the dialog opens; the connect port changes when the toggle changes |

Rules and traps:

- **After `adb-wifi.ps1 -Bootstrap` with the cable still in, two serials are listed** (the USB one and `<ip>:5555`). Pass
  `-Serial <ip>:5555` to `install-and-launch.ps1` and `quest-pull.ps1`, or unplug the cable, otherwise they exit 2
  ("several devices and no serial").
- **`adb connect` exits 0 even on failure.** Judge by the text `connected to` and then require state `device` in
  `adb devices -l`.
- **Keep the IP in a local state file outside the repository.** A LAN address is private data; accept only private
  addresses (RFC 1918). Reserve the headset's DHCP lease so the address does not move; if it does, re-run Connect.
- **Reboot resets `tcpip` mode.** Re-arm over USB, or from any host the headset already trusts.
- **Standby drops wireless connections** (**UNVERIFIED on device**: one session left the headset on charge and never
  tested standby; confirm by leaving it idle past the screen timeout). Keep the headset awake during sessions. A proximity-sensor override by adb
  broadcast exists (`com.oculus.vrpowermanager.prox_close`, restore with `prox_far`); **UNVERIFIED on device**: the
  action strings were recalled, not captured. Confirm them on a device before relying on them. Do not install a
  third-party "wake adb" app or root the headset: that is shell access to a device that may hold private data. A
  USB-C hub with power passthrough is the no-wireless alternative.
- **UNVERIFIED on device:** the built-in Wireless Debugging screen (Settings, System, Developer on community reports
  for one OS build) is not in Meta's own docs; whether pairing survives reboot, standby and Horizon OS updates was
  not exercised. The parsers (`ip route`, `adb mdns services`, `adb devices -l`) were tested on canned text only.
- Exit codes of `adb-wifi.ps1`: 0 ok; 1 usage; 2 no device, unreachable, pairing failed or ambiguous USB device;
  10 adb missing.

---

## 9 · Preflight

`scripts/quest-preflight.ps1` is read-only and reports one line per item with a fixed prefix, then a summary such as
`missing=0 blocked=2 failed=0`. `-Strict` turns BLOCKED into a non-zero exit.

| Prefix | Meaning |
|---|---|
| `PASS` | Checked and fine |
| `FAIL` | Checked and wrong (fix it) |
| `BLOCKED` | Cannot be checked until a human acts; never a pass. The line names the rig gap and what clears it, for example *no headset attached: human connects it with Developer Mode on* |
| `WARN` / `INFO` | Notable, not blocking |

Checks: pinned editor installed and equal to `ProjectVersion.txt`; the `AndroidPlayer` module directories (§2); licence
evidence (§3); Meta scoped registry reachable (optional;
`npm view com.meta.xr.sdk.core@<ver> version --registry https://npm.developer.oculus.com --fetch-retries=0
--fetch-timeout=20000`); adb and aapt2 found; an attached device that is authorised and of an expected model (BLOCKED when none is
attached; it does not yet insist on exactly one device, so pass `-s <serial>` yourself when several are attached); `dotnet` for the shadow test project; `uv` optional. It does not check that `com.unity.xr.oculus` is absent from
`Packages/manifest.json`; that belongs in the project setup assertions (`references/project-setup-and-build.md` §1).

An explicit `blocked=` line let all other work continue while the human items stayed visible. Give the owner that list
once, at the start, not one at a time.

Give each device-facing script a `-SelfTest` over canned inputs: an Editor.log, `aapt2` output, `adb devices -l`,
`ip route`, `mdns` output, and a table of synthetic manifests with the expected exit code and violation text (a
planted violation for every forbidden permission). Run them in CI on `windows-latest` with `pwsh`. **Why:** it lets
the build and deploy logic change and be verified with neither Unity nor a headset.

---

## 10 · PowerShell, Bash and encoding on Windows

- **Write host scripts as PowerShell 7.4+ files with a documented exit-code table, and run the file.** In a Git Bash
  agent shell an apostrophe inside a quoted heredoc or `node -e` body fails with *unexpected EOF*, and `\n` and `'`
  escapes are rewritten before bash sees them. Write multi-line scripts, PR bodies and commit messages to a file with
  the file-write tool, then run it (`--body-file`, `git commit -F`).
- **Start every script with `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'`.** Wrap native
  calls so the exit code and merged output are both captured. Throw on unparsable device output; a silent skip hides
  a missing check.
- **Dot-sourcing binds the sourced script's parameters in the caller's scope.** When a script dot-sources another
  that has parameters of the same name, save and restore them. Put shared logic in `QuestCommon.psm1` and import it
  instead.
- **PowerShell turns a pipeline result of one empty array into `$null`.** Wrap with `@(...)` before `.Count` in any
  script that passes lists around (the pipeline scripts hit this).
- **Line endings:** check and preserve CRLF or LF per file when scripting edits; use exact once-only replacements and
  byte-level reads. Decide `.gitattributes` in the first commit (`references/releasing.md` §4). Mixed endings left by
  a subagent's edit had to be normalised later.
- **Console encoding:** Unity and adb output can contain non-ASCII. Set `[Console]::OutputEncoding =
  [System.Text.UTF8Encoding]::new()` in a script before parsing native output, or a filter regex can silently miss
  lines (**UNVERIFIED**: recommended practice, no run on the reference project hit it; the Python-side equivalent
  below did).
- **Reading device-pulled data on Windows** (Python companions): read bytes and decode explicitly (a CSV saved from
  Excel is cp1252, not UTF-8); `cv2.imread` cannot open a path with non-ASCII characters, so
  `cv2.imdecode(np.frombuffer(path.read_bytes(), np.uint8), flag)`; and
  `sys.stdout.reconfigure(encoding='utf-8', errors='backslashreplace')` so a redirected pipeline does not die with
  `UnicodeEncodeError` after the work is done; catch `PermissionError` on locked output files. A manifest written by
  a newer major version should get an *upgrade the companion* refusal, not a *corrupt* quarantine.
- **Git hooks are not cloned.** Ship a POSIX `sh` pre-commit that execs the Python guard (`python` or `python3`, exit
  2 if neither) and an install script, and run the same guard with `--all` in CI.

---

## 11 · Elevation

Agent shells are not elevated. For admin work (an ADB driver, a firewall rule for wireless adb) write a script that
starts a transcript, launch it, and tell the owner a UAC prompt is waiting on their desktop:

```powershell
Start-Process pwsh -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$script`""
```

Screen-control tools cannot click a UAC prompt, and no agent approves one. A driver install is
`pnputil /add-driver <inf> /install`; exit 3010 means a restart is pending (§2).

---

## 12 · A shared build host

If the workstation is also used interactively, or people stream desktops from it, follow its house rules (if your
environment has a shared-host policy skill, for example `home-lab-workstation`, follow it; this plugin does not ship
one). The two rules that matter here, stated inline:

- **Builds use every core.** Unity builds, Gradle, IL2CPP and test suites finish fast on all cores; do not throttle
  them. A full build is heavy (a Unity build takes several minutes).
- **Deliberate load goes through a fenced mechanism** (a CPU-affinity pin to the least-preferred core; if your
  environment has a `fenced-load` skill, use it): busy loops, stress
  tests, "run this N times under load". **Why:** an agent that saturated every core with busy loops lagged other
  people's streams.
- **Do not** reboot, restart remote-desktop or streaming services, change GPU modes, or install drivers without
  asking. The Editor competes with desktop streaming for the GPU; do not leave one open without need.
- **Do not run Unity, adb or the install script as part of routine fast checks.** Normal work is lint, unit tests and
  the shadow `dotnet test`; Unity builds and headset steps need the real host, a licence and a human nearby.
