#Requires -Version 7.4
# Shared helpers for the quest-app-development scripts (unity-build.ps1, quest-preflight.ps1 and the install, pull and wifi scripts).
# Exit-code table, PASS/FAIL/BLOCKED logging, quest-app.json loading, Unity and Android SDK discovery, manifest policy, dex scan.
# Every project-specific value comes from quest-app.json (see templates/quest-app.json.md); nothing here names an app.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Shared exit-code table. Code 1 is a failed check that is not a missing tool (a failed -SelfTest case, a bad config, a lock file out of sync).
$script:QuestExit = [ordered]@{
    Ok                    = 0
    CheckFailed           = 1
    NoDevice              = 2
    InstallFailed         = 3
    LaunchFailed          = 4
    NoProcess             = 5
    NoReadyMarker         = 6
    ToolsMissing          = 10
    BuildFailed           = 11
    ManifestPermission    = 12
    ForbiddenApi          = 13
    UnpulledData          = 14
    TestsFailed           = 15
}

function Get-QuestExitCode {
    param([Parameter(Mandatory)][string]$Name)
    if (-not $script:QuestExit.Contains($Name)) { throw "QuestCommon: unknown exit code name '$Name'" }
    return [int]$script:QuestExit[$Name]
}

function Get-QuestExitTable { return $script:QuestExit }

function Test-QuestPolicyEmpty {
    # True when no permission policy is configured at all (all four permission lists empty): the manifest gate then checks only allowBackup
    # and debuggable. Callers print a WARN, because an empty policy passes every manifest.
    param([Parameter(Mandatory)]$Config)
    return (@($Config.requiredPermissions).Count + @($Config.forbiddenPermissions).Count + @($Config.forbiddenPermissionPatterns).Count + @($Config.permissionsWithoutFlags).Count) -eq 0
}

function Write-QuestResult {
    # Status: PASS, FAIL, BLOCKED, INFO, WARN. One line per check.
    param(
        [Parameter(Mandatory)][ValidateSet('PASS', 'FAIL', 'BLOCKED', 'INFO', 'WARN')][string]$Status,
        [Parameter(Mandatory)][string]$Check,
        [string]$Detail = ''
    )
    $line = "[{0}] {1}" -f $Status, $Check
    if ($Detail) { $line += ": $Detail" }
    $color = switch ($Status) { 'PASS' { 'Green' } 'FAIL' { 'Red' } 'BLOCKED' { 'Yellow' } 'WARN' { 'Yellow' } default { 'Gray' } }
    Write-Host $line -ForegroundColor $color
}

function Exit-Quest {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Message)
    $code = Get-QuestExitCode $Name
    if ($code -ne 0) { Write-QuestResult FAIL "exit $code ($Name)" $Message } else { Write-QuestResult PASS 'done' $Message }
    exit $code
}

function Invoke-QuestNative {
    # Runs a native command with a time limit, returns @{ ExitCode; Output = string[]; TimedOut } (stdout lines, then stderr lines).
    # On timeout the process tree is killed, ExitCode is 124 and Output says so: a sleeping or unauthorised headset or a dropped Wi-Fi
    # link must never hang the agent shell. Suggested limits: about 30-60 s for shell calls, 600 s for adb install and adb pull.
    param([Parameter(Mandatory)][string]$Exe, [string[]]$Arguments = @(), [int]$TimeoutSec = 60)
    $psi = [System.Diagnostics.ProcessStartInfo]::new($Exe)
    foreach ($a in $Arguments) { $psi.ArgumentList.Add([string]$a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        $so = $p.StandardOutput.ReadToEndAsync()
        $se = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            try { $p.Kill($true) } catch { }
            return [pscustomobject]@{ ExitCode = 124; Output = @("timed out after $TimeoutSec s: $([IO.Path]::GetFileName($Exe)) $($Arguments -join ' ')"); TimedOut = $true }
        }
        $p.WaitForExit()
        $null = $so.Wait(5000)
        $null = $se.Wait(5000)
        $text = $(if ($so.IsCompleted) { $so.Result } else { '' }) + $(if ($se.IsCompleted) { $se.Result } else { '' })
        $lines = @(($text -split "`r?`n") | ForEach-Object { "$_" })
        if ($lines.Count -gt 0 -and $lines[-1] -eq '') { $lines = @($lines | Select-Object -SkipLast 1) }
        return [pscustomobject]@{ ExitCode = $p.ExitCode; Output = $lines; TimedOut = $false }
    }
    finally { $p.Dispose() }
}

# ---- quest-app.json ---------------------------------------------------------------------------------------

function Expand-QuestPath {
    # Expands %VAR% and resolves a relative path against $BaseDir. Returns $null for an empty value.
    param([string]$Path, [Parameter(Mandatory)][string]$BaseDir)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $p = [Environment]::ExpandEnvironmentVariables($Path)
    if ($p -match '%[A-Za-z_]+%') { throw "environment variable not set in path '$Path'" }
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $BaseDir $p }
    return [IO.Path]::GetFullPath($p)
}

