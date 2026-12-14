#Requires -Version 7.4
<#
.SYNOPSIS
  Release Coordinator helpers for the local pipeline (.claude/commands/integrate.md is the runbook).
.DESCRIPTION
  precheck        Preconditions for an integration: root checkout, on the trunk, no tracked change, no Unity editor on the project.
  list            Queued branches, oldest first, with their record.
  dequeue         Delete a queue ref only if it still holds the commit that was handled.
  reject          Commit INTEGRATION_FAILURE.md onto a queued branch (from a temporary detached worktree) and dequeue it.
  history         Append one history line.
  remove-worktree Remove a merged branch's worktree only if no Claude Code session is in it, it is clean and the branch is merged. The session check reads
                  Claude Code's own registry (~/.claude/sessions), an undocumented internal observed 2026-12 and not a stable interface; it sees
                  Claude sessions only (an editor or a shell in the worktree is not detected). It prints a note when it cannot read the registry.
  wait            Block until the queue differs from -Known ("branch@sha,..."), then print the queue (for a background wake-up).
  Exit codes: 0 ok, 1 refused / precondition failed, 2 environment error, 3 wait timed out with no change.
  Self-test: none of its own; integration-suite.ps1 -SelfTest covers the shared helpers, and the rehearsal in README.md covers this script.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0, Mandatory)][ValidateSet('precheck', 'list', 'dequeue', 'reject', 'history', 'remove-worktree', 'wait')][string]$Command,
    [string]$Branch,
    [string]$Sha,
    [string]$ReportFile,
    [string]$Outcome,
    [string]$Detail = '',
    [string]$Known = '',
    [int]$IntervalSeconds = 60,
    [int]$TimeoutMinutes = 0
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Pipeline.psm1') -Force

function Stop-Refused([string]$Why) { Write-Host "REFUSED: $Why"; exit 1 }
try { $ctx = Get-PipelineContext } catch { Write-Host "ERROR: $($_.Exception.Message)"; exit 2 }

function Assert-Root { if (-not $ctx.IsRoot) { Stop-Refused 'coordinator commands run in the repository root only' } }

