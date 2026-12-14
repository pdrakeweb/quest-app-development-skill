#Requires -Version 7.4
<#
.SYNOPSIS
  Pull the child folders of <device data dir>/<Folder> from the headset to a folder outside the repository, verify them, and record them
  in the pull ledger.
.DESCRIPTION
  Configured by quest-app.json: "package", "dataDir" (the app data folder on the headset) and "pullLedger" (required here).
  For each child folder CHILD of <dataDir>/<Folder> that is not yet in the ledger, or whose current device listing no longer hashes to its
  ledger entry (it grew or was rewritten after the pull; it is pulled again into a new -RunId and gets a second ledger line):
    1. list its files on the headset with sizes ("find . -type f -exec stat -c '%s %n'");
    2. adb pull <dataDir>/<Folder>/CHILD <OutDir>/<RunId>/<Folder>/;
    3. check that every listed file exists locally with the same size;
    4. only then append one line to the pull ledger (name "<Folder>/CHILD", file count, bytes, SHA-256 of the sorted size+path listing).
  scripts/install-and-launch.ps1 reads the same ledger and refuses (exit 14) to install over data that is not in it.
  Safety rules: read-only on the headset (never deletes, never uninstalls, never "pm clear"); a local folder that already exists is never
  overwritten; the output folder and the ledger must be outside the repository (headset data is private and never goes into git);
  refuses while the app is running (a folder in use may be incomplete) unless -AllowRunning; a listing that cannot be parsed is a failure,
  never a skipped check. The ledger holds names, counts and a checksum, never file contents or local paths.
  UNVERIFIED on device (canned-text tests only; no headset run is recorded): "stat -c '%s %n'" and "find -exec ... {} +" on the headset shell
  (toybox), "ls -1 -p" (directory listing) and "pidof". A failure is loud and the guards fail closed: the fix is to read the sizes another way,
  not to skip the check. Verify with: adb shell "cd <a data folder> && find . -type f -exec stat -c '%s %n' {} +" printing lines like "12 ./a.json".
  Every adb call has a time limit (30-120 s; 600 s for the pull); an unreadable pidof result refuses like a running app.
  -WhatIf lists what would be pulled and recorded; nothing is pulled or written.
  Exit codes (shared table, QuestCommon.psm1): 0 ok (also: nothing to pull, everything already in the ledger);
  1 verification failed, a local folder exists, the app is running, bad config or argument, or a failed -SelfTest case;
  2 no device; 10 adb missing.
.PARAMETER Config        Path to quest-app.json (default: found by walking up from the current directory).
.PARAMETER Folder        Folder under the data dir whose children are pulled (for example "sessions"). A nested path such as "a/b" is allowed.
.PARAMETER OutDir        Where pulled data goes (default %LOCALAPPDATA%/quest-app/<package>/pulled). Must be outside the repository.
.PARAMETER RunId         Sub-folder of OutDir for this pull (default: UTC stamp yyyyMMdd-HHmmss). Letters, digits, dot, dash, underscore.
.PARAMETER Package       Application id to pull from (default: "package" in the config; pass the dev-suffix id for a desk build).
.PARAMETER Serial        adb serial; required when more than one device is attached.
.PARAMETER AllowRunning  Pull although the app is running (the folder being written may be incomplete).
.PARAMETER SelfTest      Ledger, listing and path checks on synthetic data; no device, no adb.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Config,
    [string]$Folder,
    [string]$OutDir,
    [string]$RunId,
    [string]$Package,
    [string]$Serial,
    [switch]$AllowRunning,
    [switch]$SelfTest
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QuestCommon.psm1') -Force

# ---- Pure helpers (covered by -SelfTest) ------------------------------------------------------------------------

function Test-PullFolderArg {
    # A relative device path made of safe segments; no "..", no leading or trailing slash.
    param([string]$Value)
    return [bool]($Value -and $Value -match '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$' -and $Value -notmatch '(^|/)\.\.?(/|$)')
}

function Get-PullDataDir {
    param([Parameter(Mandatory)]$Cfg, [Parameter(Mandatory)][string]$Package)
    if ($Cfg.dataDir) { return ([string]$Cfg.dataDir).Replace([string]$Cfg.package, $Package).TrimEnd('/') }
    return "/sdcard/Android/data/$Package/files"
}

function Test-PullChildName {
    param([string]$Name)
    return [bool]($Name -match '^[A-Za-z0-9._-]+$')
}

# ---- Self-test --------------------------------------------------------------------------------------------------

