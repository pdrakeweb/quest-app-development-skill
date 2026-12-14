#Requires -Version 7.4
<#
.SYNOPSIS
  Check, install and launch an APK on an attached Quest headset, and verify the app's ready marker in logcat.
.DESCRIPTION
  Configured by quest-app.json (found by walking up from the current directory, or -Config; see templates/quest-app.json.md).
  Order: tools, APK package, manifest policy, dex scan, device, un-pulled data guard, running-app guard, install, launch, process, ready marker.
  Safety rules (they cannot be switched off by a flag):
    - Never uninstalls, never runs "pm clear", never changes the signing key. Only "adb install -r". An install that fails with
      INSTALL_FAILED_UPDATE_INCOMPATIBLE is refused with the reason; changing the key needs the owner's decision.
    - Refuses (exit 14) when the app's data folders on the headset have not been pulled and recorded in the pull ledger (scripts/quest-pull.ps1).
      A folder counts as pulled only while its current device listing (sizes and relative paths, SHA-256) equals the ledger entry's
      listing_sha256: a folder that grew or was rewritten after the pull is un-pulled again, and a listing that fails counts as un-pulled.
      -AllowUnpulled overrides it, and only with the owner's OK: the install itself keeps the data, but a later uninstall would delete it.
    - Refuses (exit 3) when the app is running AND a long operation is in progress, because "adb install -r" and the force-stop that follows
      kill it mid-session and lose the data in memory. "In progress" = the pid-scoped logcat holds a "busyStartMarker" line with no
      "busyDoneMarker" line after it (both in quest-app.json). When quest-app.json sets no busyStartMarker, any running app counts as busy.
      A logcat that cannot be read refuses too. An idle running app is reinstalled (the script itself launched it on the previous run).
      -Force overrides the refusal, and only with the owner's OK.
    - Fails closed when adb itself fails: an unreadable "pm path" or "pidof" result (device offline, a timeout, an "error:" line) is exit 2,
      never "not installed" or "not running". Every adb call has a time limit (30-120 s; 600 s for the install).
    - Refuses (exit 12) an APK with android:debuggable="true" unless the package ends in devPackageSuffix and -AllowDebuggable is given.
      The same holds for -AllowPermission and -AllowDexMarker: the data-holding applicationId never gets a relaxed guard.
  Exit codes (shared table, QuestCommon.psm1):
    0 ok; 1 a failed -SelfTest case, a bad config, or a bad argument (including no -ApkPath); 2 no device (none, several, unauthorized, offline),
    or adb could not answer a state query; 3 install failed, or refused because a long operation is running or the signing key differs;
    4 launch failed; 5 no process within -ProcessTimeoutSec;
    6 no ready marker within -ReadyTimeoutSec, or the app logged its startup-error marker first; 10 tools missing (adb, aapt2) or the -ApkPath file does not exist;
    11 APK unreadable or not the configured package; 12 manifest policy violation; 13 forbidden dex marker (analytics, crash SDK, listed API);
    14 data on the headset not in the pull ledger (or not verifiable).
.PARAMETER Config           Path to quest-app.json (default: found by walking up from the current directory).
.PARAMETER ApkPath          APK to check and install.
.PARAMETER Serial           adb serial. Required when more than one device is attached (after adb-wifi.ps1 -Bootstrap with the cable still in, the USB serial
                            and <ip>:5555 are both listed: pass the <ip>:5555 one, or unplug the cable).