function Find-QuestConfig {
    # Walks up from $Start looking for quest-app.json. Returns the full path or $null.
    param([string]$Start = (Get-Location).Path)
    $d = [IO.DirectoryInfo]::new($Start)
    while ($d) {
        $c = Join-Path $d.FullName 'quest-app.json'
        if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
        $d = $d.Parent
    }
    return $null
}

function Read-QuestConfig {
    # Loads quest-app.json (explicit -Path, else found by walking up from the current directory), applies defaults, resolves paths.
    # Throws with a plain message when the file is missing, is not JSON, or lacks a required field.
    param([string]$Path)
    if (-not $Path) { $Path = Find-QuestConfig }
    if (-not $Path) { throw 'quest-app.json not found (walked up from the current directory). Copy templates/quest-app.json to the repository root, or pass -Config.' }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "config file not found: $Path" }
    $Path = (Resolve-Path -LiteralPath $Path).Path
    try { $raw = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable }
    catch { throw "config is not valid JSON: $Path : $($_.Exception.Message)" }
    $dir = Split-Path -Parent $Path
    $d = [ordered]@{
        package = $null; unityProjectDir = 'unity'; pinsDoc = $null; pinsDocRowRegex = '^\|\s*Unity Editor\s*\|\s*(\d+\.\d+\.\d+f\d+)'
        logTag = $null; readyMarker = $null; startupErrorMarker = $null
        setupMethod = $null; buildMethod = $null; buildDevMethod = $null; logDir = $null
        requiredPermissions = @(); forbiddenPermissions = @(); forbiddenPermissionPatterns = @(); permissionsWithoutFlags = @()
        requireAllowBackupFalse = $true; forbiddenDexMarkers = @(); devPackageSuffix = '.dev'
        expectedDeviceModels = @('Quest 3'); unityAndroidModules = @('OpenJDK', 'SDK', 'NDK')
        metaRegistry = 'https://npm.developer.oculus.com'; metaCorePackage = 'com.meta.xr.sdk.core'; metaCoreVersion = $null
        requiredTools = @('dotnet'); optionalTools = @(); dataDir = $null; pullLedger = $null
        busyStartMarker = $null; busyDoneMarker = $null
    }
    # An unknown field is an error, not a warning: a misspelt policy list ("forbiddenPermisions") would otherwise leave the list empty
    # and the manifest and dex gate would pass with no policy at all.
    $unknown = @($raw.Keys | Where-Object { -not $d.Contains($_) })
    if ($unknown.Count -gt 0) { throw "unknown field(s) in ${Path}: $($unknown -join ', ') (misspelt? see templates/quest-app.json.md for the field list)" }
    foreach ($k in @($raw.Keys)) { $d[$k] = $raw[$k] }
    foreach ($req in 'package', 'logTag') { if ([string]::IsNullOrWhiteSpace([string]$d[$req])) { throw "config field '$req' is required: $Path" } }
    foreach ($arr in 'requiredPermissions', 'forbiddenPermissions', 'forbiddenPermissionPatterns', 'permissionsWithoutFlags', 'forbiddenDexMarkers', 'expectedDeviceModels', 'unityAndroidModules', 'requiredTools', 'optionalTools') {
        $d[$arr] = @($d[$arr])
    }
    if (-not $d.readyMarker) { $d.readyMarker = "$($d.logTag)|ready" }
    if (-not $d.startupErrorMarker) { $d.startupErrorMarker = "$($d.logTag)|startup|error=" }
    if (-not $d.logDir) {
        if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA is not set; set "logDir" in quest-app.json (outside the repository)' }
        $d.logDir = "%LOCALAPPDATA%/quest-app/$($d.package)/logs"
    }
    $d.ConfigPath = $Path
    $d.RepoRoot = $dir
    $d.ProjectDir = Expand-QuestPath $d.unityProjectDir $dir
    $d.PinsDocPath = Expand-QuestPath $d.pinsDoc $dir
    $d.LogDirPath = Expand-QuestPath $d.logDir $dir
    $d.PullLedgerPath = Expand-QuestPath $d.pullLedger $dir
    return [pscustomobject]$d
}

# ---- Unity discovery --------------------------------------------------------------------------------------

function Get-QuestPinnedUnityVersion {
    # The Editor version: the pins-doc row when configured (cross-checked against ProjectSettings/ProjectVersion.txt), else ProjectVersion.txt alone.
    param([Parameter(Mandatory)]$Config)
    $pv = Join-Path $Config.ProjectDir 'ProjectSettings/ProjectVersion.txt'
    $projVer = $null
    if (Test-Path -LiteralPath $pv) {
        $t = Get-Content -LiteralPath $pv -Raw
        if ($t -match 'm_EditorVersion:\s*(\S+)') { $projVer = $Matches[1] }
    }
    if ($Config.PinsDocPath) {
        if (-not (Test-Path -LiteralPath $Config.PinsDocPath)) { throw "pins doc not found: $($Config.PinsDocPath)" }
        $m = Select-String -LiteralPath $Config.PinsDocPath -Pattern $Config.pinsDocRowRegex | Select-Object -First 1
        if (-not $m -or $m.Matches[0].Groups.Count -lt 2) { throw "no Unity Editor row matched /$($Config.pinsDocRowRegex)/ in $($Config.PinsDocPath)" }
        $ver = $m.Matches[0].Groups[1].Value
        if ($projVer -and $projVer -ne $ver) { throw "ProjectVersion.txt says $projVer but the pins doc pins $ver" }
        return $ver
    }
    if (-not $projVer) { throw "no pins doc configured and no m_EditorVersion in $pv" }
    return $projVer
}

