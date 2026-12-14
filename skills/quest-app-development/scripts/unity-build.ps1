#Requires -Version 7.4
<#
.SYNOPSIS
  Run the pinned Unity editor in batch mode for a Quest app: compile, project setup, build the APK, or run EditMode tests.
.DESCRIPTION
  Configured by quest-app.json (found by walking up from the current directory, or -Config). Modes (exactly one):
    -Compile   open the project, compile all scripts, quit.
    -Setup     -executeMethod <setupMethod>
    -Build     -executeMethod <buildMethod> (data-holding id, never a Development Build); add -Dev for the desk-only
               Development Build (<buildDevMethod>)
    -EditMode  -runTests -testPlatform EditMode, results XML parsed; add -TestFilter "<NUnit filter>" to narrow the run.
               Prints every tracked file the run changed (a batch run can dirty scenes and assets). It reverts nothing.
    -SelfTest  parse canned Editor.log and result-XML snippets, the policy check and the config loader; no Unity needed
  The editor version is ProjectSettings/ProjectVersion.txt, cross-checked against the pins-doc row when pinsDoc is configured. The Editor is
  located under the Unity Hub install paths. The full Editor log goes to a file outside the repository (logDir); the console shows only
  a summary: deduplicated "error CS" lines with file:line, the Gradle "What went wrong" block and "failed with output:" lines (BuildFailed),
  the licence BLOCKED message, the build result and the APK path and size. -Build -Dev runs NO manifest or dex gate (the dev APK is desk-only and
  carries debuggable, injected permissions and editor-agent classes); install-and-launch.ps1 is where its relaxations are named and checked.
  This script never activates, returns or manages a Unity licence.
  Log lines it reads (TAG is logTag): TAG|setup|ok, TAG|setup|FAILED <text>, TAG|build|result=<r>|errors=<n>|warnings=<n>|bytes=<n>,
  TAG|build|ok|<apk path relative to the Unity project>, TAG|build|FAILED <text>.
  Exit codes: 0 ok; 10 tools missing (editor not found) or BLOCKED because the Unity licence is not activated; 11 compile/setup/build
  failure (also: timeout, no clean shutdown, another editor has the project open); 12 the built APK's manifest breaks the policy;
  13 the built APK holds a forbidden SDK marker; 15 EditMode tests failed; 1 usage or config error, or a failed -SelfTest case.