.PARAMETER SkipLaunch       Check and install only.
.PARAMETER GuardFolder      Folders under the app data dir whose child folders must be in the pull ledger (default: every folder under the data dir).
.PARAMETER AllowPermission  Forbidden permissions to admit (dev-suffix package only).
.PARAMETER AllowDebuggable  Admit android:debuggable="true" (dev-suffix package only).
.PARAMETER AllowDexMarker   Forbidden dex markers to admit (dev-suffix package only; for example the editor-agent classes a Development Build carries).
.PARAMETER AllowUnpulled    Continue although data folders are not in the pull ledger (owner's OK).
.PARAMETER Force            Install although a long operation is in progress (owner's OK).
.PARAMETER ProcessTimeoutSec  Wait for the process after launch (default 20).
.PARAMETER ReadyTimeoutSec    Wait for the ready marker after the process appears (default 60).
.PARAMETER SelfTest         Run the checks on synthetic data (manifests, aapt2 text, dex scan, ledger guard); no device, no aapt2, no network.
.NOTES
  UNVERIFIED on device (only canned-text self-tests exist; no headset run is recorded): "ls -1 -p" (directory listing; verify with
  "adb shell ls -1 -p /sdcard/Android/data" showing a trailing slash on directories; if toybox ls lacks -p the data guard fails closed, exit 14),
  "stat -c" and "find -exec" (see quest-pull.ps1), "pidof <pkg>" (verify: empty output and exit 1 when stopped, a pid when running),
  "monkey -p <pkg> -c android.intent.category.LAUNCHER 1" (verify: "Events injected: 1"), and "pm path" (verify: "package:" or empty).
  Desk-only dev build, full command line (the dev APK carries the editor-agent classes and injected permissions, so every relaxation is named):
    pwsh scripts/install-and-launch.ps1 -ApkPath <dev.apk> -AllowDebuggable -AllowDexMarker com/meta/agenticxr -AllowPermission <each injected permission>
#>
[CmdletBinding()]
param(
    [string]$Config,
    [string]$ApkPath,
    [string]$Serial,
    [switch]$SkipLaunch,
    [string[]]$GuardFolder = @(),
    [string[]]$AllowPermission = @(),
    [switch]$AllowDebuggable,
    [string[]]$AllowDexMarker = @(),
    [switch]$AllowUnpulled,
    [switch]$Force,
    [int]$ProcessTimeoutSec = 20,
    [int]$ReadyTimeoutSec = 60,
    [switch]$SelfTest
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QuestCommon.psm1') -Force

# ---- Pure helpers (covered by -SelfTest) ------------------------------------------------------------------------

function Get-AppDataDir {
    # The data dir on the headset for $Package. quest-app.json "dataDir" names the data-holding package's dir; a dev-suffix package
    # swaps the package id inside it. Without "dataDir": /sdcard/Android/data/<package>/files.
    param([Parameter(Mandatory)]$Cfg, [Parameter(Mandatory)][string]$Package)
    if ($Cfg.dataDir) { return ([string]$Cfg.dataDir).Replace([string]$Cfg.package, $Package).TrimEnd('/') }
    return "/sdcard/Android/data/$Package/files"
}

function Get-PackageViolations {
    # The APK package must be the configured package or the configured package plus devPackageSuffix. Relaxations (-AllowDexMarker) are for the
    # dev-suffix package only; the manifest relaxations are policed by Test-QuestManifestModel.
    param([Parameter(Mandatory)]$Cfg, [Parameter(Mandatory)][string]$Package, [string[]]$AllowDexMarker = @())
    $v = @()
    $dev = [string]$Cfg.devPackageSuffix
    $isDev = $dev -and $Package.EndsWith($dev, [StringComparison]::Ordinal)
    if ($Package -ne $Cfg.package -and -not ($dev -and $Package -eq ($Cfg.package + $dev))) {
        $v += "APK package '$Package' is neither the configured package '$($Cfg.package)' nor '$($Cfg.package)$dev'"
    }
    if ($AllowDexMarker.Count -gt 0 -and -not $isDev) {
        $v += "-AllowDexMarker given but the package is '$Package', not a desk-only '$dev' applicationId: the data-holding app never gets a relaxed dex guard"
    }
    return , $v
}

function Get-PidFromPidof {
    # "pidof" output -> first pid, or $null.
    param([string[]]$Lines = @())
    $t = ($Lines -join ' ').Trim()
    if ($t -match '^\d+(\s+\d+)*$') { return ($t -split '\s+')[0] }
    return $null
}

function Get-GuardItems {
    # Walks the guarded folders on the headset and returns @{ Items = 'top/child' names; Errors = text }. A folder that does not exist
    # holds no data. A listing that cannot be trusted is an error, never an empty list.
    param([Parameter(Mandatory)][string]$Adb, [Parameter(Mandatory)][string]$Serial, [Parameter(Mandatory)][string]$DataDir, [string[]]$GuardFolder = @())
    $items = @(); $errors = @()
    $tops = @($GuardFolder | ForEach-Object { $_.Trim('/') } | Where-Object { $_ })
    if ($tops.Count -eq 0) {
        $root = Get-QuestDeviceChildDirs -Adb $Adb -Serial $Serial -Path $DataDir
        if ($root.Status -eq 'error') { return [pscustomobject]@{ Items = @(); Errors = "cannot list ${DataDir}: $($root.Detail)" } }
        $tops = @($root.Dirs)
    }
    foreach ($t in $tops) {
        $r = Get-QuestDeviceChildDirs -Adb $Adb -Serial $Serial -Path "$DataDir/$t"
        if ($r.Status -eq 'error') { $errors += "cannot list $DataDir/${t}: $($r.Detail)"; continue }
        foreach ($c in $r.Dirs) { $items += "$t/$c" }
    }
    return [pscustomobject]@{ Items = $items; Errors = ($errors -join '; ') }
}

# ---- Self-test --------------------------------------------------------------------------------------------------

function Invoke-InstallSelfTest {
    $script:stFail = 0
    $check = {
        param([string]$Name, [bool]$Ok, [string]$Detail = '')
        if ($Ok) { Write-QuestResult PASS $Name $Detail } else { Write-QuestResult FAIL $Name $Detail; $script:stFail++ }
    }
    $td = Join-Path $PSScriptRoot 'testdata'
    $cfg = Read-QuestConfig -Path (Join-Path $td 'quest-app.test.json')

    # Exit-code table.
    $expected = [ordered]@{ Ok = 0; CheckFailed = 1; NoDevice = 2; InstallFailed = 3; LaunchFailed = 4; NoProcess = 5; NoReadyMarker = 6
        ToolsMissing = 10; BuildFailed = 11; ManifestPermission = 12; ForbiddenApi = 13; UnpulledData = 14 }
    foreach ($k in $expected.Keys) { & $check "exit-table $k" ((Get-QuestExitCode $k) -eq $expected[$k]) "expected $($expected[$k]) got $(Get-QuestExitCode $k)" }
    $vals = @((Get-QuestExitTable).Values)
    & $check 'exit-table values unique' (($vals | Sort-Object -Unique).Count -eq $vals.Count)
    $threw = $false; try { Get-QuestExitCode 'NoSuchName' | Out-Null } catch { $threw = $true }
    & $check 'exit-table unknown name throws' $threw

    # Time limit on native calls, and the install, pid and busy state parsers.
    $pw = (Get-Process -Id $PID).Path
    $to = Invoke-QuestNative $pw @('-NoProfile', '-Command', 'Start-Sleep -Seconds 20') -TimeoutSec 1
    & $check 'native call: a hung command is killed at the time limit' ($to.TimedOut -and $to.ExitCode -eq 124)
    $okc = Invoke-QuestNative $pw @('-NoProfile', '-Command', 'Write-Output one; Write-Output two')
    & $check 'native call: output captured' ((-not $okc.TimedOut) -and $okc.ExitCode -eq 0 -and ($okc.Output -join ',') -eq 'one,two') "got $($okc.Output -join ',')"
    & $check 'pm path: package line is installed' ((Get-QuestInstallState 0 @('package:/data/app/x/base.apk')) -eq 'installed')
    & $check 'pm path: empty output, exit 1 is absent' ((Get-QuestInstallState 1 @()) -eq 'absent')
    & $check 'pm path: device offline is an error, not absent' ((Get-QuestInstallState 1 @('error: device offline')) -eq 'error')
    & $check 'pm path: a timeout is an error, not absent' ((Get-QuestInstallState 124 @('timed out after 30 s')) -eq 'error')
    & $check 'pidof state: pid is running' ((Get-QuestPidState 0 @('4242')).State -eq 'running')
    & $check 'pidof state: empty, exit 1 is stopped' ((Get-QuestPidState 1 @()).State -eq 'stopped')
    & $check 'pidof state: offline text is an error, not stopped' ((Get-QuestPidState 1 @('error: device offline')).State -eq 'error')
    & $check 'pidof state: a timeout is an error' ((Get-QuestPidState 124 @('timed out')).State -eq 'error')
    $busyLog = @('I/Unity ( 1): APP|probe_start|id=1', 'I/Unity ( 1): APP|probe_done|id=1', 'I/Unity ( 1): APP|probe_start|id=2')
    & $check 'busy: a start with no done after it is busy' (Test-QuestBusyFromLog $busyLog 'APP|probe_start' 'APP|probe_done')
    & $check 'busy: start then done is idle' (-not (Test-QuestBusyFromLog $busyLog[0..1] 'APP|probe_start' 'APP|probe_done'))
    & $check 'busy: no markers configured is not busy (caller treats running as busy)' (-not (Test-QuestBusyFromLog $busyLog '' ''))
    & $check 'busy: no start line is idle' (-not (Test-QuestBusyFromLog @('I/Unity ( 1): APP|ready') 'APP|probe_start' 'APP|probe_done'))
    $devs = @(ConvertFrom-QuestAdbDevices @('List of devices attached', 'AAA authorizing', 'BBB no permissions (user is not in the plugdev group)', '192.0.2.7:5555 device'))
    & $check 'adb devices: every state is parsed' ($devs.Count -eq 3 -and $devs[0].State -eq 'authorizing' -and $devs[1].State -eq 'no permissions' -and $devs[2].Serial -eq '192.0.2.7:5555')
    $typo = Join-Path ([IO.Path]::GetTempPath()) ("quest-typo-" + [guid]::NewGuid().ToString('N') + '.json')
    try {
        '{ "package": "com.example.app", "logTag": "APP", "forbiddenPermisions": ["android.permission.INTERNET"] }' | Set-Content -LiteralPath $typo
        $msg = ''; try { $null = Read-QuestConfig -Path $typo } catch { $msg = $_.Exception.Message }
        & $check 'config: a misspelt field is an error naming the field' ($msg -like '*forbiddenPermisions*') $msg
        '{ "package": "com.example.app", "logTag": "APP" }' | Set-Content -LiteralPath $typo
        $c0 = Read-QuestConfig -Path $typo
        & $check 'config: an empty permission policy is detected' (Test-QuestPolicyEmpty $c0)
        & $check 'config: the test config has a policy' (-not (Test-QuestPolicyEmpty $cfg))
    }
    finally { Remove-Item -LiteralPath $typo -Force -ErrorAction SilentlyContinue }

    # Manifest policy on the synthetic manifests.
    $cases = Get-Content -LiteralPath (Join-Path $td 'manifests/expected.json') -Raw | ConvertFrom-Json
    foreach ($c in $cases) {
        $model = ConvertFrom-QuestManifestXml -Path (Join-Path $td "manifests/$($c.file)")
        $allow = if ($c.PSObject.Properties['allow']) { @($c.allow) } else { @() }
        $ad = $c.PSObject.Properties['allowDebuggable'] -and [bool]$c.allowDebuggable
        $pkg = if ($c.PSObject.Properties['package']) { [string]$c.package } else { '' }
        $viol = Test-QuestManifestModel -Model $model -Config $cfg -AllowPermission $allow -AllowDebuggable:$ad -PackageName $pkg
        $code = if ($viol.Count -eq 0) { 0 } else { Get-QuestExitCode 'ManifestPermission' }
        $miss = @($c.mustMention | Where-Object { $m = $_; -not ($viol | Where-Object { $_ -like "*$m*" }) })
        & $check "manifest $($c.file) package=$pkg" (($code -eq $c.exit) -and $miss.Count -eq 0) "expected exit $($c.exit), got $code; violations: $($viol -join ' | ')"
    }

    # Package and dex-relaxation policy.
    & $check 'package: configured id accepted' ((Get-PackageViolations $cfg 'com.example.app').Count -eq 0)
    & $check 'package: dev-suffix id accepted' ((Get-PackageViolations $cfg 'com.example.app.dev').Count -eq 0)
    & $check 'package: other id refused' ((Get-PackageViolations $cfg 'com.other.app').Count -eq 1)
    & $check 'dex relaxation: refused on the data-holding id' ([bool]((Get-PackageViolations $cfg 'com.example.app' @('com/meta/agenticxr')) -like '*never gets a relaxed dex guard*'))
    & $check 'dex relaxation: allowed on the dev id' ((Get-PackageViolations $cfg 'com.example.app.dev' @('com/meta/agenticxr')).Count -eq 0)

    # Data dir derivation.
    $cfgDir = [pscustomobject]@{ package = 'com.example.app'; dataDir = '/sdcard/Android/data/com.example.app/files/' }
    & $check 'data dir: configured' ((Get-AppDataDir $cfgDir 'com.example.app') -eq '/sdcard/Android/data/com.example.app/files')
    & $check 'data dir: dev package swaps the id' ((Get-AppDataDir $cfgDir 'com.example.app.dev') -eq '/sdcard/Android/data/com.example.app.dev/files')
    & $check 'data dir: default without config' ((Get-AppDataDir ([pscustomobject]@{ package = 'a.b'; dataDir = $null }) 'a.b') -eq '/sdcard/Android/data/a.b/files')

    # aapt2 text parsing (synthetic strings shaped like aapt2 output).
    $perm = @("package: com.example.app", "uses-permission: name='com.oculus.permission.USE_SCENE'",
        "uses-permission: name='horizonos.permission.HEADSET_CAMERA'", "uses-permission: name='com.oculus.permission.USE_ANCHOR_API'")
    $tree = @("N: android=http://schemas.android.com/apk/res/android", "  E: manifest (line=2)",
        "    E: application (line=9)", "      A: http://schemas.android.com/apk/res/android:allowBackup(0x01010280)=false",
        "      A: http://schemas.android.com/apk/res/android:hasFragileUserData(0x01010615)=true", "      E: activity (line=10)")
    $m = ConvertFrom-QuestAaptOutput -PermissionLines $perm -XmlTreeLines $tree
    & $check 'aapt2 parse permissions and flags' (($m.Permissions.Count -eq 3) -and $m.AllowBackup -eq 'false' -and $m.FragileUserData -eq 'true' -and $m.Package -eq 'com.example.app')
    $tree2 = $tree | ForEach-Object { $_ -replace 'allowBackup\(0x01010280\)=false', 'allowBackup(0x01010280)=(type 0x12)0xffffffff' }
    & $check 'aapt2 parse allowBackup=true (type 0x12 form)' ((ConvertFrom-QuestAaptOutput -PermissionLines $perm -XmlTreeLines $tree2).AllowBackup -eq 'true')
    $tree3 = @($tree[0..3]) + '      A: http://schemas.android.com/apk/res/android:debuggable(0x0101000f)=(type 0x12)0xffffffff' + @($tree[4..($tree.Count - 1)])
    & $check 'aapt2 parse debuggable=true' ((ConvertFrom-QuestAaptOutput -PermissionLines $perm -XmlTreeLines $tree3).Debuggable -eq 'true')
    & $check 'aapt2 parse debuggable absent' ($m.Debuggable -eq 'absent')
    $permCam = $perm + "uses-permission: name='android.permission.CAMERA'"
    $vCam = Test-QuestManifestModel -Model (ConvertFrom-QuestAaptOutput -PermissionLines $permCam -XmlTreeLines $tree) -Config $cfg
    & $check 'aapt2 forbidden permission refused' (@($vCam | Where-Object { $_ -like '*android.permission.CAMERA*' }).Count -eq 1)

    # Startup-error and ready-marker parsing (logcat brief and threadtime shapes).
    $se = Get-QuestStartupError -LogLines @('I/Unity   ( 4242): APP|boot|x', 'I/Unity   ( 4242): APP|startup|error=scene permission denied  ') -Marker $cfg.startupErrorMarker
    & $check 'startup error parsed (brief)' ($se -eq 'scene permission denied') "got '$se'"
    $se2 = Get-QuestStartupError -LogLines @('12-12 10:00:00.000  4242  4260 E Unity   : APP|startup|error=OpenXR loader failed: code 7') -Marker $cfg.startupErrorMarker
    & $check 'startup error parsed (threadtime)' ($se2 -eq 'OpenXR loader failed: code 7') "got '$se2'"
    & $check 'startup error absent' ($null -eq (Get-QuestStartupError -LogLines @('I/Unity   ( 1): APP|ready') -Marker $cfg.startupErrorMarker))
    & $check 'ready marker default derives from the tag' ($cfg.readyMarker -eq 'APP|ready')
    & $check 'pidof: single pid' ((Get-PidFromPidof @('4242')) -eq '4242')
    & $check 'pidof: several pids take the first' ((Get-PidFromPidof @('4242 4300')) -eq '4242')
    & $check 'pidof: empty is no process' ($null -eq (Get-PidFromPidof @('')))
    & $check 'pidof: noise is no process' ($null -eq (Get-PidFromPidof @('pidof: not found')))

    # Dex marker scan on synthetic APKs, with the configured markers.
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("quest-install-selftest-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $variants = @(
            @{ n = 'clean'; txt = 'Lcom/example/app/Main;'; hits = 0 },
            @{ n = 'firebase'; txt = 'xx Lcom/google/firebase/analytics/FirebaseAnalytics; yy'; hits = 1 },
            @{ n = 'agent'; txt = 'xx Lcom/meta/agenticxr/Service; yy'; hits = 1 },
            @{ n = 'reflective-lookup-string'; txt = 'xx com.google.firebase.analytics.FirebaseAnalytics yy Lcom/unity3d/player/FirebaseIdentifiersHelper; zz'; hits = 0 },
            @{ n = 'plain-marker'; txt = 'xx okhttp3 yy'; hits = 1 })
        foreach ($variant in $variants) {
            $apk = Join-Path $tmp "$($variant.n).apk"
            $z = [IO.Compression.ZipFile]::Open($apk, 'Create')
            try {
                $e = $z.CreateEntry('classes.dex')
                $w = $e.Open(); $b = [Text.Encoding]::ASCII.GetBytes("dex`n035`0$($variant.txt)"); $w.Write($b, 0, $b.Length); $w.Dispose()
            }
            finally { $z.Dispose() }
            $r = Find-QuestDexMarkersInApk -ApkPath $apk -Markers $cfg.forbiddenDexMarkers
            & $check "dex scan $($variant.n)" ($r.Hits.Count -eq $variant.hits -and $r.DexCount -eq 1) "hits=$($r.Hits -join ',')"
        }
        $rx = Find-QuestDexMarkersInApk -ApkPath (Join-Path $tmp 'agent.apk') -Markers @($cfg.forbiddenDexMarkers | Where-Object { $_ -ne 'com/meta/agenticxr' })
        & $check 'dex scan: an admitted marker is not reported' ($rx.Hits.Count -eq 0)
        $apk = Join-Path $tmp 'nodex.apk'
        $z = [IO.Compression.ZipFile]::Open($apk, 'Create'); $z.CreateEntry('AndroidManifest.xml') | Out-Null; $z.Dispose()
        $threw = $false; try { Find-QuestDexMarkersInApk -ApkPath $apk -Markers $cfg.forbiddenDexMarkers | Out-Null } catch { $threw = $true }
        & $check 'dex scan: APK without classes.dex fails loudly' $threw

        # Un-pulled data guard: device listing text -> items -> ledger.
        $dirs = ConvertFrom-QuestLsDirs @('sessions/', 'notes.txt', 'logs/', 'with space/')
        & $check 'ls -p parsing keeps directories only' (($dirs -join ',') -eq 'sessions,logs,with space') "got $($dirs -join ',')"
        $ledgerPath = Join-Path $tmp 'ledger.jsonl'
        $lst = ConvertFrom-QuestStatListing @('12 ./a.json', '5 ./f/1.bin')
        & $check 'guard: no ledger file means everything is unpulled' ((Get-QuestUnpulledFolders -DeviceFolders @('sessions/s1', 'sessions/s2') -Ledger (Read-QuestPullLedger $ledgerPath) -Package $cfg.package).Count -eq 2)
        Add-QuestPullLedgerEntry -Path $ledgerPath -Folder 'sessions/s1' -RunId 'r1' -Package $cfg.package -Listing $lst
        $u = Get-QuestUnpulledFolders -DeviceFolders @('sessions/s1', 'sessions/s2') -Ledger (Read-QuestPullLedger $ledgerPath) -Package $cfg.package
        & $check 'guard: only the unrecorded folder is unpulled' (($u -join ',') -eq 'sessions/s2') "got $($u -join ',')"
        $uDev = Get-QuestUnpulledFolders -DeviceFolders @('sessions/s1') -Ledger (Read-QuestPullLedger $ledgerPath) -Package ($cfg.package + '.dev')
        & $check 'guard: an entry for another package does not count' ($uDev.Count -eq 1)
        $goodHash = Get-QuestListingSha256 $lst
        $same = Get-QuestUnpulledFolders -DeviceFolders @('sessions/s1') -Ledger (Read-QuestPullLedger $ledgerPath) -Package $cfg.package -DeviceHashes @{ 'sessions/s1' = $goodHash }
        & $check 'guard: an unchanged listing hash keeps the folder pulled' ($same.Count -eq 0)
        $grown = Get-QuestUnpulledFolders -DeviceFolders @('sessions/s1') -Ledger (Read-QuestPullLedger $ledgerPath) -Package $cfg.package -DeviceHashes @{ 'sessions/s1' = (Get-QuestListingSha256 @($lst + [pscustomobject]@{ Size = 9; Path = 'late.bin' })) }
        & $check 'guard: a folder that grew after the pull is unpulled again' ($grown.Count -eq 1)
        $failedList = Get-QuestUnpulledFolders -DeviceFolders @('sessions/s1') -Ledger (Read-QuestPullLedger $ledgerPath) -Package $cfg.package -DeviceHashes @{ 'sessions/s1' = '' }
        & $check 'guard: a listing that failed counts as unpulled' ($failedList.Count -eq 1)
        [IO.File]::AppendAllText($ledgerPath, "not json`n")
        $threw = $false; try { Read-QuestPullLedger $ledgerPath | Out-Null } catch { $threw = $true }
        & $check 'guard: a corrupt ledger line throws (never treated as empty)' $threw
    }
    finally { Remove-Item -LiteralPath $tmp -Recurse -Force }

    if ($script:stFail -gt 0) { Exit-Quest CheckFailed "$($script:stFail) self-test case(s) failed" }
    Write-QuestResult PASS 'self-test' 'all cases matched'
    exit 0
}

if ($SelfTest) { Invoke-InstallSelfTest }

# ---- Real run ---------------------------------------------------------------------------------------------------

try { $cfg = Read-QuestConfig -Path $Config } catch { Exit-Quest CheckFailed $_.Exception.Message }
if (-not $ApkPath) { Exit-Quest CheckFailed '-ApkPath is required (or use -SelfTest)' }
if (-not (Test-Path -LiteralPath $ApkPath -PathType Leaf)) { Exit-Quest ToolsMissing "APK not found: $ApkPath (build it first with scripts/unity-build.ps1 -Build)" }
$ApkPath = (Resolve-Path -LiteralPath $ApkPath).Path

$adb = Find-QuestTool adb
$aapt2 = Find-QuestTool aapt2
$missing = @()
if (-not $adb) { $missing += 'adb (Android SDK platform-tools; set ANDROID_HOME or install the SDK)' }
if (-not $aapt2) { $missing += 'aapt2 (Android SDK build-tools)' }
if ($missing) { Exit-Quest ToolsMissing ('missing: ' + ($missing -join '; ')) }
Write-QuestResult PASS 'tools present' "adb=$adb aapt2=$aapt2"

# Package id from the APK, checked against the config.
$badging = Invoke-QuestNative $aapt2 @('dump', 'badging', $ApkPath)
if ($badging.ExitCode -ne 0) { Exit-Quest BuildFailed "aapt2 dump badging failed on ${ApkPath}: $($badging.Output -join ' ')" }
$Package = $null
foreach ($l in $badging.Output) { if ($l -match "^package: name='([^']+)'") { $Package = $Matches[1]; break } }
if (-not $Package) { Exit-Quest BuildFailed "no package name in aapt2 badging for $ApkPath" }
$pv = Get-PackageViolations -Cfg $cfg -Package $Package -AllowDexMarker $AllowDexMarker
if ($pv.Count -gt 0) { foreach ($v in $pv) { Write-QuestResult FAIL 'package' $v }; Exit-Quest $(if ($pv[0] -like '*relaxed dex guard*') { 'ForbiddenApi' } else { 'BuildFailed' }) $pv[0] }
Write-QuestResult INFO 'package' $Package

# Manifest policy -> 12.
$pd = Invoke-QuestNative $aapt2 @('dump', 'permissions', $ApkPath)
if ($pd.ExitCode -ne 0) { Exit-Quest ManifestPermission "aapt2 dump permissions failed: $($pd.Output -join ' ')" }
$xt = Invoke-QuestNative $aapt2 @('dump', 'xmltree', '--file', 'AndroidManifest.xml', $ApkPath)
if ($xt.ExitCode -ne 0) { Exit-Quest ManifestPermission "aapt2 dump xmltree failed: $($xt.Output -join ' ')" }
try { $model = ConvertFrom-QuestAaptOutput -PermissionLines $pd.Output -XmlTreeLines $xt.Output }
catch { Exit-Quest ManifestPermission "cannot interpret the manifest of ${ApkPath}: $($_.Exception.Message)" }
if (Test-QuestPolicyEmpty $cfg) { Write-QuestResult WARN 'manifest policy' 'no required/forbidden permission policy configured in quest-app.json: only allowBackup and debuggable are checked' }
$viol = Test-QuestManifestModel -Model $model -Config $cfg -AllowPermission $AllowPermission -AllowDebuggable:$AllowDebuggable -PackageName $Package
if ($viol.Count -gt 0) {
    foreach ($v in $viol) { Write-QuestResult FAIL 'manifest' $v }
    Exit-Quest ManifestPermission "$($viol.Count) manifest violation(s) in $ApkPath"
}
Write-QuestResult PASS 'manifest policy' "$($model.Permissions.Count) permissions, allowBackup=$($model.AllowBackup), debuggable=$($model.Debuggable)"
if ($AllowPermission.Count -gt 0 -or $AllowDebuggable) { Write-QuestResult WARN 'manifest relaxed' 'relaxation given: valid for a desk-only dev-suffix build, never for the data-holding app' }
if ($model.FragileUserData -ne 'true') { Write-QuestResult WARN 'hasFragileUserData' "is '$($model.FragileUserData)'; true makes the uninstall dialog offer to keep app data (effect UNVERIFIED on device)" }

# Forbidden dex markers -> 13.
$markers = @($cfg.forbiddenDexMarkers | Where-Object { $AllowDexMarker -notcontains $_ })
try { $scan = Find-QuestDexMarkersInApk -ApkPath $ApkPath -Markers $markers }
catch { Exit-Quest ForbiddenApi "cannot scan $ApkPath for forbidden markers: $($_.Exception.Message)" }
if ($scan.Hits.Count -gt 0) {
    foreach ($h in $scan.Hits) { Write-QuestResult FAIL 'forbidden marker' $h }
    Exit-Quest ForbiddenApi "$($scan.Hits.Count) forbidden marker(s) in dex"
}
Write-QuestResult PASS 'forbidden-marker scan' "$($scan.DexCount) dex file(s), $($markers.Count) marker(s), no hits"

# Device -> 2.
$Serial = Select-QuestDevice -Adb $adb -Serial $Serial
function Invoke-Adb { param([string[]]$AdbArgs, [int]$TimeoutSec = 30) Invoke-QuestNative $adb (@('-s', $Serial) + $AdbArgs) -TimeoutSec $TimeoutSec }
$deviceModel = ((Invoke-Adb @('shell', 'getprop', 'ro.product.model')).Output -join '').Trim()
Write-QuestResult PASS 'device' "serial=$Serial model=$deviceModel"
if ($cfg.expectedDeviceModels.Count -gt 0 -and $cfg.expectedDeviceModels -notcontains $deviceModel) {
    Write-QuestResult WARN 'device model' "'$deviceModel' is not one of: $($cfg.expectedDeviceModels -join ', ')"
}

$installed = Invoke-Adb @('shell', 'pm', 'path', $Package)
$installState = Get-QuestInstallState -ExitCode $installed.ExitCode -Lines $installed.Output
if ($installState -eq 'error') { Exit-Quest NoDevice "cannot tell whether $Package is installed (adb said: $($installed.Output -join ' ')); the data and running-app guards cannot run, so nothing is installed" }
if ($installState -eq 'installed') {
    # Un-pulled data -> 14.
    $dataDir = Get-AppDataDir -Cfg $cfg -Package $Package
    $g = Get-GuardItems -Adb $adb -Serial $Serial -DataDir $dataDir -GuardFolder $GuardFolder
    if ($g.Errors) {
        if ($AllowUnpulled) { Write-QuestResult WARN 'un-pulled data' "$($g.Errors) (-AllowUnpulled given)" }
        else { Exit-Quest UnpulledData "cannot verify the data folders on the headset ($($g.Errors)); pass -AllowUnpulled only with the owner's OK" }
    }
    $ledger = $null
    if ($g.Items.Count -gt 0) {
        if (-not $cfg.PullLedgerPath) {
            $unpulled = @($g.Items)
            Write-QuestResult WARN 'pull ledger' "no 'pullLedger' in quest-app.json; treating all $($g.Items.Count) data folder(s) as un-pulled"
        }
        else {
            try { $ledger = Read-QuestPullLedger -Path $cfg.PullLedgerPath } catch { Exit-Quest UnpulledData "cannot read the pull ledger: $($_.Exception.Message)" }
            $unpulled = @(Get-QuestUnpulledFolders -DeviceFolders $g.Items -Ledger $ledger -Package $Package)
            # A recorded folder counts only while its device listing still hashes to the ledger entry (it may have grown since the pull).
            $recorded = @($g.Items | Where-Object { $unpulled -notcontains $_ })
            if ($recorded.Count -gt 0) {
                $hashes = Get-QuestDeviceFolderHashes -Adb $adb -Serial $Serial -DataDir $dataDir -Names $recorded
                $unpulled = @(Get-QuestUnpulledFolders -DeviceFolders $g.Items -Ledger $ledger -Package $Package -DeviceHashes $hashes)
            }
        }
        if ($unpulled.Count -gt 0) {
            Write-QuestResult FAIL 'un-pulled data' ('not in the pull ledger, or changed since the pull (listing hash differs): ' + ($unpulled -join ', '))
            if (-not $AllowUnpulled) {
                Exit-Quest UnpulledData "$($unpulled.Count) data folder(s) on the headset are not in the pull ledger ($($unpulled -join ', ')); run scripts/quest-pull.ps1 -Folder <folder> first, or pass -AllowUnpulled only with the owner's OK (the install keeps the data, a later uninstall would delete it)"
            }
            Write-QuestResult WARN 'un-pulled data' '-AllowUnpulled given; continuing'
        }
        else { Write-QuestResult PASS 'un-pulled data' "$($g.Items.Count) folder(s), all in the pull ledger" }
    }
    elseif (-not $g.Errors) { Write-QuestResult PASS 'un-pulled data' "no data folders under $dataDir" }

    # Running app -> 3 (or 2 when adb cannot say). "adb install -r" and the force-stop after it kill a running app and lose what it holds in memory.
    # Only a running app with a long operation in progress is refused; an idle one (for example the one this script launched last time) is reinstalled.
    $ps = Invoke-Adb @('shell', 'pidof', $Package)
    $pst = Get-QuestPidState -ExitCode $ps.ExitCode -Lines $ps.Output
    if ($pst.State -eq 'error') { Exit-Quest NoDevice "cannot tell whether $Package is running (adb said: $($ps.Output -join ' ')); nothing is installed" }
    if ($pst.State -eq 'running') {
        $busy = $true; $why = 'no busyStartMarker in quest-app.json, so a running app counts as busy'
        if ($cfg.busyStartMarker) {
            $bl = Invoke-Adb @('logcat', '-d', '-v', 'brief', "--pid=$($pst.Pid)")
            if ($bl.ExitCode -ne 0) { Exit-Quest InstallFailed "cannot tell whether a long operation is running (adb logcat failed: $($bl.Output -join ' ')); pass -Force only with the owner's OK" }
            $busy = Test-QuestBusyFromLog -LogLines $bl.Output -StartMarker $cfg.busyStartMarker -DoneMarker $cfg.busyDoneMarker
            $why = "pid $($pst.Pid) logged '$($cfg.busyStartMarker)' with no '$($cfg.busyDoneMarker)' after it"
        }
        if ($busy) {
            Write-QuestResult FAIL 'app busy' $why
            if (-not $Force) { Exit-Quest InstallFailed "$Package is running a long operation ($why); installing would kill it and lose unsaved session data. Let the wearer end the session, or pass -Force only with the owner's OK" }
            Write-QuestResult WARN 'app busy' '-Force given; continuing'
        }
        else { Write-QuestResult PASS 'app running' "pid $($pst.Pid), idle (no unfinished '$($cfg.busyStartMarker)'); it will be replaced" }
    }
    else { Write-QuestResult PASS 'app running' 'not running' }
}
else { Write-QuestResult PASS 'existing data' 'app not installed; nothing to protect' }

# Install -> 3. adb install -r only; never uninstall, never pm clear.
$inst = Invoke-Adb @('install', '-r', $ApkPath) -TimeoutSec 600
$instText = $inst.Output -join ' '
if ($instText -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') {
    Exit-Quest InstallFailed "INSTALL_FAILED_UPDATE_INCOMPATIBLE: the signing key differs from the installed app. Fixing it needs an uninstall, which deletes the app's data. Refused; needs the owner's decision in chat. adb said: $instText"
}
if ($inst.ExitCode -ne 0 -or $instText -notmatch 'Success') { Exit-Quest InstallFailed "adb install -r failed: $instText" }
Write-QuestResult PASS 'install' 'adb install -r Success'
if ($SkipLaunch) { Exit-Quest Ok 'installed; launch skipped (-SkipLaunch)' }

# Launch -> 4.
$null = Invoke-Adb @('shell', 'am', 'force-stop', $Package)
$mk = Invoke-Adb @('shell', 'monkey', '-p', $Package, '-c', 'android.intent.category.LAUNCHER', '1')
$mkText = $mk.Output -join ' '
if ($mk.ExitCode -ne 0 -or $mkText -match 'No activities found' -or $mkText -notmatch 'Events injected: 1') { Exit-Quest LaunchFailed "monkey launch of $Package failed: $mkText" }
Write-QuestResult PASS 'launch' 'monkey injected the LAUNCHER intent'

# Process -> 5.
$procId = $null
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt $ProcessTimeoutSec) {
    $r = Invoke-Adb @('shell', 'pidof', $Package)
    if ($r.ExitCode -eq 0) { $procId = Get-PidFromPidof $r.Output; if ($procId) { break } }
    Start-Sleep -Seconds 1
}
if (-not $procId) { Exit-Quest NoProcess "no process for $Package within $ProcessTimeoutSec s of launch" }
Write-QuestResult PASS 'process' "pid=$procId after $([int]$sw.Elapsed.TotalSeconds) s"

# Ready marker, pid-scoped -> 6.
$sw.Restart()
$ready = $false
$crash = @()
while ($sw.Elapsed.TotalSeconds -lt $ReadyTimeoutSec) {
    $lg = Invoke-Adb @('logcat', '-d', '-v', 'brief', "--pid=$procId")
    if ($lg.ExitCode -ne 0) { Exit-Quest NoReadyMarker "adb logcat failed: $($lg.Output -join ' ')" }
    $crash = @($lg.Output | Where-Object { $_ -match 'FATAL EXCEPTION|Fatal signal|AndroidRuntime.*(Exception|Error)' })
    $sawReady = [bool]($lg.Output | Where-Object { $_.Contains($cfg.readyMarker) })
    # A startup-error line before the ready marker: the app itself says why it cannot start.
    $startupError = if ($sawReady) { $null } else { Get-QuestStartupError -LogLines $lg.Output -Marker $cfg.startupErrorMarker }
    if ($startupError) { Write-QuestResult FAIL 'app startup error' $startupError; Exit-Quest NoReadyMarker "app reported '$($cfg.startupErrorMarker)$startupError' before '$($cfg.readyMarker)' (pid $procId)" }
    if ($sawReady) { $ready = $true; break }
    if ($crash.Count -gt 0) { break }
    if (-not (Get-PidFromPidof (Invoke-Adb @('shell', 'pidof', $Package)).Output)) { break }
    Start-Sleep -Seconds 2
}
foreach ($c in ($crash | Select-Object -First 10)) { Write-QuestResult FAIL 'crash line (pid-scoped)' $c }
if (-not $ready) {
    $alive = [bool](Get-PidFromPidof (Invoke-Adb @('shell', 'pidof', $Package)).Output)
    Exit-Quest NoReadyMarker "no '$($cfg.readyMarker)' in logcat for pid $procId within $ReadyTimeoutSec s; process alive=$alive; crash lines=$($crash.Count)"
}
if ($crash.Count -gt 0) { Write-QuestResult WARN 'ready marker seen but crash lines present' "$($crash.Count)" }
Exit-Quest Ok "installed, launched, '$($cfg.readyMarker)' seen (pid $procId)"