function Find-QuestUnityEditorRoot {
    # Returns the "Editor" directory (the one holding Unity.exe) of $Version, or $null. Unreadable Hub files are collected in
    # $Problems (a [System.Collections.Generic.List[string]] the caller passes) instead of being skipped silently.
    param(
        [Parameter(Mandatory)][string]$Version,
        [string]$ProgramFiles = $env:ProgramFiles,
        [string]$AppData = $env:APPDATA,
        [System.Collections.Generic.List[string]]$Problems
    )
    $cands = [System.Collections.Generic.List[string]]::new()
    if ($ProgramFiles) { $cands.Add((Join-Path $ProgramFiles "Unity/Hub/Editor/$Version/Editor")) }
    $hub = if ($AppData) { Join-Path $AppData 'UnityHub' } else { $null }
    if ($hub) {
        $sec = Join-Path $hub 'secondaryInstallPath.json'
        if (Test-Path -LiteralPath $sec) {
            $p = $null
            try { $p = Get-Content -LiteralPath $sec -Raw | ConvertFrom-Json } catch { if ($null -ne $Problems) { $Problems.Add("unreadable: $sec : $($_.Exception.Message)") } }
            if ($p -is [string] -and $p.Trim()) { $cands.Add((Join-Path $p "$Version/Editor")) }
        }
        foreach ($f in 'editors-v2.json', 'editors.json') {
            $fp = Join-Path $hub $f
            if (-not (Test-Path -LiteralPath $fp)) { continue }
            try { $j = Get-Content -LiteralPath $fp -Raw | ConvertFrom-Json } catch { if ($null -ne $Problems) { $Problems.Add("unreadable: $fp : $($_.Exception.Message)") }; continue }
            # editors.json: object keyed by version with .location (array); editors-v2.json: .data[] with .version and .location.
            $entries = @()
            if ($j.PSObject.Properties['data']) { $entries = @($j.data | Where-Object { $_.version -eq $Version }) | ForEach-Object { $_.location } }
            elseif ($j.PSObject.Properties[$Version]) { $entries = @($j.$Version.location) }
            foreach ($loc in $entries) { if ($loc) { $cands.Add((Split-Path -Parent ([string]$loc))) } }
        }
    }
    foreach ($c in $cands) { if (Test-Path -LiteralPath (Join-Path $c 'Unity.exe')) { return $c } }
    return $null
}

# ---- Android SDK discovery ---------------------------------------------------------------------------------

function Start-QuestAdbServer {
    # Starts the adb server, if it is not running, WITHOUT capturing output. A captured call ("& adb devices 2>&1") that has to start the
    # server never returns: the forked server inherits the output pipe and keeps it open (seen after a Unity batch run, which kills the
    # adb server on exit). No output redirection and no window: the server inherits nothing PowerShell waits on.
    # Returns the exit code; throws after 30 s.
    param([Parameter(Mandatory)][string]$Adb)
    $psi = [System.Diagnostics.ProcessStartInfo]::new($Adb, 'start-server')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch { }; throw "adb start-server did not finish within 30 s ($Adb)" }
        return $p.ExitCode
    }
    finally { $p.Dispose() }
}

function Get-QuestAndroidSdkRoot {
    # ANDROID_HOME, ANDROID_SDK_ROOT, then %LOCALAPPDATA%\Android\Sdk. Returns $null when none exists.
    $candidates = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA 'Android/Sdk') }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Container)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

