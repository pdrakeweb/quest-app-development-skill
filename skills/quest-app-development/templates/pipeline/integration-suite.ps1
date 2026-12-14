#Requires -Version 7.4
<#
.SYNOPSIS
  Change-aware integration suite: runs only the checks the changed files can affect (templates/pipeline/README.md).
.DESCRIPTION
  -Base/-Head   The range to judge (changed files = git diff --name-only Base...Head). Default: Head~1 .. Head.
  -Paths        Judge these paths instead of a range (plan-only use). Comma-separated: -Paths a,b (under `pwsh -File` that arrives as one
                string and is split here). Space-separated `-Paths a b` is NOT supported.
  -PlanOnly     Write and print the plan; run nothing.
  -All          Run every check.
  -SelfTest     Check the path rules, the pipeline.json keys and the Test-Git helper. Needs git only.
  Writes PLAN.txt, RELEASE.txt (apk: yes|no) and RESULT.txt with one log per step to -OutDir
  (default: run_log_dir from pipeline.json + a UTC stamp; outside the repository because Unity logs hold local paths).
  Exit codes: 0 passed, 1 the change failed a check, 2 infrastructure (missing tool, Unity licence, project open elsewhere, a bad -Base/-Head, a
  configured command that itself exits 2): retry, not the branch's fault. A run whose checks were partly SKIPped still exits 0 and says
  "PASSED (n skipped: ...)": report the skipped checks to the owner. Idscan REVIEW lines are copied into RESULT.txt (full output: idscan.log).

  PROJECT RULES live in the block marked "EDIT THIS BLOCK" below; shell commands for the checks live in pipeline.json ("commands").
  Check ids: idscan pipeline scripts guard host shadow unity apk
    idscan    tools/pipeline/idscan.py over the ADDED lines of the range (python via uv or py)
    pipeline  this suite's own -SelfTest
    scripts   the Quest scripts' -SelfTest runs (unity-build, install-and-launch, adb-wifi, quest-preflight, quest-pull) from <quest_scripts_dir>;
              INFRA when none is found there (copy the skill's scripts/ folder to quest_scripts_dir first)
    guard     commands.guard: your content guard over the changed files ({paths} is replaced by the quoted file list)
    host      commands.host: host-side tests that are not Unity (a companion app, a schema validator)
    shadow    commands.shadow: the plain dotnet test project that compiles the Unity-free code ({art} is replaced by an artifacts folder)
    unity     <quest_scripts_dir>/unity-build.ps1 -Compile, then -EditMode
    apk       <quest_scripts_dir>/unity-build.ps1 -Build (manifest and dex checks run inside it)
  A check whose command is null in pipeline.json is reported SKIP, never PASS.
#>
[CmdletBinding()]
param(
    [string]$Base,
    [string]$Head = 'HEAD',
    [string[]]$Paths,
    [switch]$PlanOnly,
    [switch]$All,
    [switch]$SelfTest,
    [string]$OutDir
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Pipeline.psm1') -Force
# `pwsh -File ... -Paths a,b` delivers one string "a,b": split it so no path is dropped (an under-planned run is the unsafe direction).
$Paths = @($Paths | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

# ==== EDIT THIS BLOCK: the suite's path rules for your repository =====================================================
# Ordered, first match wins. A path no rule knows runs EVERYTHING (fail closed), so a new folder is never silently unchecked.
# 'ALL' as a check means every check. Regexes are matched against repo-relative paths with forward slashes.
$script:AllChecks = @('idscan', 'pipeline', 'scripts', 'guard', 'host', 'shadow', 'unity', 'apk')
$script:Rules = @(
    @{ Re = '^tools/pipeline/';                                   Checks = @('pipeline');                    Why = 'pipeline tooling' }
    @{ Re = '^tools/quest/';                                      Checks = @('scripts');                     Why = 'Quest build and device scripts' }   # TODO: your quest_scripts_dir
    @{ Re = '^unity/Shadow/';                                     Checks = @('shadow');                      Why = 'shadow tests' }                     # TODO: your shadow test project
    @{ Re = '^unity/Assets/.+/Tests/';                            Checks = @('shadow', 'unity');             Why = 'Unity EditMode tests' }
    @{ Re = '^unity/(Assets|Packages|ProjectSettings)/';          Checks = @('shadow', 'unity', 'apk');      Why = 'headset app' }
    @{ Re = '^unity/[^/]+\.md$';                                  Checks = @();                              Why = 'docs' }
    @{ Re = '^docs/VERSIONS\.md$';                                Checks = @('ALL');                         Why = 'version pins (Unity and the tools read them)' }  # TODO: your pins document
    @{ Re = '^(docs/|\.github/|[^/]+\.md$|LICENSE$|NOTICE$)';     Checks = @();                              Why = 'docs' }
    @{ Re = '^(companion|tests|schema)/';                         Checks = @('host');                        Why = 'host-side code and its tests' }      # TODO: or delete the rule
    @{ Re = '^(\.gitignore|\.gitattributes)$';                    Checks = @('host');                        Why = 'repository hygiene' }
    @{ Re = '^\.claude/commands/';                                Checks = @();                              Why = 'runbook' }
)
# Cases the self-test checks: { P = paths; Want = checks }. Add one per rule you add; a rule never seen to fail is not tested.
$script:SelfTestCases = @(
    @{ P = @('docs/UX.md');                         Want = @('idscan') }
    @{ P = @('README.md');                          Want = @('idscan') }
    @{ P = @('unity/Assets/App/Domain/Csv.cs');     Want = @('idscan', 'shadow', 'unity', 'apk') }
    @{ P = @('unity/Assets/App/Tests/CsvTests.cs'); Want = @('idscan', 'shadow', 'unity') }
    @{ P = @('unity/Shadow/CsvTests.cs');           Want = @('idscan', 'shadow') }
    @{ P = @('tools/quest/install-and-launch.ps1'); Want = @('idscan', 'scripts') }
    @{ P = @('tools/pipeline/work.ps1');            Want = @('idscan', 'pipeline') }
    @{ P = @('docs/VERSIONS.md');                   Want = $script:AllChecks }
    @{ P = @('some/new/place.txt');                 Want = $script:AllChecks }
    @{ P = @();                                     Want = @('idscan') }
)
# ======================================================================================================================

function Get-SuitePlan {
    param([string[]]$ChangedPaths, [switch]$Everything)
    $set = [System.Collections.Generic.List[string]]::new()
    $why = [System.Collections.Generic.List[string]]::new()
    $add = { param($c) if (-not $set.Contains($c)) { $set.Add($c) } }
    & $add 'idscan'
    if ($Everything) { foreach ($c in $script:AllChecks) { & $add $c }; $why.Add('ALL: requested') }
    foreach ($p in @($ChangedPaths | Where-Object { $_ })) {
        $hit = $null
        foreach ($r in $script:Rules) { if ($p -match $r.Re) { $hit = $r; break } }
        if (-not $hit) { foreach ($c in $script:AllChecks) { & $add $c }; $why.Add("ALL: no rule knows $p"); continue }
        if ($hit.Checks -contains 'ALL') { foreach ($c in $script:AllChecks) { & $add $c }; $why.Add("ALL: $p ($($hit.Why))"); continue }
        foreach ($c in $hit.Checks) { & $add $c }
        $why.Add("$p -> $(if ($hit.Checks.Count) { $hit.Checks -join ',' } else { 'nothing' }) ($($hit.Why))")
    }
    $ordered = @($script:AllChecks | Where-Object { $set.Contains($_) })
    [pscustomobject]@{ Checks = $ordered; Why = @($why); Apk = ($ordered -contains 'apk') }
}

if ($SelfTest) {
    $fail = 0
    foreach ($c in $script:SelfTestCases) {
        $got = @((Get-SuitePlan -ChangedPaths $c.P).Checks)
        $ok = (@(Compare-Object @($got | Sort-Object) @($c.Want | Sort-Object)).Count -eq 0)
        if (-not $ok) { $fail++ }
        Write-Host ("{0} {1} -> {2}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), ($c.P -join ','), ($got -join ','))
    }
    if (-not (Get-SuitePlan -ChangedPaths @('unity/Assets/App/UI/Panel.cs')).Apk) { $fail++; Write-Host 'FAIL apk flag for a headset-app change' } else { Write-Host 'PASS apk flag' }
    if ((Get-SuitePlan -ChangedPaths @('docs/UX.md')).Apk) { $fail++; Write-Host 'FAIL apk flag for docs' } else { Write-Host 'PASS no apk for docs' }

    # Test-Git must return a [bool] even when git prints nothing (PowerShell turns an empty array returned from a function into $null).
    $t = Test-Git @('--version'); $f = Test-Git @('rev-parse', '--verify', '--quiet', 'refs/does/not/exist')
    if (($t -is [bool]) -and $t -and ($f -is [bool]) -and -not $f) { Write-Host 'PASS Test-Git returns true and false as booleans' } else { $fail++; Write-Host "FAIL Test-Git: got '$t' and '$f'" }

    # pipeline.json next to this script must parse and carry the keys the scripts read.
    $cfgPath = Join-Path $PSScriptRoot 'pipeline.json'
    try {
        $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $missing = @('trunk', 'queue_ref_prefix', 'state_dir', 'unity_dir', 'quest_scripts_dir', 'run_log_dir', 'commands', 'coordinator_owned', 'shared_minimal') |
            Where-Object { -not $cfg.PSObject.Properties[$_] }
        if (@($missing).Count -gt 0) { $fail++; Write-Host "FAIL pipeline.json lacks: $(@($missing) -join ', ')" } else { Write-Host 'PASS pipeline.json keys' }
        if (-not $cfg.queue_ref_prefix.EndsWith('/')) { $fail++; Write-Host 'FAIL queue_ref_prefix must end with /' }
    } catch { $fail++; Write-Host "FAIL pipeline.json: $($_.Exception.Message)" }

    # Test-PathMatch: a prefix entry ends with '/', anything else is exact.
    $m1 = Test-PathMatch 'unity/ProjectSettings/x.asset' @('unity/ProjectSettings/'); $m2 = Test-PathMatch 'unity/ProjectSettings.bak' @('unity/ProjectSettings/')
    if ($m1 -and -not $m2) { Write-Host 'PASS Test-PathMatch' } else { $fail++; Write-Host 'FAIL Test-PathMatch' }

    # Timestamps written by work.ps1 must survive ConvertFrom-Json in ANY time zone (a [DateTime]::Parse round trip shifts them by the zone offset).
    $now = [DateTime]::UtcNow
    $back = (@{ started_utc = $now.ToString('o') } | ConvertTo-Json | ConvertFrom-Json).started_utc
    $viaDate = ConvertTo-UtcDateTime $back
    $viaText = ConvertTo-UtcDateTime $now.ToString('o')
    if ([math]::Abs(($viaDate - $now).TotalSeconds) -lt 1 -and [math]::Abs(($viaText - $now).TotalSeconds) -lt 1) { Write-Host 'PASS ConvertTo-UtcDateTime round trip' } else { $fail++; Write-Host "FAIL ConvertTo-UtcDateTime: $viaDate / $viaText vs $now" }

    if ($fail -gt 0) { Write-Host "$fail self-test case(s) failed"; exit 1 }
    Write-Host 'self-test ok'; exit 0
}

try { $ctx = Get-PipelineContext } catch { Write-Host "ERROR: $($_.Exception.Message)"; exit 2 }
$cfg = $ctx.Config
$repo = $ctx.Top
if (-not $OutDir) {
    $OutDir = Join-Path ([Environment]::ExpandEnvironmentVariables([string]$cfg.run_log_dir)) ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'))
}
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

if ($Paths) { $changed = @($Paths) }
else {
    if (-not $Base) { $Base = "$Head~1" }
    try { $changed = @(Get-ChangedPaths -Base $Base -Head $Head -Dir $repo) }
    catch {
        # A bad range is the coordinator's mistake (typo, a one-commit repository with no parent), never the branch's: infrastructure, exit 2.
        Write-Host "ERROR: cannot diff ${Base}...${Head}: $($_.Exception.Message). Pass -Base <commit> (a repository with a single commit has no $Head~1)."
        exit 2
    }
}
$plan = Get-SuitePlan -ChangedPaths $changed -Everything:$All
$planText = @("range: $(if ($Paths) { '(paths)' } else { "$Base...$Head" })", "changed: $($changed.Count) file(s)", "checks: $($plan.Checks -join ' ')", 'why:') + @($plan.Why | ForEach-Object { "  $_" })
Set-Content -LiteralPath (Join-Path $OutDir 'PLAN.txt') -Value $planText -Encoding utf8
Set-Content -LiteralPath (Join-Path $OutDir 'RELEASE.txt') -Value ("apk: {0}" -f $(if ($plan.Apk) { 'yes' } else { 'no' })) -Encoding utf8
$planText | ForEach-Object { Write-Host $_ }
Write-Host "out: $OutDir"
if ($PlanOnly) { exit 0 }

# ---- Running ---------------------------------------------------------------------------------------------------
$results = [System.Collections.Generic.List[object]]::new()
function Add-Result([string]$Check, [string]$Outcome, [string]$Detail) {
    $results.Add([pscustomobject]@{ Check = $Check; Outcome = $Outcome; Detail = $Detail })
    Write-Host ("{0,-6} {1,-9} {2}" -f $Outcome, $Check, $Detail)
}
function Invoke-Step([string]$Name, [scriptblock]$Body) {
    # Runs native commands in $Body, logs output to <OutDir>/<Name>.log, returns the last exit code.
    $log = Join-Path $OutDir "$Name.log"
    $global:LASTEXITCODE = 0
    Push-Location $repo
    try { & $Body *>&1 | Out-File -LiteralPath $log -Encoding utf8; $code = $LASTEXITCODE } finally { Pop-Location }
    return [int]$code
}
function Get-Tail([string]$Name, [int]$N = 15) { (Get-Content -LiteralPath (Join-Path $OutDir "$Name.log") -Tail $N -ErrorAction SilentlyContinue) -join ' | ' }
function Get-Command-Line([string]$Key) {
    # The configured shell command for a check, or $null.
    $cmds = $cfg.commands
    if (-not $cmds -or -not $cmds.PSObject.Properties[$Key]) { return $null }
    $v = $cmds.$Key
    if ([string]::IsNullOrWhiteSpace([string]$v)) { return $null }
    return [string]$v
}
function Test-CommandAvailable([string]$CommandLine) {
    $first = ($CommandLine.Trim() -split '\s+')[0]
    return [bool](Get-Command $first -ErrorAction SilentlyContinue)
}
function Invoke-Configured([string]$Check, [string]$CommandLine, [string]$PassDetail) {
    if (-not (Test-CommandAvailable $CommandLine)) { Add-Result $Check INFRA "tool not found: $(($CommandLine.Trim() -split '\s+')[0])"; return }
    $c = Invoke-Step $Check { pwsh -NoProfile -Command $CommandLine }
    if ($c -eq 0) { Add-Result $Check PASS $PassDetail } elseif ($c -eq 2) { Add-Result $Check INFRA "exit 2 (infrastructure by convention): $(Get-Tail $Check)" } else { Add-Result $Check FAIL (Get-Tail $Check) }
}
function Test-LockMessage([string]$Text) { return ($Text -match '(?i)another Unity instance|has the project open|project open') }

$scriptsDir = Join-Path $repo ([string]$cfg.quest_scripts_dir)
$unityBuild = Join-Path $scriptsDir 'unity-build.ps1'
$existing = @($changed | Where-Object { Test-Path -LiteralPath (Join-Path $repo $_) -PathType Leaf })
$unityFailed = $false
foreach ($check in $plan.Checks) {
    switch ($check) {
        'idscan' {
            if ($Paths) { Add-Result $check SKIP 'no range (-Paths)'; break }
            $py = if (Get-Command uv -ErrorAction SilentlyContinue) { 'uv run python' } elseif (Get-Command py -ErrorAction SilentlyContinue) { 'py' } elseif (Get-Command python -ErrorAction SilentlyContinue) { 'python' } else { $null }
            if (-not $py) { Add-Result $check INFRA 'no python (uv, py or python) found'; break }
            $c = Invoke-Step 'idscan' { Invoke-Expression "$py tools/pipeline/idscan.py --base $Base --head $Head" }
            $rev = @(Get-Content -LiteralPath (Join-Path $OutDir 'idscan.log') -ErrorAction SilentlyContinue | Where-Object { $_ -like 'REVIEW *' })
            if ($c -eq 0) { Add-Result $check PASS ((Get-Tail 'idscan' 1) + $(if ($rev.Count -gt 0) { " | $($rev -join ' | ')" } else { '' })) } elseif ($c -eq 2) { Add-Result $check INFRA (Get-Tail 'idscan') } else { Add-Result $check FAIL (Get-Tail 'idscan') }
        }
        'pipeline' {
            $c = Invoke-Step 'pipeline' { pwsh -NoProfile -File tools/pipeline/integration-suite.ps1 -SelfTest }
            if ($c -eq 0) { Add-Result $check PASS 'suite self-test' } else { Add-Result $check FAIL (Get-Tail 'pipeline') }
        }
        'scripts' {
            $scriptNames = @('unity-build', 'install-and-launch', 'adb-wifi', 'quest-preflight', 'quest-pull')
            $present = @($scriptNames | Where-Object { Test-Path -LiteralPath (Join-Path $scriptsDir "$_.ps1") })
            if ($present.Count -eq 0) { Add-Result $check INFRA "no Quest script found under $($cfg.quest_scripts_dir) (copy the skill's scripts/ folder there)"; break }
            $c = Invoke-Step 'scripts' {
                foreach ($s in $present) {
                    pwsh -NoProfile -File (Join-Path $scriptsDir "$s.ps1") -SelfTest
                    if ($LASTEXITCODE -ne 0) { return }
                }
            }
            $absent = @($scriptNames | Where-Object { $present -notcontains $_ })
            if ($c -eq 0) { Add-Result $check PASS "-SelfTest ran for $($present.Count) of $($scriptNames.Count) scripts$(if ($absent.Count -gt 0) { '; not present: ' + ($absent -join ', ') })" } elseif ($c -eq 10) { Add-Result $check INFRA (Get-Tail 'scripts') } else { Add-Result $check FAIL (Get-Tail 'scripts') }
        }
        'guard' {
            $cmd = Get-Command-Line 'guard'
            if (-not $cmd) { Add-Result $check SKIP 'commands.guard not configured'; break }
            if ($existing.Count -eq 0) { Add-Result $check PASS 'no files to scan'; break }
            $quoted = ($existing | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }) -join ' '
            Invoke-Configured $check ($cmd -replace '\{paths\}', $quoted) "$($existing.Count) file(s)"
        }
        'host' {
            $cmd = Get-Command-Line 'host'
            if (-not $cmd) { Add-Result $check SKIP 'commands.host not configured'; break }
            Invoke-Configured $check $cmd (Get-Tail $check 1)
        }
        'shadow' {
            $cmd = Get-Command-Line 'shadow'
            if (-not $cmd) { Add-Result $check SKIP 'commands.shadow not configured'; break }
            $art = (Join-Path $OutDir 'shadow-art') -replace '\\', '/'
            Invoke-Configured $check ($cmd -replace '\{art\}', $art) 'shadow tests'
        }
        'unity' {
            if (-not (Test-Path -LiteralPath $unityBuild)) { Add-Result 'unity' INFRA "unity-build.ps1 not found under $($cfg.quest_scripts_dir)"; $unityFailed = $true; break }
            $c = Invoke-Step 'unity-compile' { pwsh -NoProfile -File $unityBuild -Compile -LogFile (Join-Path $OutDir 'unity-compile-editor.log') }
            $t = Get-Tail 'unity-compile' 4
            if ($c -eq 10 -or ($c -eq 11 -and (Test-LockMessage $t))) { Add-Result 'unity' INFRA $t; $unityFailed = $true; break }
            if ($c -ne 0) { Add-Result 'unity' FAIL "compile: $t"; $unityFailed = $true; break }
            $c = Invoke-Step 'unity-editmode' { pwsh -NoProfile -File $unityBuild -EditMode -LogFile (Join-Path $OutDir 'unity-editmode-editor.log') }
            $t = Get-Tail 'unity-editmode' 4
            if ($c -eq 0) { Add-Result 'unity' PASS "compile ok; EditMode: $t" }
            elseif ($c -eq 10 -or ($c -eq 11 -and (Test-LockMessage $t))) { Add-Result 'unity' INFRA "EditMode: $t"; $unityFailed = $true }
            else { Add-Result 'unity' FAIL "EditMode exit ${c}: $t"; $unityFailed = $true }
            # A batch run can dirty the generated scene: revert that one asset and nothing wider.
            Push-Location $repo
            try {
                $scene = [string]$cfg.scene_to_revert
                if ($scene -and @(git status --porcelain -- $scene | Where-Object { $_ }).Count -gt 0) { git checkout -- $scene; Write-Host "reverted $scene after the Unity run" }
            } finally { Pop-Location }
        }
        'apk' {
            if ($unityFailed) { Add-Result 'apk' SKIP 'Unity compile/EditMode did not pass'; break }
            if (-not (Test-Path -LiteralPath $unityBuild)) { Add-Result 'apk' INFRA "unity-build.ps1 not found under $($cfg.quest_scripts_dir)"; break }
            $c = Invoke-Step 'apk' { pwsh -NoProfile -File $unityBuild -Build -LogFile (Join-Path $OutDir 'apk-editor.log') }
            $t = Get-Tail 'apk' 6
            if ($c -eq 0) { Add-Result 'apk' PASS $t }
            elseif ($c -eq 10 -or ($c -eq 11 -and (Test-LockMessage $t))) { Add-Result 'apk' INFRA $t }
            else { Add-Result 'apk' FAIL "exit $c; $t" }
            Push-Location $repo
            try {
                $scene = [string]$cfg.scene_to_revert
                if ($scene -and @(git status --porcelain -- $scene | Where-Object { $_ }).Count -gt 0) { git checkout -- $scene; Write-Host "reverted $scene after the build" }
            } finally { Pop-Location }
        }
    }
}

$fails = @($results | Where-Object Outcome -eq 'FAIL')
$infra = @($results | Where-Object Outcome -eq 'INFRA')
$verdict = if ($fails.Count -gt 0) { 'FAILED' } elseif ($infra.Count -gt 0) { 'INFRA' } else { 'PASSED' }
$skipped = @($results | Where-Object Outcome -eq 'SKIP' | ForEach-Object { $_.Check })
$verdictText = if ($verdict -eq 'PASSED' -and $skipped.Count -gt 0) { "PASSED ($($skipped.Count) skipped: $($skipped -join ', '))" } else { $verdict }
$lines = @("verdict: $verdictText") + @($results | ForEach-Object { "{0,-6} {1,-9} {2}" -f $_.Outcome, $_.Check, $_.Detail })
Set-Content -LiteralPath (Join-Path $OutDir 'RESULT.txt') -Value $lines -Encoding utf8
Write-Host "verdict: $verdictText  (RESULT.txt in $OutDir)"
$dirtyAfter = @(git -C $repo status --porcelain --untracked-files=no | Where-Object { $_ })
if ($dirtyAfter.Count -gt 0) { Write-Host "WARNING: the run left tracked changes: $($dirtyAfter -join '; ')" }
if ($verdict -eq 'FAILED') { exit 1 } elseif ($verdict -eq 'INFRA') { exit 2 } else { exit 0 }