switch ($Command) {
    'precheck' {
        Assert-Root
        $problems = @()
        if ($ctx.Branch -ne $ctx.Trunk) { $problems += "root is on '$($ctx.Branch)', not the trunk '$($ctx.Trunk)'" }
        $dirty = @(Invoke-Git @('status', '--porcelain', '--untracked-files=no') -Dir $ctx.Root | Where-Object { $_ })
        if ($dirty.Count -gt 0) { $problems += "tracked files modified in the root ($($dirty.Count)): $(@($dirty | Select-Object -First 5) -join '; ')" }
        $lock = Get-UnityLockPath -Ctx $ctx
        if (Test-Path -LiteralPath $lock) {
            $held = $false
            try { $fs = [IO.File]::Open($lock, 'Open', 'ReadWrite', 'None'); $fs.Close() } catch { $held = $true }
            if ($held) { $problems += 'a Unity editor has the project open (Temp/UnityLockfile is held); close it first' }
        }
        $inProgress = @(Get-ChildItem -LiteralPath (Join-Path $ctx.Root '.git') -Filter 'MERGE_HEAD' -ErrorAction SilentlyContinue)
        if ($inProgress.Count -gt 0) { $problems += 'a merge is in progress in the root' }
        if ($problems.Count -gt 0) { $problems | ForEach-Object { Write-Host "PRECHECK FAIL: $_" }; exit 1 }
        Write-Host "PRECHECK OK: root on $($ctx.Trunk) at $(@(Invoke-Git @('rev-parse', '--short', 'HEAD') -Dir $ctx.Root)[0]), clean"
        exit 0
    }
    'list' {
        $q = @(Get-QueuedRefs -Ctx $ctx)
        if ($q.Count -eq 0) { Write-Host 'queue empty'; exit 0 }
        foreach ($i in $q) {
            $r = $i.Record
            $match = if ($r -and $r.sha -eq $i.Sha) { 'ok' } elseif ($r) { "RECORD-MISMATCH(record $($r.sha.Substring(0,9)))" } else { 'no-record' }
            $sum = if ($r) { $r.summary } else { '' }
            $extra = if ($r) { "commits=$($r.commits) files=$(@($r.changed).Count) shared=$(@($r.shared_files).Count) contract_change=$($r.contract_change) worktree=$($r.worktree)" } else { '' }
            Write-Host ("{0}@{1}  [{2}]  {3}`n    {4}" -f $i.Branch, $i.Sha, $match, $sum, $extra)
        }
        exit 0
    }
    'dequeue' {
        if (-not $Branch -or -not $Sha) { Stop-Refused '-Branch and -Sha are required' }
        $ref = "$($ctx.Prefix)$Branch"
        if (-not (Test-Git @('update-ref', '-d', $ref, $Sha) -Dir $ctx.Root)) { Write-Host "NOT DEQUEUED: $ref no longer holds $Sha (queued again meanwhile?); left in place"; exit 1 }
        Move-QueueRecordToDone -Ctx $ctx -Branch $Branch -Sha $Sha
        Write-Host "dequeued $Branch@$($Sha.Substring(0,9))"; exit 0
    }
    'reject' {
        Assert-Root
        if (-not $Branch -or -not $Sha -or -not $ReportFile) { Stop-Refused '-Branch, -Sha and -ReportFile are required' }
        if (-not (Test-Path -LiteralPath $ReportFile)) { Stop-Refused "report not found: $ReportFile" }
        foreach ($l in @(Invoke-Git @('worktree', 'list', '--porcelain') -Dir $ctx.Root)) {
            if ($l -eq "branch refs/heads/$Branch") { Stop-Refused "$Branch is checked out in a worktree; moving it would desynchronise that checkout. Message its worker with the report instead." }
        }
        $tip = @(Invoke-Git @('rev-parse', "refs/heads/$Branch") -Dir $ctx.Root)[0]
        if ($tip -ne $Sha) { Write-Host "note: branch tip $tip differs from the queued $Sha; the report goes on the tip" }
        $tmp = Join-Path $ctx.StateDir ("report-wt-{0}" -f [DateTime]::UtcNow.ToString('yyyyMMddHHmmss'))
        Invoke-Git @('worktree', 'add', '--detach', $tmp, $tip) -Dir $ctx.Root | Out-Null
        try {
            Copy-Item -LiteralPath $ReportFile -Destination (Join-Path $tmp 'INTEGRATION_FAILURE.md') -Force
            Invoke-Git @('add', '--', 'INTEGRATION_FAILURE.md') -Dir $tmp | Out-Null
            if (Test-Git @('diff', '--cached', '--quiet') -Dir $tmp) {
                # Re-run: the tip already holds this exact report. Do not fail on "nothing to commit"; just finish the dequeue.
                Write-Host "the tip of $Branch already holds this report; nothing new to commit"
            } else {
                Invoke-Git @('commit', '-m', "Integration failure report for $Branch (ready $($Sha.Substring(0,9)))", '--', 'INTEGRATION_FAILURE.md') -Dir $tmp | Out-Null
                $new = @(Invoke-Git @('rev-parse', 'HEAD') -Dir $tmp)[0]
                Invoke-Git @('update-ref', "refs/heads/$Branch", $new, $tip) -Dir $ctx.Root | Out-Null
                Write-Host "report committed on $Branch as $($new.Substring(0,9))"
            }
        } finally {
            Invoke-Git @('worktree', 'remove', $tmp) -Dir $ctx.Root -AllowFail | Out-Null
        }
        if (-not (Test-Git @('update-ref', '-d', "$($ctx.Prefix)$Branch", $Sha) -Dir $ctx.Root)) { Write-Host 'queue ref no longer held the handled commit (already dequeued, or queued again); left in place' }
        else { Move-QueueRecordToDone -Ctx $ctx -Branch $Branch -Sha $Sha }
        exit 0
    }
    'history' {
        if (-not $Branch -or -not $Outcome) { Stop-Refused '-Branch and -Outcome are required' }
        Write-Host (Add-PipelineHistory -Ctx $ctx -Branch $Branch -Outcome $Outcome -Detail $Detail); exit 0
    }
    'remove-worktree' {
        Assert-Root
        if (-not $Branch) { Stop-Refused '-Branch is required' }
        if (-not (Test-Git @('merge-base', '--is-ancestor', "refs/heads/$Branch", $ctx.Trunk) -Dir $ctx.Root)) { Stop-Refused "$Branch is not merged into $($ctx.Trunk)" }
        $wt = $null
        $cur = $null
        foreach ($l in @(Invoke-Git @('worktree', 'list', '--porcelain') -Dir $ctx.Root)) {
            if ($l -like 'worktree *') { $cur = $l.Substring(9) }
            elseif ($l -eq "branch refs/heads/$Branch") { $wt = $cur }
        }
        if ($wt) {
            if (Test-SessionInside -Path $wt) { Stop-Refused "a live Claude session is in $wt; leaving the worktree (switch it to another branch, then delete $Branch)" }
            $st = @(Invoke-Git @('status', '--porcelain') -Dir $wt | Where-Object { $_ })
            if ($st.Count -gt 0) { Stop-Refused "worktree $wt is not clean; left in place" }
            Invoke-Git @('worktree', 'remove', $wt) -Dir $ctx.Root | Out-Null
            Write-Host "removed worktree $wt"
        }
        if (-not (Test-Git @('branch', '-d', $Branch) -Dir $ctx.Root)) { Write-Host "branch $Branch kept (git branch -d refused)" } else { Write-Host "deleted branch $Branch" }
        exit 0
    }
    'wait' {
        $knownSet = @($Known -split ',' | Where-Object { $_ })
        $deadline = if ($TimeoutMinutes -gt 0) { [DateTime]::UtcNow.AddMinutes($TimeoutMinutes) } else { [DateTime]::MaxValue }
        while ([DateTime]::UtcNow -lt $deadline) {
            $q = @(Get-QueuedRefs -Ctx $ctx)
            $now = @($q | ForEach-Object { "$($_.Branch)@$($_.Sha)" })
            $new = @($now | Where-Object { $knownSet -notcontains $_ })
            if ($new.Count -gt 0) {
                Write-Host "QUEUE CHANGED: $($new -join ', ')"
                exit 0
            }
            Start-Sleep -Seconds $IntervalSeconds
        }
        Write-Host 'QUEUE UNCHANGED (timeout)'; exit 3
    }
}