function Find-QuestTool {
    # Returns the path of adb or aapt2, or $null. aapt2 comes from the newest build-tools directory.
    param([Parameter(Mandatory)][ValidateSet('adb', 'aapt2')][string]$Name)
    $sdk = Get-QuestAndroidSdkRoot
    if ($Name -eq 'adb') {
        if ($sdk) {
            foreach ($leaf in 'adb.exe', 'adb') {
                $p = Join-Path $sdk "platform-tools/$leaf"
                if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
            }
        }
        $cmd = Get-Command adb -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        return $null
    }
    if ($sdk) {
        $bt = Join-Path $sdk 'build-tools'
        if (Test-Path -LiteralPath $bt -PathType Container) {
            $dirs = Get-ChildItem -LiteralPath $bt -Directory | ForEach-Object {
                $v = $null
                $clean = ($_.Name -replace '-.*$', '')
                if ([version]::TryParse($clean, [ref]$v)) { [pscustomobject]@{ V = $v; Dir = $_.FullName } }
            } | Sort-Object V -Descending
            foreach ($d in $dirs) {
                foreach ($leaf in 'aapt2.exe', 'aapt2') {
                    $p = Join-Path $d.Dir $leaf
                    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
                }
            }
        }
    }
    $cmd = Get-Command aapt2 -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# ---- Manifest model -------------------------------------------------------------------------------------------
# Model: @{ Package = string|$null; Permissions = string[]; PermissionsWithFlags = string[]; AllowBackup, FragileUserData, Debuggable = 'true'|'false'|'absent' }

function ConvertFrom-QuestManifestXml {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "manifest not found: $Path" }
    try { [xml]$doc = Get-Content -LiteralPath $Path -Raw }
    catch { throw "manifest XML parse failed: $Path : $($_.Exception.Message)" }
    $ns = [System.Xml.XmlNamespaceManager]::new($doc.NameTable)
    $ns.AddNamespace('android', 'http://schemas.android.com/apk/res/android')
    if (-not $doc.manifest) { throw "not an Android manifest (no <manifest> root): $Path" }
    $androidNs = 'http://schemas.android.com/apk/res/android'
    $nodes = @($doc.SelectNodes('/manifest/uses-permission | /manifest/uses-permission-sdk-23', $ns))
    $perms = @($nodes | ForEach-Object { $_.GetAttribute('name', $androidNs) } | Where-Object { $_ })
    $withFlags = @($nodes | Where-Object { $_.HasAttribute('usesPermissionFlags', $androidNs) } | ForEach-Object { $_.GetAttribute('name', $androidNs) } | Where-Object { $_ })
    $app = $doc.SelectSingleNode('/manifest/application', $ns)
    $flag = {
        param($attr)
        if (-not $app) { return 'absent' }
        $v = $app.GetAttribute($attr, $androidNs)
        if ([string]::IsNullOrEmpty($v)) { 'absent' } else { $v.ToLowerInvariant() }
    }
    $pkg = $doc.manifest.GetAttribute('package')
    return [pscustomobject]@{
        Package              = $(if ([string]::IsNullOrEmpty($pkg)) { $null } else { $pkg })
        Permissions          = $perms
        PermissionsWithFlags = $withFlags
        AllowBackup          = (& $flag 'allowBackup')
        FragileUserData      = (& $flag 'hasFragileUserData')
        Debuggable           = (& $flag 'debuggable')
    }
}

function ConvertFrom-QuestAaptOutput {
    # PermissionLines: output of "aapt2 dump permissions <apk>". XmlTreeLines: "aapt2 dump xmltree --file AndroidManifest.xml <apk>".
    param([Parameter(Mandatory)][string[]]$PermissionLines, [Parameter(Mandatory)][string[]]$XmlTreeLines)
    $perms = @($PermissionLines | ForEach-Object {
            if ($_ -match "^\s*(?:uses-permission(?:-sdk-23)?|permission)\s*:\s*name='([^']+)'") { $Matches[1] }
        } | Where-Object { $_ })
    $pkgName = $null
    foreach ($l in $PermissionLines) { if ($l -match '^\s*package:\s*(?:name=)?''?([^\s'']+)') { $pkgName = $Matches[1]; break } }
    # Permissions that carry usesPermissionFlags (for example neverForLocation): walk the uses-permission elements of the xmltree.
    $withFlags = [System.Collections.Generic.List[string]]::new()
    $inPerm = $false; $curName = $null; $curFlags = $false
    $flush = { if ($inPerm -and $curName -and $curFlags) { $withFlags.Add($curName) } }
    foreach ($l in $XmlTreeLines) {
        if ($l -match '^\s*E:\s') {
            & $flush
            $inPerm = ($l -match '^\s*E:\s+uses-permission(?:-sdk-23)?\b'); $curName = $null; $curFlags = $false
            continue
        }
        if ($inPerm) {
            if ($l -match '[:\s]name(?:\(0x[0-9a-fA-F]+\))?="([^"]+)"') { $curName = $Matches[1] }
            if ($l.Contains('usesPermissionFlags')) { $curFlags = $true }
        }
    }
    & $flush
    $inApp = $false
    $flags = @{ allowBackup = 'absent'; hasFragileUserData = 'absent'; debuggable = 'absent' }
    foreach ($l in $XmlTreeLines) {
        if ($l -match '^\s*E:\s+application\b') { $inApp = $true; continue }
        if ($inApp -and $l -match '^\s*E:\s+(?!application)') { break }
        if ($inApp -and $l -match 'A:\s+(?:http://schemas\.android\.com/apk/res/android:)?(allowBackup|hasFragileUserData|debuggable)(?:\(0x[0-9a-fA-F]+\))?=(?:\(type [^)]*\))?(\S+)') {
            $flagName = $Matches[1]
            $raw = $Matches[2]
            $val = if ($raw -match '^(?:true|0xffffffff)') { 'true' } elseif ($raw -match '^(?:false|0x0)') { 'false' } else { throw "unrecognised $flagName value '$raw' in aapt2 xmltree line: $l" }
            $flags[$flagName] = $val
        }
    }
    return [pscustomobject]@{ Package = $pkgName; Permissions = $perms; PermissionsWithFlags = $withFlags.ToArray(); AllowBackup = $flags['allowBackup']; FragileUserData = $flags['hasFragileUserData']; Debuggable = $flags['debuggable'] }
}