function Invoke-PullSelfTest {
    $script:stFail = 0
    $check = {
        param([string]$Name, [bool]$Ok, [string]$Detail = '')
        if ($Ok) { Write-QuestResult PASS $Name $Detail } else { Write-QuestResult FAIL $Name $Detail; $script:stFail++ }
    }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("quest-pull-selftest-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        $ledgerPath = Join-Path $tmp 'ledger/pull-ledger.jsonl'
        & $check 'ledger missing = empty' ((Read-QuestPullLedger -Path $ledgerPath).Count -eq 0)
        & $check 'ledger path empty = empty' ((Read-QuestPullLedger -Path '').Count -eq 0)
        $names = @('sessions/a1', 'sessions/b2')
        & $check 'no ledger: every folder unpulled' ((Get-QuestUnpulledFolders -DeviceFolders $names -Ledger @() -Package 'com.example.app').Count -eq 2)

        $lst = ConvertFrom-QuestStatListing -Lines @('12 ./manifest.json', '5 ./frames/000001.bin', '7 ./a file.txt', '')
        & $check 'stat listing parsed' ($lst.Count -eq 3 -and $lst[1].Path -eq 'frames/000001.bin' -and $lst[1].Size -eq 5 -and $lst[2].Path -eq 'a file.txt')
        $threw = $false; try { ConvertFrom-QuestStatListing -Lines @('stat: no such file') | Out-Null } catch { $threw = $true }
        & $check 'unparsable listing throws' $threw
        & $check 'empty listing is valid (empty folder)' ((ConvertFrom-QuestStatListing -Lines @()).Count -eq 0)
        $h1 = Get-QuestListingSha256 $lst
        $h2 = Get-QuestListingSha256 @($lst[2], $lst[0], $lst[1])
        & $check 'listing hash ignores order' ($h1 -eq $h2 -and $h1 -match '^[0-9a-f]{64}$')
        & $check 'listing hash changes with a size' ($h1 -ne (Get-QuestListingSha256 @([pscustomobject]@{ Size = 13; Path = 'manifest.json' }, $lst[1], $lst[2])))

        $local = Join-Path $tmp 'out/run1/sessions/a1'
        New-Item -ItemType Directory -Path (Join-Path $local 'frames') -Force | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $local 'manifest.json'), (New-Object byte[] 12))
        [IO.File]::WriteAllBytes((Join-Path $local 'a file.txt'), (New-Object byte[] 7))
        & $check 'compare: missing file reported' ((Compare-QuestPulledFolder -Listing $lst -LocalFolder $local).Count -eq 1)
        [IO.File]::WriteAllBytes((Join-Path $local 'frames/000001.bin'), (New-Object byte[] 4))
        & $check 'compare: size mismatch reported' (@((Compare-QuestPulledFolder -Listing $lst -LocalFolder $local) -like 'size differs*').Count -eq 1)
        [IO.File]::WriteAllBytes((Join-Path $local 'frames/000001.bin'), (New-Object byte[] 5))
        & $check 'compare: clean' ((Compare-QuestPulledFolder -Listing $lst -LocalFolder $local).Count -eq 0)

        Add-QuestPullLedgerEntry -Path $ledgerPath -Folder 'sessions/a1' -RunId 'run1' -Package 'com.example.app' -Listing $lst
        $led = Read-QuestPullLedger -Path $ledgerPath
        & $check 'ledger entry round trip' ($led.Count -eq 1 -and $led[0].files -eq 3 -and $led[0].bytes -eq 24 -and $led[0].listing_sha256 -eq $h1 -and $led[0].schema -eq 'quest-app/pull-ledger@1')
        $u = Get-QuestUnpulledFolders -DeviceFolders $names -Ledger $led -Package 'com.example.app'
        & $check 'ledger: only the unrecorded folder is unpulled' (($u -join ',') -eq 'sessions/b2') "got $($u -join ',')"
        $ud = Get-QuestUnpulledFolders -DeviceFolders $names -Ledger $led -Package 'com.example.app.dev'
        & $check 'ledger: an entry for another package does not count' ($ud.Count -eq 2)
        $raw = Get-Content -LiteralPath $ledgerPath -Raw
        & $check 'ledger holds no local path' ($raw -notmatch [regex]::Escape($tmp) -and $raw -notmatch '[A-Za-z]:\\')
        [IO.File]::AppendAllText($ledgerPath, "not json`n")
        $threw = $false; try { Read-QuestPullLedger -Path $ledgerPath | Out-Null } catch { $threw = $true }
        & $check 'corrupt ledger line throws' $threw

        & $check 'path guard: inside detected' (Test-QuestPathInside (Join-Path $tmp 'repo/x/y') (Join-Path $tmp 'repo'))
        & $check 'path guard: sibling with a shared prefix is outside' (-not (Test-QuestPathInside (Join-Path $tmp 'repo-data/x') (Join-Path $tmp 'repo')))
        & $check 'path guard: the root itself is inside' (Test-QuestPathInside (Join-Path $tmp 'repo') (Join-Path $tmp 'repo'))
    }
    finally { Remove-Item -LiteralPath $tmp -Recurse -Force }

    foreach ($ok in 'sessions', 'a/b', 'logs_1.x') { & $check "folder arg ok: $ok" (Test-PullFolderArg $ok) }
    foreach ($bad in '', '/sessions', 'a/../b', '..', 'a b', "a'b", 'a;b', 'sessions/') { & $check "folder arg refused: '$bad'" (-not (Test-PullFolderArg $bad)) }
    & $check 'child name ok' (Test-PullChildName 'run-2026.01_a')
    & $check 'child name with a space refused' (-not (Test-PullChildName 'a b'))
    & $check 'data dir: dev package swaps the id' ((Get-PullDataDir ([pscustomobject]@{ package = 'com.example.app'; dataDir = '/sdcard/Android/data/com.example.app/files' }) 'com.example.app.dev') -eq '/sdcard/Android/data/com.example.app.dev/files')

    if ($script:stFail -gt 0) { Exit-Quest CheckFailed "$($script:stFail) self-test case(s) failed" }
    Write-QuestResult PASS 'self-test' 'all cases matched'
    exit 0
}