.PARAMETER Config      Path to quest-app.json (default: found by walking up from the current directory).
.PARAMETER LogFile     Editor log path (default <logDir>/unity-<mode>-<utc stamp>.log). Must be outside the repository.
.PARAMETER UnityExe    Override the Unity.exe path (default: located from the pinned version).
.PARAMETER TestFilter  NUnit test filter passed to -testFilter (EditMode only).
.PARAMETER TimeoutMinutes  Kill the editor after this long (default 60).
#>
[CmdletBinding()]
param(
    [switch]$Compile,
    [switch]$Setup,
    [switch]$Build,
    [switch]$Dev,
    [switch]$EditMode,
    [switch]$SelfTest,
    [string]$Config,
    [string]$LogFile,
    [string]$UnityExe,
    [string]$TestFilter,
    [int]$TimeoutMinutes = 60
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QuestCommon.psm1') -Force

# ---- Log parser (pure; covered by -SelfTest) ------------------------------------------------------------------

function Get-UnityLogSummary {
    # Input: Editor.log lines and the log tag. Returns an object with the facts the script reports.
    param([string[]]$Lines = @(), [Parameter(Mandatory)][string]$Tag)
    $t = [regex]::Escape($Tag)
    $licence = $false; $locked = $false; $quit = $false; $aborted = @()
    $cs = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $hints = [System.Collections.Generic.HashSet[string]]::new()
    $setupOk = $false; $setupFail = $null; $buildOk = $null; $buildFail = $null; $buildResult = $null
    $scriptErr = [System.Collections.Generic.List[string]]::new()
    $gradleFailed = $false; $gradleBlock = [System.Collections.Generic.List[string]]::new(); $inWent = $false; $nativeFail = [System.Collections.Generic.List[string]]::new()
    foreach ($l in $Lines) {
        # Gradle: "Gradle build failed" / "FAILURE: Build failed with an exception"; the cause is the block after "* What went wrong:".
        if ($l -match 'Gradle build failed|FAILURE: Build failed with an exception') { $gradleFailed = $true }
        if ($l -match '^\s*\*\s*What went wrong:') { $gradleFailed = $true; $inWent = $true; continue }
        if ($inWent) {
            if ($l -match '^\s*\*\s*(Try|Exception is|Get more help)' -or $gradleBlock.Count -ge 12) { $inWent = $false }
            elseif ($l.Trim()) { $gradleBlock.Add($l.Trim()) }
        }
        # A native build step (IL2CPP, linker) failing: "... failed with output:" is followed by the tool output.
        if ($l -match 'failed with output:') { $nativeFail.Add($l.Trim()) }
        if ($l -match 'No valid Unity Editor license|Unity has not been activated|no valid license|License is not active') { $licence = $true }
        if ($l -match 'another Unity instance is running with this project open|Multiple Unity instances cannot open the same project') { $locked = $true }
        if ($l -match 'Batchmode quit successfully invoked') { $quit = $true }
        if ($l -match '^\s*Aborting batchmode due to failure') { $aborted += $l.Trim() }
        # Compiler diagnostics: "Assets/Foo/Bar.cs(12,5): error CS0103: message". Deduplicated (Unity prints each twice).
        if ($l -match '^\s*(?<file>[^\s(][^()]*?\.cs)\((?<line>\d+),(?<col>\d+)\):\s*error\s+(?<code>CS\d+):\s*(?<msg>.*?)\s*(?:\[[^\]]*\])?\s*$') {
            $key = "{0}:{1}: error {2}: {3}" -f $Matches['file'], $Matches['line'], $Matches['code'], $Matches['msg']
            if ($seen.Add($key)) { $cs.Add($key) }
        }
        if ($l -match "Enable the built in package '([^']+)'") { $null = $hints.Add($Matches[1]) }
        # Unity's own script checks, which compile cleanly but break at run time: "Script error (MyApp): Start() can not take parameters."
        if ($l -match '^\s*(Script error \([^)]+\):.*?)\s*$') { $k = $Matches[1]; if ($seen.Add($k)) { $scriptErr.Add($k) } }
        if ($l -match "$t\|setup\|ok") { $setupOk = $true }
        if ($l -match "$t\|setup\|FAILED\s*(.*)$") { $setupFail = $Matches[1].Trim() }
        if ($l -match "$t\|build\|result=(\w+)\|errors=(\d+)\|warnings=(\d+)\|bytes=(\d+)") { $buildResult = [pscustomobject]@{ Result = $Matches[1]; Errors = [int]$Matches[2]; Warnings = [int]$Matches[3]; Bytes = [int64]$Matches[4] } }
        if ($l -match "$t\|build\|ok\|(?<path>[^|\s]+)") { $buildOk = $Matches['path'] }
        if ($l -match "$t\|build\|FAILED\s*(.*)$") { $buildFail = $Matches[1].Trim() }
    }
    return [pscustomobject]@{
        LicenceMissing = $licence; ProjectLocked = $locked; CleanQuit = $quit; Aborted = $aborted
        CompileErrors = $cs.ToArray(); ScriptErrors = $scriptErr.ToArray(); BuiltInPackageHints = @($hints | Sort-Object); SetupOk = $setupOk; SetupFailure = $setupFail
        BuildOkPath = $buildOk; BuildFailure = $buildFail; BuildResult = $buildResult
        GradleFailed = $gradleFailed; GradleBlock = $gradleBlock.ToArray(); NativeStepFailures = $nativeFail.ToArray()
    }
}

# ---- EditMode results (pure; covered by -SelfTest) ----------------------------------------------------------------

function Get-EditModeSummary {
    # Input: path of the NUnit 3 XML Unity writes for -runTests. Returns Total/Passed/Failed/Skipped/Inconclusive and the failed cases
    # (FullName, Message first line, Location = first stack line).
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "EditMode result file not found: $Path" }
    try { [xml]$x = Get-Content -LiteralPath $Path -Raw } catch { throw "EditMode result file is not XML: $Path : $($_.Exception.Message)" }
    $run = $x.SelectSingleNode('/test-run')
    if (-not $run) { throw "no <test-run> root in $Path" }
    $failed = foreach ($c in $x.SelectNodes('//test-case[@result="Failed"]')) {
        $msg = ''
        $mn = $c.SelectSingleNode('failure/message'); if ($mn) { $msg = (($mn.InnerText -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1) ?? '').Trim() }
        $loc = ''
        $sn = $c.SelectSingleNode('failure/stack-trace'); if ($sn) { $loc = (($sn.InnerText -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1) ?? '').Trim() }
        [pscustomobject]@{ FullName = $c.GetAttribute('fullname'); Message = $msg; Location = $loc }
    }
    $num = { param($n) $a = $run.GetAttribute($n); if ($a) { [int]$a } else { 0 } }
    return [pscustomobject]@{
        Result = $run.GetAttribute('result'); Total = (& $num 'total'); Passed = (& $num 'passed'); Failed = (& $num 'failed')
        Skipped = (& $num 'skipped'); Inconclusive = (& $num 'inconclusive'); FailedCases = @($failed)
    }
}

# ---- Tracked-file drift (pure part covered by -SelfTest) -----------------------------------------------------------

function Get-GitTrackedChanges {
    # "git status --porcelain --untracked-files=no" lines under $Dir. Returns @() when git or the repository is absent.
    param([Parameter(Mandatory)][string]$Dir)
    $git = Get-Command git -ErrorAction SilentlyContinue
    if (-not $git) { return @() }
    $r = Invoke-QuestNative $git.Source @('-C', $Dir, 'status', '--porcelain', '--untracked-files=no', '--', '.')
    if ($r.ExitCode -ne 0) { return @() }
    return @($r.Output | Where-Object { $_.Trim() })
}