function Test-QuestManifestModel {
    # Returns string[] of violations (empty = pass), using the policy in $Config.
    # -AllowPermission (names from forbiddenPermissions) and -AllowDebuggable relax the guard only for a package ending in devPackageSuffix
    # (the desk-only build); for any other package, giving one of them is itself a violation. Package comes from -PackageName or the model.
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)]$Config, [string[]]$AllowPermission = @(), [switch]$AllowDebuggable, [string]$PackageName)
    $v = [System.Collections.Generic.List[string]]::new()
    if (-not $PackageName -and $Model.PSObject.Properties['Package']) { $PackageName = [string]$Model.Package }
    $suffix = [string]$Config.devPackageSuffix
    $isDev = [bool]$PackageName -and [bool]$suffix -and $PackageName.EndsWith($suffix, [StringComparison]::Ordinal)
    $relaxed = [System.Collections.Generic.List[string]]::new()
    foreach ($a in $AllowPermission) { $relaxed.Add("-AllowPermission $a") }
    if ($AllowDebuggable) { $relaxed.Add('-AllowDebuggable') }
    if ($relaxed.Count -gt 0 -and -not $isDev) {
        $v.Add("relaxation given ($($relaxed -join ', ')) but the package is '$PackageName', not a desk-only '$suffix' applicationId: the data-holding app never gets a relaxed manifest guard")
    }
    foreach ($r in $Config.requiredPermissions) {
        if ($Model.Permissions -notcontains $r) { $v.Add("required permission missing: $r") }
    }
    foreach ($f in $Config.forbiddenPermissions) {
        if ($AllowPermission -contains $f) { continue }
        if ($Model.Permissions -contains $f) { $v.Add("forbidden permission present: $f") }
    }
    foreach ($p in $Model.Permissions) {
        foreach ($pat in $Config.forbiddenPermissionPatterns) {
            if ($p.ToUpperInvariant().Contains(([string]$pat).ToUpperInvariant())) { $v.Add("forbidden permission pattern '$pat' matches: $p") }
        }
    }
    if ($Model.PSObject.Properties['PermissionsWithFlags']) {
        foreach ($p in $Config.permissionsWithoutFlags) {
            if ($Model.PermissionsWithFlags -contains $p) { $v.Add("$p carries usesPermissionFlags; the config requires it without flags") }
        }
    }
    if ($Config.requireAllowBackupFalse -and $Model.AllowBackup -ne 'false') {
        $v.Add("android:allowBackup must be explicitly false (found: $($Model.AllowBackup))")
    }
    # The data-holding app is never a Development Build. Only a desk-only dev-suffix build may be debuggable.
    if ($Model.Debuggable -eq 'true' -and -not $AllowDebuggable) {
        $v.Add('android:debuggable="true": a Development Build must never hold private data (use -AllowDebuggable only for a desk-only dev-suffix build)')
    }
    return , $v.ToArray()
}

# ---- Logcat parsing ------------------------------------------------------------------------------------------

function Get-QuestStartupError {
    # Returns the text after the first startupErrorMarker (default "<TAG>|startup|error=") in logcat lines, or $null. Works on any logcat
    # format (brief/threadtime): everything after the marker to the end of the line.
    param([string[]]$LogLines = @(), [Parameter(Mandatory)][string]$Marker)
    foreach ($l in $LogLines) {
        $i = $l.IndexOf($Marker, [StringComparison]::Ordinal)
        if ($i -ge 0) { return $l.Substring($i + $Marker.Length).Trim() }
    }
    return $null
}

# ---- Dex scan ------------------------------------------------------------------------------------------------

function Find-QuestDexMarkersInBytes {
    param([Parameter(Mandatory)][byte[]]$Bytes, [Parameter(Mandatory)][string[]]$Markers)
    # A package marker (one with '/') matches class code: the dex type descriptor "L<marker>/..." or the slash form in any other position.
    # The dotted form is NOT matched: it is a reflective class-name string, not the library. Every Unity 6 Android build carries
    # "com.google.firebase.analytics.FirebaseAnalytics" in Unity's own com/unity3d/player/FirebaseIdentifiersHelper, which looks Firebase up
    # only if the app ships it. Plain markers (no '/') match anywhere.
    $text = [System.Text.Encoding]::Latin1.GetString($Bytes)
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($m in $Markers) {
        if ($text.IndexOf($m, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $found.Add($m) }
    }
    return , $found.ToArray()
}

function Find-QuestDexMarkersInApk {
    # Returns @{ DexCount; Hits = string[] } ("<entry>: <marker>"). Throws when the APK has no classes*.dex.
    param([Parameter(Mandatory)][string]$ApkPath, [Parameter(Mandatory)][string[]]$Markers)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $ApkPath).Path)
    try {
        $dex = @($zip.Entries | Where-Object { $_.FullName -match '^classes\d*\.dex$' })
        if ($dex.Count -eq 0) { throw "no classes*.dex in $ApkPath (cannot run the forbidden-API check)" }
        $hits = [System.Collections.Generic.List[string]]::new()
        foreach ($e in $dex) {
            $ms = [System.IO.MemoryStream]::new()
            $s = $e.Open()
            try { $s.CopyTo($ms) } finally { $s.Dispose() }
            foreach ($m in (Find-QuestDexMarkersInBytes -Bytes $ms.ToArray() -Markers $Markers)) { $hits.Add("$($e.FullName): $m") }
            $ms.Dispose()
        }
        return [pscustomobject]@{ DexCount = $dex.Count; Hits = $hits.ToArray() }
    }
    finally { $zip.Dispose() }
}

