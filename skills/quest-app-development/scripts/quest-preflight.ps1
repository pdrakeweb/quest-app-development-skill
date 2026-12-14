#Requires -Version 7.4
<#
.SYNOPSIS
  Environment check for a Quest app project. Read-only: never activates a Unity licence, never signs in, never installs anything.
  Prints PASS/FAIL/BLOCKED/INFO/WARN lines.
.DESCRIPTION
  Configured by quest-app.json (found by walking up from the current directory, or -Config). Checks: the pinned Unity Editor and its
  Android modules, licence evidence, Meta registry reachability (optional), adb and aapt2, an attached headset of an expected model,
  and the tools named in requiredTools / optionalTools.
  Exit codes: 0 no required tool missing; 10 a required tool is missing (or, with -Strict, any BLOCKED rig gap); 1 a check failed that is
  not a missing tool, a config error, or a failed -SelfTest case.
  BLOCKED means a rig gap that a person must clear (no editor, no licence, no headset attached); it does not fail the run without -Strict.
  Exit 0 therefore does NOT mean ready: read the BLOCKED lines, or run with -Strict.
.PARAMETER Config       Path to quest-app.json (default: found by walking up from the current directory).
.PARAMETER Strict       Treat BLOCKED rig gaps (no Unity, no device, registry unreachable) as exit 10.
.PARAMETER SkipNetwork  Skip the Meta registry reachability check (reported as BLOCKED "skipped").
.PARAMETER SelfTest     Run the pure checks against synthetic inputs; no Unity, adb or network needed.
#>
[CmdletBinding()]
param([string]$Config, [switch]$Strict, [switch]$SkipNetwork, [switch]$SelfTest)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QuestCommon.psm1') -Force

$LicenceMissingPattern = 'No valid Unity Editor license|Unity has not been activated|no valid license|License is not active'
$LicenceMaxAgeDays = 14

function Get-FirstLine($r) { return (($r.Output | Where-Object { $_.Trim() } | Select-Object -First 1) ?? '').Trim() }

function Get-LicenceEvidence {
    # Pure. Newest-log licence classification. Returns 'missing' | 'stale' | 'resolved' | 'unknown'.
    # Only the newest log counts: an older log with a resolved licence says nothing about the licence now.
    param([string[]]$Lines = @(), [int]$AgeDays = 0)
    if ($Lines | Where-Object { $_ -match $LicenceMissingPattern }) { return 'missing' }
    if ($AgeDays -gt $LicenceMaxAgeDays) { return 'stale' }
    if ($Lines | Where-Object { $_ -match '^\s*Product: Unity (Personal|Pro|Plus|Enterprise|Industry)' }) { return 'resolved' }
    return 'unknown'
}

function Get-DeviceRows {
    # Pure. Rows of "adb devices" output: @{ Serial; State }.
    param([string[]]$Lines = @())
    return @(ConvertFrom-QuestAdbDevices $Lines)
}