function Get-NewChanges {
    # Lines in $After that were not in $Before.
    param([string[]]$Before = @(), [string[]]$After = @())
    $b = [System.Collections.Generic.HashSet[string]]::new([string[]]$Before)
    return , @($After | Where-Object { -not $b.Contains($_) })
}

# ---- Editor discovery --------------------------------------------------------------------------------------------

function Get-DefaultLogPath {
    param($Cfg, [string]$Mode, [string]$Ext = 'log')
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
    return (Join-Path $Cfg.LogDirPath "unity-$Mode-$stamp.$Ext")
}

function Test-PathInside {
    param([string]$Path, [string]$Root)
    $r = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    return [IO.Path]::GetFullPath($Path).StartsWith($r, [StringComparison]::OrdinalIgnoreCase)
}

# ---- Self-test ------------------------------------------------------------------------------------------------------

function Invoke-UnityBuildSelfTest {
    $script:stFail = 0
    $check = {
        param([string]$Name, [bool]$Ok, [string]$Detail = '')
        if ($Ok) { Write-QuestResult PASS $Name $Detail } else { Write-QuestResult FAIL $Name $Detail; $script:stFail++ }
    }
    $td = Join-Path $PSScriptRoot 'testdata'
    $cfg = Read-QuestConfig (Join-Path $td 'quest-app.test.json')
    & $check 'config: loaded with defaults' ($cfg.package -eq 'com.example.app' -and $cfg.readyMarker -eq 'APP|ready' -and $cfg.startupErrorMarker -eq 'APP|startup|error=') "$($cfg.package)"
    & $check 'config: paths resolved against the file' ($cfg.ProjectDir -eq (Join-Path $td 'project'))
    $nf = $false; try { $null = Read-QuestConfig (Join-Path $td 'no-such.json') } catch { $nf = $true }
    & $check 'config: missing file throws' $nf
    $tmpCfg = Join-Path ([IO.Path]::GetTempPath()) "quest-selftest-$([guid]::NewGuid().ToString('N')).json"
    try {
        '{ "unityProjectDir": "x" }' | Set-Content -LiteralPath $tmpCfg
        $bad = $false; try { $null = Read-QuestConfig $tmpCfg } catch { $bad = $_.Exception.Message -like "*'package'*required*" }
        & $check 'config: required field enforced' $bad
    }
    finally { Remove-Item -LiteralPath $tmpCfg -Force -ErrorAction SilentlyContinue }

    $T = $cfg.logTag
    $licenceLog = @('Built from ''6000.3/staging'' branch', '[Licensing::Module] Error: Access token is unavailable; failed to update',
        'No valid Unity Editor license found. Please activate your license.', 'Exiting without the bug reporter.')
    $s = Get-UnityLogSummary $licenceLog $T
    & $check 'log: licence missing detected' $s.LicenceMissing
    & $check 'log: licence log has no compile errors' ($s.CompileErrors.Count -eq 0)

    $csLog = @('Assets/App/Platform/Foo.cs(12,5): error CS0103: The name ''x'' does not exist in the current context',
        'Assets/App/Platform/Foo.cs(12,5): error CS0103: The name ''x'' does not exist in the current context',
        'Assets/App/UI/Bar.cs(7,20): error CS0246: The type or namespace name ''Baz'' could not be found (are you missing a using directive?) [Assembly-CSharp]',
        'Assets/App/UI/Bar.cs(9,1): warning CS0168: The variable ''e'' is declared but never used',
        'Aborting batchmode due to failure:', 'Scripts have compiler errors.')
    $c = Get-UnityLogSummary $csLog $T
    & $check 'log: compile errors deduplicated' ($c.CompileErrors.Count -eq 2) "got $($c.CompileErrors.Count)"
    & $check 'log: compile error carries file:line' ($c.CompileErrors[0] -like 'Assets/App/Platform/Foo.cs:12: error CS0103*') $c.CompileErrors[0]
    & $check 'log: assembly suffix stripped' ($c.CompileErrors[1] -notlike '*Assembly-CSharp*')
    & $check 'log: warnings are not errors' (-not ($c.CompileErrors | Where-Object { $_ -like '*CS0168*' }))
    & $check 'log: abort recorded' ($c.Aborted.Count -eq 1)
    & $check 'log: compile errors, licence ok' (-not $c.LicenceMissing)
    $h = Get-UnityLogSummary @("x.cs(1,1): error CS1069: t Enable the built in package 'Animation' in the Package Manager window to fix this error.") $T
    & $check 'log: built-in package hint parsed' (($h.BuiltInPackageHints -join ',') -eq 'Animation')

    $okLog = @('APP|setup|ok', 'APP|build|result=Succeeded|errors=0|warnings=3|bytes=123456789', 'APP|build|ok|Builds/app.apk|applicationId=com.example.app|development=False',
        'Batchmode quit successfully invoked - shutting down!')
    $b = Get-UnityLogSummary $okLog $T
    & $check 'log: build success parsed' ($b.BuildOkPath -eq 'Builds/app.apk' -and $b.BuildResult.Result -eq 'Succeeded' -and $b.BuildResult.Bytes -eq 123456789 -and $b.CleanQuit -and $b.SetupOk)
    $f = Get-UnityLogSummary @('APP|build|FAILED BuildException: refusing BuildOptions.Development', 'APP|setup|FAILED SetupException: bad') $T
    & $check 'log: build/setup failure text parsed' ($f.BuildFailure -like 'BuildException: refusing*' -and $f.SetupFailure -eq 'SetupException: bad' -and $null -eq $f.BuildOkPath)
    $other = Get-UnityLogSummary @('OTHER|build|ok|Builds/x.apk', 'OTHER|setup|ok') $T
    & $check 'log: another tag is ignored' ($null -eq $other.BuildOkPath -and -not $other.SetupOk)
    $se = Get-UnityLogSummary @('Script error (MyApp): Start() can not take parameters.', 'Script error (MyApp): Start() can not take parameters.') $T
    & $check 'log: Unity script error detected once' ($se.ScriptErrors.Count -eq 1 -and $se.ScriptErrors[0] -like 'Script error (MyApp)*' -and $se.CompileErrors.Count -eq 0) "got $($se.ScriptErrors.Count)"
    $lk = Get-UnityLogSummary @('It looks like another Unity instance is running with this project open.') $T
    & $check 'log: project locked detected' $lk.ProjectLocked
    $lk2 = Get-UnityLogSummary @('Multiple Unity instances cannot open the same project.') $T
    & $check 'log: second lock phrase detected' $lk2.ProjectLocked
    $gl = Get-UnityLogSummary @('CommandInvokationFailure: Gradle build failed.', 'FAILURE: Build failed with an exception.', '* What went wrong:',
        "Execution failed for task ':launcher:mergeReleaseJavaResource'.", '> A failure occurred while executing com.android.build.gradle.internal.tasks.Workers', '', '* Try:', '> Run with --stacktrace option', 'Something else') $T
    & $check 'log: Gradle failure and What-went-wrong block captured' ($gl.GradleFailed -and $gl.GradleBlock.Count -eq 2 -and $gl.GradleBlock[0] -like "Execution failed for task*") "block=$($gl.GradleBlock -join ' | ')"
    $nf = Get-UnityLogSummary @('Il2CppBuilder: C:/x/il2cpp.exe failed with output:', 'error: bad') $T
    & $check 'log: native build step failure noted' ($nf.NativeStepFailures.Count -eq 1)
    & $check 'log: a clean log has no Gradle failure' (-not (Get-UnityLogSummary $okLog $T).GradleFailed)
    $e = Get-UnityLogSummary @() $T
    & $check 'log: empty log has no findings' (-not $e.LicenceMissing -and -not $e.CleanQuit -and $e.CompileErrors.Count -eq 0)

    $em = Get-EditModeSummary (Join-Path $td 'editmode-results.xml')
    & $check 'editmode: counts parsed' ($em.Total -eq 4 -and $em.Passed -eq 2 -and $em.Failed -eq 1 -and $em.Skipped -eq 1) "total=$($em.Total) passed=$($em.Passed) failed=$($em.Failed)"
    & $check 'editmode: failed case named with message and location' ($em.FailedCases.Count -eq 1 -and $em.FailedCases[0].FullName -eq 'App.Tests.MathTests.Divides' -and $em.FailedCases[0].Message -eq 'Expected: 2' -and $em.FailedCases[0].Location -like '*MathTests.cs:14')
    $nx = $false; try { $null = Get-EditModeSummary (Join-Path $td 'pins.md') } catch { $nx = $true }
    & $check 'editmode: a non-XML result file throws' $nx
    $nc = Get-NewChanges @(' M Assets/a.unity') @(' M Assets/a.unity', ' M Assets/b.asset')
    & $check 'drift: only new tracked changes reported' ($nc.Count -eq 1 -and $nc[0] -eq ' M Assets/b.asset')
    $nc0 = Get-NewChanges @() @()
    & $check 'drift: no change reports nothing' ($nc0.Count -eq 0)

    $ver = Get-QuestPinnedUnityVersion $cfg
    & $check 'pin read from the pins doc and ProjectVersion.txt' ($ver -eq '6000.3.30f1') $ver
    $mm = [pscustomobject]@{ PinsDocPath = (Join-Path $td 'pins.md'); ProjectDir = (Join-Path $td 'project'); pinsDocRowRegex = '^\|\s*Meta XR Core SDK\s*\|\s*(\d+\.\d+\.\d+f\d+)' }
    $mis = $false; try { $null = Get-QuestPinnedUnityVersion $mm } catch { $mis = $true }
    & $check 'pin: a row that does not match throws' $mis
    $mm2 = [pscustomobject]@{ PinsDocPath = $null; ProjectDir = (Join-Path $td 'project'); pinsDocRowRegex = '' }
    & $check 'pin: no pins doc falls back to ProjectVersion.txt' ((Get-QuestPinnedUnityVersion $mm2) -eq '6000.3.30f1')
    $lp = Get-DefaultLogPath $cfg 'compile'
    & $check 'default log path outside the repository' (-not (Test-PathInside $lp $cfg.RepoRoot)) 'under logDir'
    & $check 'path guard: inside detected' (Test-PathInside (Join-Path $cfg.RepoRoot 'x/y.log') $cfg.RepoRoot)

    # Manifest policy and aapt parsing, from the bundled synthetic manifests.
    $cases = Get-Content -LiteralPath (Join-Path $td 'manifests/expected.json') -Raw | ConvertFrom-Json
    foreach ($case in $cases) {
        $model = ConvertFrom-QuestManifestXml (Join-Path $td "manifests/$($case.file)")
        $allow = if ($case.PSObject.Properties['allow']) { @($case.allow) } else { @() }
        $ad = $case.PSObject.Properties['allowDebuggable'] -and [bool]$case.allowDebuggable
        $pkg = if ($case.PSObject.Properties['package']) { [string]$case.package } else { '' }
        $viol = Test-QuestManifestModel -Model $model -Config $cfg -AllowPermission $allow -AllowDebuggable:$ad -PackageName $pkg
        $exit = if ($viol.Count -gt 0) { 12 } else { 0 }
        $miss = @($case.mustMention | Where-Object { $m = $_; -not ($viol | Where-Object { $_ -like "*$m*" }) })
        & $check "manifest: $($case.file) -> $($case.exit)" ($exit -eq $case.exit -and $miss.Count -eq 0) "violations=$($viol.Count) missing=$($miss -join ',')"
    }
    $permLines = @("package: com.example.app", "uses-permission: name='com.oculus.permission.USE_SCENE'", "uses-permission: name='android.permission.BLUETOOTH_SCAN'")
    $tree = @('N: android=http://schemas.android.com/apk/res/android',
        '  E: manifest (line=2)',
        '    E: uses-permission (line=3)',
        '      A: http://schemas.android.com/apk/res/android:name(0x01010003)="android.permission.BLUETOOTH_SCAN" (Raw: "android.permission.BLUETOOTH_SCAN")',
        '      A: http://schemas.android.com/apk/res/android:usesPermissionFlags(0x01010625)=(type 0x11)0x1',
        '    E: uses-permission (line=4)',
        '      A: http://schemas.android.com/apk/res/android:name(0x01010003)="com.oculus.permission.USE_SCENE" (Raw: "com.oculus.permission.USE_SCENE")',
        '    E: application (line=5)',
        '      A: http://schemas.android.com/apk/res/android:allowBackup(0x01010280)=(type 0x12)0x0',
        '      A: http://schemas.android.com/apk/res/android:debuggable(0x0101000f)=(type 0x12)0xffffffff')
    $am = ConvertFrom-QuestAaptOutput -PermissionLines $permLines -XmlTreeLines $tree
    & $check 'aapt: package and permissions parsed' ($am.Package -eq 'com.example.app' -and $am.Permissions.Count -eq 2)
    & $check 'aapt: flags on one permission only' ($am.PermissionsWithFlags.Count -eq 1 -and $am.PermissionsWithFlags[0] -eq 'android.permission.BLUETOOTH_SCAN')
    & $check 'aapt: allowBackup false, debuggable true' ($am.AllowBackup -eq 'false' -and $am.Debuggable -eq 'true' -and $am.FragileUserData -eq 'absent')
    & $check 'startup error parsed from logcat' ((Get-QuestStartupError -LogLines @('I/APP ( 1): noise', '01-01 00:00:00 I Unity: APP|startup|error=no scene data ') -Marker $cfg.startupErrorMarker) -eq 'no scene data')
    & $check 'startup error absent -> null' ($null -eq (Get-QuestStartupError -LogLines @('x') -Marker $cfg.startupErrorMarker))

    # Dex scan on a synthetic zip.
    $zp = Join-Path ([IO.Path]::GetTempPath()) "quest-selftest-$([guid]::NewGuid().ToString('N')).apk"
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [System.IO.Compression.ZipFile]::Open($zp, 'Create')
        try {
            $en = $z.CreateEntry('classes.dex'); $w = $en.Open()
            $bytes = [Text.Encoding]::Latin1.GetBytes('xxLcom/google/firebase/Foo;xx com.mixpanel.reflective yy'); $w.Write($bytes, 0, $bytes.Length); $w.Dispose()
        }
        finally { $z.Dispose() }
        $dx = Find-QuestDexMarkersInApk -ApkPath $zp -Markers $cfg.forbiddenDexMarkers
        & $check 'dex: slash-form marker found, dotted form ignored' ($dx.DexCount -eq 1 -and $dx.Hits.Count -eq 1 -and $dx.Hits[0] -eq 'classes.dex: com/google/firebase') ($dx.Hits -join ';')
    }
    finally { Remove-Item -LiteralPath $zp -Force -ErrorAction SilentlyContinue }

    if ($script:stFail -gt 0) { Exit-Quest 'CheckFailed' "$($script:stFail) self-test case(s) failed" }
    Write-QuestResult PASS 'self-test' 'all cases matched'
    exit 0
}