# ---- Pull-ledger guard ---------------------------------------------------------------------------------------

function Get-QuestUnpulledItems {
    # Items: names of data folders found on the device (for example session folders). Acked: hashtable name -> bool (a pull-ledger entry or
    # ack file exists for that folder). Returns the names without an ack.
    param([string[]]$Items = @(), [Parameter(Mandatory)][hashtable]$Acked)
    return , @($Items | Where-Object { -not ($Acked.ContainsKey($_) -and $Acked[$_]) })
}

# ---- Device selection, device folders and the pull ledger (used by install-and-launch.ps1 and quest-pull.ps1) -----------------------

function Test-QuestPathInside {
    # True when $Path is $Root or below it (case-insensitive, after full-path resolution). Used to keep pulled data and ledgers out of git.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Root)
    $p = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $r = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    return $p.Equals($r, [StringComparison]::OrdinalIgnoreCase) -or
        $p.StartsWith($r + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
        $p.StartsWith($r + [IO.Path]::AltDirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
}

function ConvertFrom-QuestAdbDevices {
    # Output of "adb devices" -> objects { Serial; State } for every state adb prints (device, unauthorized, offline, authorizing,
    # connecting, no permissions, recovery, sideload, bootloader, rescue, host), so a half-ready headset is reported by its state and not as "none attached".
    param([string[]]$Lines = @())
    $rx = '^(\S+)\s+(device|unauthorized|offline|authorizing|connecting|recovery|sideload|bootloader|rescue|host|no permissions)(\s.*)?$'
    return @($Lines | Where-Object { $_ -match $rx } | ForEach-Object {
            $null = $_ -match $rx
            [pscustomobject]@{ Serial = $Matches[1]; State = $Matches[2] }
        })
}

function Select-QuestDevice {
    # Starts the adb server (never captured, see Start-QuestAdbServer), lists devices, applies -Serial, and returns the one usable serial.
    # Exits with NoDevice (2) when there is none, several, or the one is not in the 'device' state (unauthorized, offline, authorizing, ...).
    param([Parameter(Mandatory)][string]$Adb, [string]$Serial)
    if ((Start-QuestAdbServer -Adb $Adb) -ne 0) { Exit-Quest ToolsMissing 'adb start-server failed' }
    $r = Invoke-QuestNative $Adb @('devices')
    if ($r.ExitCode -ne 0) { Exit-Quest NoDevice "adb devices failed: $($r.Output -join ' ')" }
    $rows = @(ConvertFrom-QuestAdbDevices $r.Output)
    if ($Serial) { $rows = @($rows | Where-Object { $_.Serial -eq $Serial }) }
    if ($rows.Count -eq 0) { Exit-Quest NoDevice 'no adb device attached (connect the headset by USB or wireless adb, developer mode on)' }
    if ($rows.Count -gt 1) { Exit-Quest NoDevice "more than one device attached ($($rows.Serial -join ', ')); pass -Serial <one of them> (after adb-wifi.ps1 -Bootstrap with the cable still in, the USB serial and <ip>:5555 are both listed: pass the <ip>:5555 one, or unplug)" }
    if ($rows[0].State -ne 'device') { Exit-Quest NoDevice "device $($rows[0].Serial) is '$($rows[0].State)' (accept the debugging prompt inside the headset)" }
    return $rows[0].Serial
}

function ConvertFrom-QuestLsDirs {
    # Output of "ls -1 -p": directory names (lines ending in '/'), without the slash. Plain files are skipped.
    param([string[]]$Lines = @())
    return , @($Lines | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ -match '^.+/$' } | ForEach-Object { $_.Substring(0, $_.Length - 1) })
}

function Get-QuestDeviceChildDirs {
    # Lists the child directories of a device path. Returns @{ Status = 'ok'|'missing'|'error'; Dirs = string[]; Detail }.
    # 'error' means the listing could not be trusted; callers must refuse, never treat it as empty.
    param([Parameter(Mandatory)][string]$Adb, [Parameter(Mandatory)][string]$Serial, [Parameter(Mandatory)][string]$Path)
    if ($Path -notmatch '^/[A-Za-z0-9._/ -]+$') { return [pscustomobject]@{ Status = 'error'; Dirs = @(); Detail = "unsafe device path '$Path'" } }
    $r = Invoke-QuestNative $Adb @('-s', $Serial, 'shell', "ls -1 -p '$Path'")
    $text = $r.Output -join "`n"
    if ($text -match 'No such file or directory') { return [pscustomobject]@{ Status = 'missing'; Dirs = @(); Detail = $text } }
    if ($r.ExitCode -ne 0) { return [pscustomobject]@{ Status = 'error'; Dirs = @(); Detail = $text } }
    return [pscustomobject]@{ Status = 'ok'; Dirs = @(ConvertFrom-QuestLsDirs $r.Output); Detail = '' }
}

function Read-QuestPullLedger {
    # Entries of the pull ledger (JSON lines). A missing file or an empty path is an empty list; an unreadable line throws.
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return , @() }
    $entries = @()
    $n = 0
    foreach ($line in [IO.File]::ReadAllLines($Path, [Text.UTF8Encoding]::new($false, $true))) {
        $n++
        if (-not $line.Trim()) { continue }
        try { $e = $line | ConvertFrom-Json } catch { throw "pull ledger ${Path} line ${n} is not valid JSON: $($_.Exception.Message)" }
        if (-not ($e.PSObject.Properties['folder'] -and $e.PSObject.Properties['listing_sha256'])) { throw "pull ledger ${Path} line ${n} has no folder/listing_sha256" }
        $entries += $e
    }
    return , $entries
}