# ---- Self-test ----------------------------------------------------------------------------------------------------
function Invoke-PreflightSelfTest {
    $script:stFail = 0
    $check = {
        param([string]$Name, [bool]$Ok, [string]$Detail = '')
        if ($Ok) { Write-QuestResult PASS $Name $Detail } else { Write-QuestResult FAIL $Name $Detail; $script:stFail++ }
    }
    & $check 'licence: missing line wins' ((Get-LicenceEvidence @('x', 'No valid Unity Editor license found.') 1) -eq 'missing')
    & $check 'licence: resolved group' ((Get-LicenceEvidence @('Product: Unity Personal') 1) -eq 'resolved')
    & $check 'licence: stale log is no evidence' ((Get-LicenceEvidence @('Product: Unity Personal') 30) -eq 'stale')
    & $check 'licence: empty log unknown' ((Get-LicenceEvidence @() 0) -eq 'unknown')
    $rows = Get-DeviceRows @('List of devices attached', '2A0000000000 device', 'emulator-5554 offline', 'XYZ unauthorized', '')
    & $check 'adb devices rows parsed' ($rows.Count -eq 3 -and $rows[0].State -eq 'device' -and $rows[2].State -eq 'unauthorized')

    # Editor discovery against a synthetic Hub folder.
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("quest-preflight-st-" + [guid]::NewGuid().ToString('N'))
    try {
        $hub = Join-Path $tmp 'AppData/UnityHub'; New-Item -ItemType Directory -Force $hub | Out-Null
        $ver = '6000.3.99f1'
        $ed = Join-Path $tmp "Editors/$ver/Editor"; New-Item -ItemType Directory -Force $ed | Out-Null
        New-Item -ItemType File -Force (Join-Path $ed 'Unity.exe') | Out-Null
        $null = New-Item -ItemType Directory -Force (Join-Path $tmp 'ProgramFiles')
        $unityPath = (Join-Path $ed 'Unity.exe') -replace '\\', '/'
        Set-Content -LiteralPath (Join-Path $hub 'editors-v2.json') -Value (@{ data = @(@{ version = $ver; location = @($unityPath) }) } | ConvertTo-Json -Depth 5)
        $found = Find-QuestUnityEditorRoot -Version $ver -ProgramFiles (Join-Path $tmp 'ProgramFiles') -AppData (Join-Path $tmp 'AppData')
        & $check 'editor found via editors-v2.json' ($found -and ((Resolve-Path $found).Path -eq (Resolve-Path $ed).Path)) "$found"
        $none = Find-QuestUnityEditorRoot -Version '6000.0.1f1' -ProgramFiles (Join-Path $tmp 'ProgramFiles') -AppData (Join-Path $tmp 'AppData')
        & $check 'editor of another version not found' ($null -eq $none)
        Remove-Item -LiteralPath (Join-Path $hub 'editors-v2.json')
        Set-Content -LiteralPath (Join-Path $hub 'editors.json') -Value (@{ $ver = @{ location = @($unityPath) } } | ConvertTo-Json -Depth 5)
        $found2 = Find-QuestUnityEditorRoot -Version $ver -ProgramFiles (Join-Path $tmp 'ProgramFiles') -AppData (Join-Path $tmp 'AppData')
        & $check 'editor found via editors.json' ([bool]$found2)
        Set-Content -LiteralPath (Join-Path $hub 'editors.json') -Value '{ not json'
        $problems = [System.Collections.Generic.List[string]]::new()
        $null = Find-QuestUnityEditorRoot -Version '6000.0.1f1' -ProgramFiles (Join-Path $tmp 'ProgramFiles') -AppData (Join-Path $tmp 'AppData') -Problems $problems
        & $check 'unreadable Hub file reported, not skipped' ($problems.Count -eq 1) "$($problems.Count) problem(s)"
    }
    finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } }

    $cfg = Read-QuestConfig -Path (Join-Path $PSScriptRoot 'testdata/quest-app.test.json')
    & $check 'config: test config loads' ($cfg.package -eq 'com.example.app' -and $cfg.requiredTools -contains 'dotnet')
    & $check 'config: defaults applied' ($cfg.readyMarker -eq 'APP|ready' -and $cfg.unityAndroidModules.Count -eq 3)
    $bad = Join-Path ([IO.Path]::GetTempPath()) ("quest-bad-" + [guid]::NewGuid().ToString('N') + '.json')
    try {
        Set-Content -LiteralPath $bad -Value '{ "unityProjectDir": "unity" }'
        $threw = $false; try { $null = Read-QuestConfig -Path $bad } catch { $threw = $true }
        & $check 'config: missing required field throws' $threw
    }
    finally { Remove-Item -LiteralPath $bad -Force -ErrorAction SilentlyContinue }

    if ($script:stFail -gt 0) { Exit-Quest 'CheckFailed' "$($script:stFail) self-test case(s) failed" }
    Write-QuestResult PASS 'self-test' 'all cases matched'
    exit 0
}

if ($SelfTest) { Invoke-PreflightSelfTest }

# ---- Real run ----------------------------------------------------------------------------------------------------------
try { $cfg = Read-QuestConfig -Path $Config } catch { Exit-Quest 'CheckFailed' $_.Exception.Message }
Write-QuestResult INFO 'config' $cfg.ConfigPath