if ($SelfTest) { Invoke-UnityBuildSelfTest }

# ---- Real run -------------------------------------------------------------------------------------------------------------

$modes = @($Compile, $Setup, $Build, $EditMode) | Where-Object { $_ }
if (@($modes).Count -ne 1) { Exit-Quest 'CheckFailed' 'usage: pass exactly one of -Compile, -Setup, -Build (optionally -Dev), -EditMode (optionally -TestFilter), -SelfTest' }
if ($Dev -and -not $Build) { Exit-Quest 'CheckFailed' '-Dev applies to -Build only' }
if ($TestFilter -and -not $EditMode) { Exit-Quest 'CheckFailed' '-TestFilter applies to -EditMode only' }
$mode = if ($Compile) { 'compile' } elseif ($Setup) { 'setup' } elseif ($EditMode) { 'editmode' } elseif ($Dev) { 'build-dev' } else { 'build' }

try { $cfg = Read-QuestConfig $Config } catch { Exit-Quest 'CheckFailed' $_.Exception.Message }
$ProjectDir = $cfg.ProjectDir
$RepoRoot = $cfg.RepoRoot
Write-QuestResult INFO 'config' $cfg.ConfigPath

$method = $null
if ($Setup) { $method = $cfg.setupMethod; if (-not $method) { Exit-Quest 'CheckFailed' 'config has no setupMethod' } }
if ($Build) {
    $method = if ($Dev) { $cfg.buildDevMethod } else { $cfg.buildMethod }
    if (-not $method) { Exit-Quest 'CheckFailed' $(if ($Dev) { 'config has no buildDevMethod' } else { 'config has no buildMethod' }) }
}