function Get-QuestUnpulledFolders {
    # DeviceFolders: names such as "sessions/2026-01-01". Ledger: entries from Read-QuestPullLedger. Package: an entry that names a
    # different package does not count; an entry without a package counts for any. Returns the folders with no matching entry.
    # DeviceHashes (optional): folder name -> SHA-256 of the folder's current device listing (Get-QuestDeviceFolderHashes). When a folder has a
    # key there, an entry counts only if its listing_sha256 equals that hash, so a folder that grew or was rewritten after the pull is
    # unpulled again; an empty hash (listing failed) matches nothing. Without DeviceHashes only names are compared.
    param([string[]]$DeviceFolders = @(), $Ledger = @(), [string]$Package, [hashtable]$DeviceHashes)
    $have = @{}
    foreach ($e in $Ledger) {
        $ep = if ($e.PSObject.Properties['package']) { [string]$e.package } else { '' }
        if ($ep -and $Package -and $ep -ne $Package) { continue }
        $f = [string]$e.folder
        if ($DeviceHashes -and $DeviceHashes.ContainsKey($f)) {
            $dh = [string]$DeviceHashes[$f]
            if (-not $dh -or [string]$e.listing_sha256 -ne $dh) { continue }
        }
        $have[$f] = $true
    }
    return , @($DeviceFolders | Where-Object { -not $have.ContainsKey($_) })
}

function Get-QuestInstallState {
    # "adb shell pm path <pkg>" result -> 'installed' | 'absent' | 'error'. Only "package:" output means installed and only empty output
    # (exit 0 or 1) means absent; anything else (device offline, a timeout, "error: ...") is 'error' and callers must refuse, never assume absent.
    param([int]$ExitCode, [string[]]$Lines = @())
    $t = ($Lines -join ' ').Trim()
    if ($ExitCode -eq 0 -and $t -match '(^|\s)package:') { return 'installed' }
    if (-not $t -and ($ExitCode -eq 0 -or $ExitCode -eq 1)) { return 'absent' }
    return 'error'
}

function Get-QuestPidState {
    # "adb shell pidof <pkg>" result -> @{ State = 'running'|'stopped'|'error'; Pid }. 'stopped' is empty output with exit 0 or 1 only.
    param([int]$ExitCode, [string[]]$Lines = @())
    $t = ($Lines -join ' ').Trim()
    if ($t -match '^\d+(\s+\d+)*$') { return [pscustomobject]@{ State = 'running'; Pid = ($t -split '\s+')[0] } }
    if (-not $t -and ($ExitCode -eq 0 -or $ExitCode -eq 1)) { return [pscustomobject]@{ State = 'stopped'; Pid = $null } }
    return [pscustomobject]@{ State = 'error'; Pid = $null }
}

function Test-QuestBusyFromLog {
    # Logcat lines of one process, StartMarker, DoneMarker -> $true when the last start line has no done line after it (a long operation,
    # such as a capture or scan, is in progress). Both markers empty -> $false (the caller then treats any running app as busy).
    param([string[]]$LogLines = @(), [string]$StartMarker, [string]$DoneMarker)
    if (-not $StartMarker) { return $false }
    $lastStart = -1; $lastDone = -1; $i = 0
    foreach ($l in $LogLines) {
        if ($l.Contains($StartMarker)) { $lastStart = $i }
        if ($DoneMarker -and $l.Contains($DoneMarker)) { $lastDone = $i }
        $i++
    }
    return ($lastStart -ge 0 -and $lastStart -gt $lastDone)
}