$script:missing = [System.Collections.Generic.List[string]]::new()
$script:blocked = [System.Collections.Generic.List[string]]::new()
$script:failed = [System.Collections.Generic.List[string]]::new()
function Report-Missing([string]$Check, [string]$Detail) { Write-QuestResult FAIL $Check $Detail; $script:missing.Add($Check) }
function Report-Blocked([string]$Check, [string]$Detail) { Write-QuestResult BLOCKED $Check $Detail; $script:blocked.Add($Check) }
function Report-Failed([string]$Check, [string]$Detail) { Write-QuestResult FAIL $Check $Detail; $script:failed.Add($Check) }

# ---- Unity editor ------------------------------------------------------------------------------------------------------
$unityVersion = $null
try { $unityVersion = Get-QuestPinnedUnityVersion -Config $cfg } catch { Report-Failed 'Unity version pin' $_.Exception.Message }
$unityRoot = $null
if ($unityVersion) {
    $problems = [System.Collections.Generic.List[string]]::new()
    $unityRoot = Find-QuestUnityEditorRoot -Version $unityVersion -Problems $problems
    foreach ($p in $problems) { Report-Failed 'Unity Hub file' $p }
    if ($unityRoot) {
        Write-QuestResult PASS "Unity editor $unityVersion" $unityRoot
        $android = Join-Path $unityRoot 'Data/PlaybackEngines/AndroidPlayer'
        if (-not (Test-Path -LiteralPath $android)) {
            Report-Blocked 'Unity Android Build Support' "missing: $android. Fix: the owner adds the Android Build Support module (with OpenJDK and Android SDK & NDK Tools) in Unity Hub"
        }
        else {
            Write-QuestResult PASS 'Unity Android Build Support' $android
            foreach ($sub in $cfg.unityAndroidModules) {
                $p = Join-Path $android $sub
                if (Test-Path -LiteralPath $p) { Write-QuestResult PASS "Unity Android module $sub" $p }
                else { Report-Blocked "Unity Android module $sub" "missing: $p. Fix: the owner adds the module in Unity Hub" }
            }
        }
    }
    else {
        Report-Blocked "Unity editor $unityVersion" 'not found in the Unity Hub default or configured editor paths. Fix: the owner installs it in Unity Hub'
        Report-Blocked 'Unity Android Build Support' 'cannot check without the editor'
    }
}
else { Report-Blocked 'Unity editor' 'no pinned version (see the Unity version pin failure above)' }

# Licence: report presence of licence files only; never read their content, never activate.
$licPaths = @()
if ($env:ProgramData) { $licPaths += (Join-Path $env:ProgramData 'Unity/Unity_lic.ulf') }
# The bare licenses directory is not evidence (it can be left over); only the entitlement file itself is tested.
if ($env:LOCALAPPDATA) { $licPaths += (Join-Path $env:LOCALAPPDATA 'Unity/licenses/UnityEntitlementLicense.xml') }
$licFound = @($licPaths | Where-Object { Test-Path -LiteralPath $_ })
# Newer Unity Hub builds keep the licence in the Hub licensing client (no .ulf file). The editor logs the resolved licence group at
# start-up, so the newest unity-build.ps1 log is evidence too.
$licState = 'unknown'; $licLogName = $null; $licAge = 0
if (Test-Path -LiteralPath $cfg.LogDirPath) {
    $newest = Get-ChildItem -LiteralPath $cfg.LogDirPath -Filter 'unity-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($newest) {
        $licLogName = $newest.Name
        $licAge = [int][math]::Floor(((Get-Date) - $newest.LastWriteTime).TotalDays)
        $licState = Get-LicenceEvidence -Lines @(Get-Content -LiteralPath $newest.FullName) -AgeDays $licAge
    }
}
# A 'missing' verdict from the newest editor log wins over a licence file: a stale file does not make the licence valid. Files and logs are
# evidence only (an editor on a licensed machine can run with neither file, so absence of both is BLOCKED "unknown", not "unlicensed").
if ($licState -eq 'missing') { Report-Blocked 'Unity licence' "newest editor log $licLogName reports no valid licence$(if ($licFound) { ' (a licence file is present but does not override the log)' }). Fix: the owner signs in to Unity Hub and activates a licence (agents never activate)" }
elseif ($licFound) { Write-QuestResult INFO 'Unity licence file present' ($licFound -join '; ') }
elseif ($licState -eq 'resolved') { Write-QuestResult INFO 'Unity licence active (Hub licensing client)' "newest editor log $licLogName ($licAge day(s) old) shows a resolved licence group" }
elseif ($licState -eq 'stale') { Report-Blocked 'Unity licence' "unknown: newest editor log $licLogName is $licAge day(s) old (limit $LicenceMaxAgeDays), so it is not evidence of the licence now. Fix: run scripts/unity-build.ps1 -Compile to write a fresh log" }
elseif ($unityRoot) { Report-Blocked 'Unity licence' 'no licence file and no editor log showing a licence group (scripts/unity-build.ps1 -Compile writes one). Fix: the owner signs in to Unity Hub and activates a licence (agents never activate); if the editor already runs licensed here, this only means no log proves it, so run scripts/unity-build.ps1 -Compile' }
else { Report-Blocked 'Unity licence' 'no licence file found (editor also absent). The owner activates after installing' }