if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir 'Assets') -PathType Container)) { Exit-Quest 'ToolsMissing' "Unity project not found at $ProjectDir" }
try { $version = Get-QuestPinnedUnityVersion $cfg } catch { Exit-Quest 'CheckFailed' "cannot determine the pinned Unity version: $($_.Exception.Message)" }
if (-not $UnityExe) { $root = Find-QuestUnityEditorRoot -Version $version; if ($root) { $UnityExe = Join-Path $root 'Unity.exe' } }
if (-not $UnityExe -or -not (Test-Path -LiteralPath $UnityExe -PathType Leaf)) {
    Exit-Quest 'ToolsMissing' "Unity $version not found under the Unity Hub install paths. The owner installs it in Unity Hub (with Android Build Support, OpenJDK, SDK & NDK Tools)."
}
if (-not $LogFile) { $LogFile = Get-DefaultLogPath $cfg $mode }
$LogFile = [IO.Path]::GetFullPath($LogFile)
if (Test-PathInside $LogFile $RepoRoot) { Exit-Quest 'CheckFailed' "the Editor log must be outside the repository (it can hold private paths and data): $LogFile" }
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $LogFile) | Out-Null
if (Test-Path -LiteralPath $LogFile) { Remove-Item -LiteralPath $LogFile -Force }