function Get-QuestDeviceFolderHashes {
    # For each name ("top/child", relative to DataDir) lists the files on the device (stat, as quest-pull.ps1 does) and returns a hashtable
    # name -> listing SHA-256, or '' for a folder whose listing failed or could not be parsed (Get-QuestUnpulledFolders then counts it unpulled).
    param([Parameter(Mandatory)][string]$Adb, [Parameter(Mandatory)][string]$Serial, [Parameter(Mandatory)][string]$DataDir, [string[]]$Names = @())
    $h = @{}
    foreach ($n in $Names) {
        $path = "$DataDir/$n"
        if ($path -notmatch '^/[A-Za-z0-9._/ -]+$') { $h[$n] = ''; continue }
        $r = Invoke-QuestNative $Adb @('-s', $Serial, 'shell', "cd '$path' && find . -type f -exec stat -c '%s %n' {} +") -TimeoutSec 120
        if ($r.ExitCode -ne 0) { $h[$n] = ''; continue }
        try { $h[$n] = Get-QuestListingSha256 -Listing (ConvertFrom-QuestStatListing -Lines $r.Output) } catch { $h[$n] = '' }
    }
    return $h
}

function Get-QuestListingSha256 {
    # Listing: objects with Size (int64) and Path (relative, forward slashes). SHA-256 of the sorted "<size> <path>" lines.
    param([Parameter(Mandatory)]$Listing)
    $lines = @($Listing | ForEach-Object { "{0} {1}" -f $_.Size, $_.Path } | Sort-Object -CaseSensitive)
    $bytes = [Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))
    return ([BitConverter]::ToString([Security.Cryptography.SHA256]::HashData($bytes)) -replace '-', '').ToLowerInvariant()
}

function ConvertFrom-QuestStatListing {
    # Parses lines of: cd <folder> && find . -type f -exec stat -c '%s %n' {} +   A line that does not parse throws: a listing we cannot
    # read must never become a verified pull.
    param([string[]]$Lines = @())
    $out = @()
    foreach ($l in $Lines) {
        if (-not $l.Trim()) { continue }
        if ($l -notmatch '^(\d+) \./(.+)$') { throw "cannot parse device listing line: '$l'" }
        $out += [pscustomobject]@{ Size = [int64]$Matches[1]; Path = $Matches[2] }
    }
    return , $out
}

function Compare-QuestPulledFolder {
    # Problems list (empty = every device file exists locally with the same size).
    param([Parameter(Mandatory)]$Listing, [Parameter(Mandatory)][string]$LocalFolder)
    $problems = @()
    foreach ($f in $Listing) {
        $p = Join-Path $LocalFolder ($f.Path -replace '/', [IO.Path]::DirectorySeparatorChar)
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $problems += "missing locally: $($f.Path)"; continue }
        $len = (Get-Item -LiteralPath $p).Length
        if ($len -ne $f.Size) { $problems += "size differs: $($f.Path) device $($f.Size) local $len" }
    }
    return , $problems
}

function Add-QuestPullLedgerEntry {
    # Appends one JSON line (flushed to disk). The entry holds names, counts and a checksum of the verified listing, never data or paths.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$RunId,
        [Parameter(Mandatory)][string]$Package, [Parameter(Mandatory)]$Listing)
    $dir = Split-Path -Parent $Path
    if ($dir) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $entry = [ordered]@{
        schema = 'quest-app/pull-ledger@1'; package = $Package; folder = $Folder; run_id = $RunId
        pulled_utc = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        files = @($Listing).Count; bytes = [int64](@($Listing | Measure-Object -Property Size -Sum).Sum)
        listing_sha256 = (Get-QuestListingSha256 -Listing $Listing)
    }
    $line = ($entry | ConvertTo-Json -Compress) + "`n"
    $fs = [IO.File]::Open($Path, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    try { $b = [Text.UTF8Encoding]::new($false).GetBytes($line); $fs.Write($b, 0, $b.Length); $fs.Flush($true) }
    finally { $fs.Dispose() }
}

Export-ModuleMember -Function Get-QuestExitCode, Get-QuestExitTable, Test-QuestPolicyEmpty, Get-QuestInstallState, Get-QuestPidState, Test-QuestBusyFromLog, Get-QuestDeviceFolderHashes, Write-QuestResult, Exit-Quest, Invoke-QuestNative,
Expand-QuestPath, Find-QuestConfig, Read-QuestConfig, Get-QuestPinnedUnityVersion, Find-QuestUnityEditorRoot,
Get-QuestAndroidSdkRoot, Start-QuestAdbServer, Find-QuestTool, ConvertFrom-QuestManifestXml, ConvertFrom-QuestAaptOutput,
Test-QuestManifestModel, Get-QuestStartupError, Find-QuestDexMarkersInBytes, Find-QuestDexMarkersInApk, Get-QuestUnpulledItems,
Test-QuestPathInside, ConvertFrom-QuestAdbDevices, Select-QuestDevice, ConvertFrom-QuestLsDirs, Get-QuestDeviceChildDirs,
Read-QuestPullLedger, Get-QuestUnpulledFolders, Get-QuestListingSha256, ConvertFrom-QuestStatListing, Compare-QuestPulledFolder, Add-QuestPullLedgerEntry