# ---- Meta registry -------------------------------------------------------------------------------------------------------
$npm = Get-Command npm -ErrorAction SilentlyContinue
if (-not $cfg.metaCoreVersion) { Write-QuestResult INFO 'Meta packages resolvable' 'metaCoreVersion not set in quest-app.json; skipped' }
elseif (-not $npm) { Report-Blocked 'Meta packages resolvable' 'npm not installed; cannot query the Meta registry (needed only when resolving Unity packages)' }
elseif ($SkipNetwork) { Report-Blocked 'Meta packages resolvable' '-SkipNetwork given' }
else {
    $r = Invoke-QuestNative $npm.Source @('view', "$($cfg.metaCorePackage)@$($cfg.metaCoreVersion)", 'version', '--registry', $cfg.metaRegistry, '--fetch-retries=0', '--fetch-timeout=20000')
    $out = Get-FirstLine $r
    if ($r.ExitCode -eq 0 -and $out -eq $cfg.metaCoreVersion) { Write-QuestResult PASS 'Meta packages resolvable' "$($cfg.metaCorePackage)@$out via $($cfg.metaRegistry)" }
    elseif ($r.ExitCode -eq 0) { Report-Failed 'Meta packages resolvable' "registry returned '$out', expected $($cfg.metaCoreVersion)" }
    else { Report-Blocked 'Meta packages resolvable' "npm view failed (network or registry): $(($r.Output | Select-Object -First 3) -join ' | ')" }
}

# ---- Android tools --------------------------------------------------------------------------------------------------------
$sdk = Get-QuestAndroidSdkRoot
if ($sdk) { Write-QuestResult INFO 'Android SDK root' $sdk } else { Write-QuestResult INFO 'Android SDK root' 'not found via ANDROID_HOME, ANDROID_SDK_ROOT or the default location' }
$adb = Find-QuestTool adb
if ($adb) {
    $v = Invoke-QuestNative $adb @('version')
    if ($v.ExitCode -eq 0) { Write-QuestResult PASS 'adb' ("$adb ; " + (($v.Output | Where-Object { $_ -match 'Android Debug Bridge version' } | Select-Object -First 1) ?? 'version line not found')) }
    else { Report-Failed 'adb' "adb version failed: $($v.Output -join ' ')" }
}
else { Report-Missing 'adb' 'not found (Android SDK platform-tools; set ANDROID_HOME)' }
$aapt2 = Find-QuestTool aapt2
if ($aapt2) { Write-QuestResult PASS 'aapt2' $aapt2 } else { Report-Missing 'aapt2' 'not found (Android SDK build-tools)' }