if ($SelfTest) { Invoke-PullSelfTest }

# ---- Real run ---------------------------------------------------------------------------------------------------

try { $cfg = Read-QuestConfig -Path $Config } catch { Exit-Quest CheckFailed $_.Exception.Message }
if (-not (Test-PullFolderArg $Folder)) { Exit-Quest CheckFailed "-Folder <name under the data dir> is required, letters, digits, . _ - and / only (got '$Folder')" }
if (-not $cfg.PullLedgerPath) { Exit-Quest CheckFailed "quest-app.json has no 'pullLedger': the ledger is what makes a pull count (set a path outside the repository)" }
if (Test-QuestPathInside $cfg.PullLedgerPath $cfg.RepoRoot) { Exit-Quest CheckFailed "pullLedger $($cfg.PullLedgerPath) is inside the repository $($cfg.RepoRoot): headset data never enters git" }
if (-not $Package) { $Package = $cfg.package }
if (-not $RunId) { $RunId = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') }
if ($RunId -notmatch '^[A-Za-z0-9._-]+$') { Exit-Quest CheckFailed "-RunId may hold letters, digits, . _ - only (got '$RunId')" }
if (-not $OutDir) {
    if (-not $env:LOCALAPPDATA) { Exit-Quest CheckFailed 'LOCALAPPDATA is not set; pass -OutDir (outside the repository)' }
    $OutDir = Join-Path $env:LOCALAPPDATA "quest-app/$Package/pulled"
}
$OutDir = [IO.Path]::GetFullPath($OutDir)
if (Test-QuestPathInside $OutDir $cfg.RepoRoot) { Exit-Quest CheckFailed "-OutDir $OutDir is inside the repository $($cfg.RepoRoot): headset data never enters git" }

$adb = Find-QuestTool adb
if (-not $adb) { Exit-Quest ToolsMissing 'adb not found (Android SDK platform-tools; set ANDROID_HOME or install the SDK)' }
$Serial = Select-QuestDevice -Adb $adb -Serial $Serial
function Invoke-Adb { param([string[]]$AdbArgs, [int]$TimeoutSec = 30) Invoke-QuestNative $adb (@('-s', $Serial) + $AdbArgs) -TimeoutSec $TimeoutSec }

$dataDir = Get-PullDataDir -Cfg $cfg -Package $Package
$root = "$dataDir/$Folder"
$ls = Get-QuestDeviceChildDirs -Adb $adb -Serial $Serial -Path $root
if ($ls.Status -eq 'missing') { Exit-Quest Ok "$root does not exist on the headset; nothing to pull" }
if ($ls.Status -eq 'error') { Exit-Quest CheckFailed "cannot list ${root}: $($ls.Detail)" }
if ($ls.Dirs.Count -eq 0) { Exit-Quest Ok "$root has no child folders; nothing to pull" }

try { $ledger = Read-QuestPullLedger -Path $cfg.PullLedgerPath } catch { Exit-Quest CheckFailed $_.Exception.Message }
$allNames = @($ls.Dirs | ForEach-Object { "$Folder/$_" })
$todo = @(Get-QuestUnpulledFolders -DeviceFolders $allNames -Ledger $ledger -Package $Package)
# A folder in the ledger counts as pulled only while its device listing still hashes to the entry (it may have grown since).
$recorded = @($allNames | Where-Object { $todo -notcontains $_ })
if ($recorded.Count -gt 0) {
    $hashes = Get-QuestDeviceFolderHashes -Adb $adb -Serial $Serial -DataDir $dataDir -Names $recorded
    $todo = @(Get-QuestUnpulledFolders -DeviceFolders $allNames -Ledger $ledger -Package $Package -DeviceHashes $hashes)
}
foreach ($d in $ls.Dirs) { if ($todo -notcontains "$Folder/$d") { Write-QuestResult PASS 'already pulled' "$Folder/$d (in the pull ledger, listing unchanged)" } }
if ($todo.Count -eq 0) { Exit-Quest Ok "all $($ls.Dirs.Count) folder(s) under $Folder are already in the pull ledger" }

# A folder the app is still writing is incomplete. If the app runs, refuse rather than guess which folder is live.
$pr = Invoke-Adb @('shell', 'pidof', $Package)
$pst = Get-QuestPidState -ExitCode $pr.ExitCode -Lines $pr.Output
if ($pst.State -eq 'error' -and -not $AllowRunning) { Exit-Quest CheckFailed "cannot tell whether $Package is running (adb said: $($pr.Output -join ' ')); pass -AllowRunning only if the folders are known to be closed" }
if ($pst.State -eq 'running') {
    if (-not $AllowRunning) { Exit-Quest CheckFailed "$Package is running (pid $($pst.Pid)); a folder it is writing would be pulled incomplete. End the session first, or pass -AllowRunning if the folders are known to be closed" }
    Write-QuestResult WARN 'app running' '-AllowRunning given; pulled folders may be incomplete if one is still being written'
}

$runDir = Join-Path (Join-Path $OutDir $RunId) $Folder
$failed = 0
foreach ($entry in $todo) {
    $child = $entry.Substring($Folder.Length + 1)
    if (-not (Test-PullChildName $child)) { Write-QuestResult FAIL 'folder name' "refusing unexpected device folder name '$child'"; $failed++; continue }
    $local = Join-Path $runDir $child
    if (Test-Path -LiteralPath $local) { Write-QuestResult FAIL 'local folder exists' "$entry : a local folder with that name exists and is never overwritten; choose another -RunId or resolve by hand"; $failed++; continue }
    $st = Invoke-Adb @('shell', "cd '$root/$child' && find . -type f -exec stat -c '%s %n' {} +") -TimeoutSec 120
    if ($st.ExitCode -ne 0) { Write-QuestResult FAIL 'device listing' "$entry : $($st.Output -join ' ')"; $failed++; continue }
    try { $listing = ConvertFrom-QuestStatListing -Lines $st.Output } catch { Write-QuestResult FAIL 'device listing' "$entry : $($_.Exception.Message)"; $failed++; continue }
    $bytes = [int64](@($listing | Measure-Object -Property Size -Sum).Sum)
    if (-not $PSCmdlet.ShouldProcess("$root/$child", "adb pull $($listing.Count) file(s), $bytes bytes, then record in the pull ledger")) {
        Write-QuestResult INFO 'would pull' "$entry : $($listing.Count) file(s), $bytes bytes (dry run: nothing pulled, nothing recorded)"
        continue
    }
    New-Item -ItemType Directory -Path $runDir -Force | Out-Null
    $pull = Invoke-Adb @('pull', "$root/$child", ($runDir + [IO.Path]::DirectorySeparatorChar)) -TimeoutSec 600
    if ($pull.ExitCode -ne 0) { Write-QuestResult FAIL 'adb pull' "$entry : $($pull.Output -join ' ')"; $failed++; continue }
    $problems = Compare-QuestPulledFolder -Listing $listing -LocalFolder $local
    if ($problems.Count -gt 0) {
        foreach ($p in ($problems | Select-Object -First 10)) { Write-QuestResult FAIL 'verify' "$entry : $p" }
        $failed++
        continue
    }
    Add-QuestPullLedgerEntry -Path $cfg.PullLedgerPath -Folder $entry -RunId $RunId -Package $Package -Listing $listing
    Write-QuestResult PASS 'pulled and recorded' "$entry : $($listing.Count) file(s), $bytes bytes"
}
if ($failed -gt 0) { Exit-Quest CheckFailed "$failed of $($todo.Count) folder(s) not pulled or not verified; they are not in the ledger" }
Exit-Quest Ok "$($todo.Count) folder(s) processed (output $runDir)"