# No licence-related arguments are ever passed: this script never activates or returns a licence.
$argList = @('-batchmode', '-nographics', '-projectPath', "`"$ProjectDir`"", '-logFile', "`"$LogFile`"")
$resultsFile = $null
if ($EditMode) {
    # -runTests quits the editor itself; adding -quit would end it before the tests run.
    $resultsFile = [IO.Path]::GetFullPath((Get-DefaultLogPath $cfg 'editmode' 'xml'))
    if (Test-Path -LiteralPath $resultsFile) { Remove-Item -LiteralPath $resultsFile -Force }
    $argList += @('-runTests', '-testPlatform', 'EditMode', '-testResults', "`"$resultsFile`"")
    if ($TestFilter) { $argList += @('-testFilter', "`"$TestFilter`"") }
}
else { $argList = @('-quit') + $argList }
if ($method) { $argList += @('-executeMethod', $method) }
Write-QuestResult INFO 'unity' "$UnityExe (pin $version), mode=$mode"
Write-QuestResult INFO 'editor log' $LogFile

$before = @(Get-GitTrackedChanges $ProjectDir)
$proc = Start-Process -FilePath $UnityExe -ArgumentList ($argList -join ' ') -PassThru -WindowStyle Hidden
if (-not $proc.WaitForExit($TimeoutMinutes * 60 * 1000)) {
    try { $proc.Kill($true) } catch { Write-QuestResult WARN 'kill' $_.Exception.Message }
    Exit-Quest 'BuildFailed' "Unity did not finish within $TimeoutMinutes minute(s); killed. Log: $LogFile"
}
$unityExit = $proc.ExitCode
$drift = Get-NewChanges $before @(Get-GitTrackedChanges $ProjectDir)
if ($drift.Count -gt 0) {
    foreach ($d in $drift) { Write-QuestResult WARN 'tracked file changed by the run' $d.Trim() }
    Write-QuestResult INFO 'revert' 'This script reverts nothing. Review the list; a batch run often dirties scenes and generated assets. Restore the ones you did not mean to change.'
}

if (-not (Test-Path -LiteralPath $LogFile -PathType Leaf)) { Exit-Quest 'BuildFailed' "Unity exited with $unityExit and wrote no Editor log at $LogFile" }
$lines = @(Get-Content -LiteralPath $LogFile)
$sum = Get-UnityLogSummary $lines $cfg.logTag
Write-QuestResult INFO 'unity exit code' "$unityExit ($($lines.Count) log lines)"

if ($sum.LicenceMissing) {
    Write-QuestResult BLOCKED 'Unity licence' 'No valid Unity Editor license. Owner: open Unity Hub, sign in, and activate a licence you are eligible for, then re-run. Agents never activate a licence.'
    Exit-Quest 'ToolsMissing' "BLOCKED: Unity licence not activated (log: $LogFile)"
}
if ($sum.ProjectLocked) { Exit-Quest 'BuildFailed' 'another Unity instance has this project open; close it (batch mode cannot share the project)' }
if ($sum.GradleFailed -or $sum.NativeStepFailures.Count -gt 0) {
    foreach ($g in $sum.GradleBlock) { Write-QuestResult FAIL 'gradle' $g }
    foreach ($g in ($sum.NativeStepFailures | Select-Object -First 5)) { Write-QuestResult FAIL 'native build step' $g }
    if ($sum.GradleFailed -and $sum.GradleBlock.Count -eq 0) { Write-QuestResult INFO 'gradle' "Gradle failed but no 'What went wrong' block was logged; read the end of $LogFile" }
    Exit-Quest 'BuildFailed' "the Android Gradle or native build step failed (full log: $LogFile)"
}
if ($sum.CompileErrors.Count -gt 0) {
    $maxShow = 25
    foreach ($e in ($sum.CompileErrors | Select-Object -First $maxShow)) { Write-QuestResult FAIL 'compile' $(if ($e.Length -gt 300) { $e.Substring(0, 300) + '...' } else { $e }) }
    if ($sum.CompileErrors.Count -gt $maxShow) { Write-QuestResult FAIL 'compile' "... and $($sum.CompileErrors.Count - $maxShow) more distinct error(s); see the log" }
    $byCode = $sum.CompileErrors | ForEach-Object { if ($_ -match ' error (CS\d+):') { $Matches[1] } } | Group-Object | Sort-Object Count -Descending
    Write-QuestResult INFO 'error codes' (($byCode | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', ')
    if ($sum.BuiltInPackageHints.Count -gt 0) { Write-QuestResult INFO 'hint' ("Unity says to enable these built-in packages in Packages/manifest.json (com.unity.modules.*): " + ($sum.BuiltInPackageHints -join ', ')) }
    Exit-Quest 'BuildFailed' "$($sum.CompileErrors.Count) distinct compiler error(s) (full log: $LogFile)"
}
if ($sum.ScriptErrors.Count -gt 0) {
    foreach ($e in $sum.ScriptErrors) { Write-QuestResult FAIL 'script' $e }
    Exit-Quest 'BuildFailed' "$($sum.ScriptErrors.Count) Unity script error(s): the code compiles but Unity rejects it (full log: $LogFile)"
}
foreach ($a in $sum.Aborted) { Write-QuestResult FAIL 'unity' $a }

if ($EditMode) {
    # Test failures are reported from the XML, before the generic exit-code check: Unity exits 2 for failed tests and 3 for a run error.
    if (-not (Test-Path -LiteralPath $resultsFile -PathType Leaf)) { Exit-Quest 'BuildFailed' "no EditMode result file at $resultsFile (Unity exit $unityExit; log: $LogFile)" }
    try { $em = Get-EditModeSummary $resultsFile } catch { Exit-Quest 'BuildFailed' $_.Exception.Message }
    Write-QuestResult INFO 'editmode results' "total=$($em.Total) passed=$($em.Passed) failed=$($em.Failed) skipped=$($em.Skipped) inconclusive=$($em.Inconclusive) (xml: $resultsFile)"
    foreach ($fc in ($em.FailedCases | Select-Object -First 25)) { Write-QuestResult FAIL $fc.FullName "$($fc.Message) @ $($fc.Location)" }
    if ($em.Failed -gt 0) { Exit-Quest 'TestsFailed' "$($em.Failed) EditMode test(s) failed" }
    if ($em.Total -eq 0) { Exit-Quest 'BuildFailed' "no EditMode tests ran (filter '$TestFilter'; is there an EditMode test assembly?)" }
    if ($unityExit -ne 0) { Exit-Quest 'BuildFailed' "tests passed but Unity exited with code $unityExit (log: $LogFile)" }
    Exit-Quest 'Ok' "$($em.Passed) EditMode test(s) passed"
}

if ($sum.SetupFailure) { Exit-Quest 'BuildFailed' "setup failed: $($sum.SetupFailure)" }
if ($sum.BuildFailure) { Exit-Quest 'BuildFailed' "build method failed: $($sum.BuildFailure)" }
if ($unityExit -ne 0) { Exit-Quest 'BuildFailed' "Unity exited with code $unityExit (log: $LogFile)" }

if ($Compile) {
    if (-not $sum.CleanQuit) { Exit-Quest 'BuildFailed' "no 'Batchmode quit successfully' line in the log: compile not confirmed (log: $LogFile)" }
    Exit-Quest 'Ok' 'project compiled with no compiler errors'
}
if ($Setup) {
    if (-not $sum.SetupOk) { Exit-Quest 'BuildFailed' "no '$($cfg.logTag)|setup|ok' line in the log: setup not confirmed (log: $LogFile)" }
    Exit-Quest 'Ok' "$method completed"
}
# Build: verify the artifact, not just the exit code.
if (-not $sum.BuildOkPath) { Exit-Quest 'BuildFailed' "no '$($cfg.logTag)|build|ok' line in the log (log: $LogFile)" }
$apk = if ([IO.Path]::IsPathRooted($sum.BuildOkPath)) { $sum.BuildOkPath } else { Join-Path $ProjectDir $sum.BuildOkPath }
if (-not (Test-Path -LiteralPath $apk -PathType Leaf)) { Exit-Quest 'BuildFailed' "log reports success but the APK does not exist: $apk" }
$fi = Get-Item -LiteralPath $apk
if ($fi.Length -le 0) { Exit-Quest 'BuildFailed' "APK is empty: $apk" }
if ($sum.BuildResult) { Write-QuestResult INFO 'build result' "$($sum.BuildResult.Result), errors=$($sum.BuildResult.Errors), warnings=$($sum.BuildResult.Warnings)" }
Write-QuestResult PASS 'apk' ("{0} ({1:N1} MiB)" -f $apk, ($fi.Length / 1MB))
if (-not $Dev) {
    # Verify the artifact, so a data-holding APK with a forbidden permission or SDK never leaves the build step.
    $aapt2 = Find-QuestTool 'aapt2'
    if (-not $aapt2) { Exit-Quest 'ToolsMissing' 'aapt2 not found (Android SDK build-tools); cannot check the APK manifest' }
    $pd = Invoke-QuestNative $aapt2 @('dump', 'permissions', $apk)
    $xt = Invoke-QuestNative $aapt2 @('dump', 'xmltree', '--file', 'AndroidManifest.xml', $apk)
    if ($pd.ExitCode -ne 0 -or $xt.ExitCode -ne 0) { Exit-Quest 'ManifestPermission' "aapt2 could not read the manifest of $apk" }
    try { $model = ConvertFrom-QuestAaptOutput -PermissionLines $pd.Output -XmlTreeLines $xt.Output }
    catch { Exit-Quest 'ManifestPermission' "cannot interpret the manifest of ${apk}: $($_.Exception.Message)" }
    if (Test-QuestPolicyEmpty $cfg) { Write-QuestResult WARN 'manifest policy' 'no required/forbidden permission policy configured in quest-app.json: only allowBackup and debuggable are checked' }
    $viol = Test-QuestManifestModel -Model $model -Config $cfg -PackageName $model.Package
    if ($model.Package -ne $cfg.package) { $viol += "APK package '$($model.Package)' is not the configured package '$($cfg.package)'" }
    if ($viol.Count -gt 0) {
        foreach ($v in $viol) { Write-QuestResult FAIL 'manifest' $v }
        Exit-Quest 'ManifestPermission' "$($viol.Count) manifest violation(s) in the data-holding APK $apk"
    }
    Write-QuestResult PASS 'manifest' ("{0}: {1} permission(s), debuggable={2}" -f $model.Package, $model.Permissions.Count, $model.Debuggable)
    if ($cfg.forbiddenDexMarkers.Count -gt 0) {
        try { $dex = Find-QuestDexMarkersInApk -ApkPath $apk -Markers $cfg.forbiddenDexMarkers }
        catch { Exit-Quest 'ForbiddenApi' "cannot scan $apk for forbidden markers: $($_.Exception.Message)" }
        if ($dex.Hits.Count -gt 0) {
            foreach ($h in $dex.Hits) { Write-QuestResult FAIL 'forbidden API' $h }
            Exit-Quest 'ForbiddenApi' "$($dex.Hits.Count) forbidden SDK marker(s) in $apk"
        }
        Write-QuestResult PASS 'dex scan' "$($dex.DexCount) dex file(s), no forbidden markers"
    }
}
Write-QuestResult INFO 'next' "pwsh scripts/install-and-launch.ps1 -ApkPath `"$apk`"$(if ($Dev) { ' -AllowDebuggable -AllowDexMarker <each forbidden dex marker the dev build carries> -AllowPermission <each injected permission> (desk-only dev build; this build ran no manifest or dex gate, the install step runs it)' })"
Exit-Quest 'Ok' 'APK built'