if ($adb) {
    # Never a captured "adb devices" call that has to start the server: it can hang forever (see Start-QuestAdbServer).
    if ((Start-QuestAdbServer -Adb $adb) -ne 0) { Report-Failed 'adb start-server' 'adb start-server returned non-zero' }
    $d = Invoke-QuestNative $adb @('devices')
    $rows = @(Get-DeviceRows $d.Output)
    $models = ($cfg.expectedDeviceModels -join ' / ')
    if ($d.ExitCode -ne 0) { Report-Failed 'adb devices' ($d.Output -join ' ') }
    elseif ($rows.Count -eq 0) { Report-Blocked 'Quest device' "no adb device attached. Fix: the owner connects the headset ($models) with developer mode on" }
    else {
        $questFound = $false
        foreach ($row in $rows) {
            if ($row.State -ne 'device') { Report-Blocked "device $($row.Serial)" "state '$($row.State)' (accept the USB debugging prompt in the headset)"; continue }
            $m = Invoke-QuestNative $adb @('-s', $row.Serial, 'shell', 'getprop', 'ro.product.model')
            $model = Get-FirstLine $m
            if ($m.ExitCode -ne 0 -or -not $model) { Report-Failed "device $($row.Serial)" "getprop ro.product.model failed: $($m.Output -join ' ')" }
            elseif ($cfg.expectedDeviceModels -contains $model) { $questFound = $true; Write-QuestResult PASS 'Quest device' "serial=$($row.Serial) model=$model" }
            else { Write-QuestResult WARN 'device model' "serial=$($row.Serial) model='$model' is not one of: $models (emulators and phones are desk-test only)" }
        }
        if (-not $questFound) { Report-Blocked 'Quest device' "adb devices lists no expected model ($models). Fix: the owner connects the headset with developer mode on" }
    }
}
else { Report-Blocked 'Quest device' 'cannot check without adb' }

# ---- Other tools -------------------------------------------------------------------------------------------------------------
foreach ($t in $cfg.requiredTools) {
    $c = Get-Command $t -ErrorAction SilentlyContinue
    if (-not $c) { Report-Missing $t 'not found on PATH'; continue }
    $r = if ($t -eq 'dotnet') { Invoke-QuestNative $c.Source @('--list-sdks') } else { Invoke-QuestNative $c.Source @('--version') }
    if ($r.ExitCode -eq 0 -and (Get-FirstLine $r)) { Write-QuestResult PASS $t (($r.Output | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join '; ') }
    else { Report-Missing $t "present but unusable: $($r.Output -join ' ')" }
}
foreach ($t in $cfg.optionalTools) {
    $c = Get-Command $t -ErrorAction SilentlyContinue
    if (-not $c) { Write-QuestResult INFO "optional $t" 'not found'; continue }
    $r = Invoke-QuestNative $c.Source @('--version')
    Write-QuestResult INFO "optional $t" "$($c.Source) ; $(Get-FirstLine $r)"
}

# ---- Summary ----------------------------------------------------------------------------------------------------------------------
Write-Host ''
Write-QuestResult INFO 'summary' "missing=$($script:missing.Count) blocked=$($script:blocked.Count) failed=$($script:failed.Count)"
if ($script:missing.Count -gt 0) { Exit-Quest 'ToolsMissing' "required tool(s) missing: $($script:missing -join ', ')" }
if ($Strict -and $script:blocked.Count -gt 0) { Exit-Quest 'ToolsMissing' "-Strict: BLOCKED rig gap(s): $($script:blocked -join ', ')" }
if ($script:failed.Count -gt 0) { Exit-Quest 'CheckFailed' "failed: $($script:failed -join ', ')" }
if ($script:blocked.Count -gt 0) { Write-QuestResult INFO 'BLOCKED items' "$($script:blocked -join ', ') (rig gaps; do not fail preflight without -Strict)" }
if ($script:blocked.Count -gt 0) { Exit-Quest 'Ok' "preflight finished, NOT ready: $($script:blocked.Count) BLOCKED item(s) above (use -Strict to make them exit 10)" }
Exit-Quest 'Ok' 'preflight complete: nothing missing, blocked or failed'
