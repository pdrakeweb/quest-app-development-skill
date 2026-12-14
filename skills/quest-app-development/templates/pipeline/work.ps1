#Requires -Version 7.4
<#
.SYNOPSIS
  Feature Worker commands for the local coordinator/worker pipeline (tools/pipeline/README.md).
.DESCRIPTION
  start   Register the work; moves a branch with no commits of its own onto the trunk.
  update  Change the estimate (minutes from now) or the summary.
  queue   Queue the exact commit at HEAD for the coordinator, then switch this worktree to a fresh branch.
  status  Show the queue, this branch and the recent history.
  cancel  Drop this branch's registration (and its queue entry with -Dequeue).
  Exit codes: 0 ok, 1 refused (the message says why), 2 environment error.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0, Mandatory)][ValidateSet('start', 'update', 'queue', 'status', 'cancel')][string]$Command,
    [string]$Summary,
    [int]$Minutes = 0,
    [string]$Branch,
    [switch]$Replace,
    [switch]$Stay,
    [switch]$Dequeue
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Pipeline.psm1') -Force

function Stop-Refused([string]$Why) { Write-Host "REFUSED: $Why"; exit 1 }

try { $ctx = Get-PipelineContext } catch { Write-Host "ERROR: $($_.Exception.Message)"; exit 2 }
$workDir = Join-Path $ctx.StateDir 'work'

function Get-WorkRecordPath([string]$b) { Join-Path $workDir ("{0}.json" -f (ConvertTo-SafeName $b)) }

function Assert-Worker {
    if ($ctx.IsRoot) { Stop-Refused 'this is the repository root (the Release Coordinator). Feature work runs in a linked worktree.' }
    if ($ctx.Branch -eq 'HEAD') { Stop-Refused 'detached HEAD; switch to a branch first' }
    if ($ctx.Branch -eq $ctx.Trunk -or $ctx.Branch -eq 'main') { Stop-Refused "a worker never works on '$($ctx.Branch)' directly; create a branch (git switch -c <topic>)" }
}

function Get-OwnCommits { @(Invoke-Git @('rev-list', "$($ctx.Trunk)..HEAD") -Dir $ctx.Top | Where-Object { $_ }) }
function Test-TrunkIsAncestor { Test-Git @('merge-base', '--is-ancestor', $ctx.Trunk, 'HEAD') -Dir $ctx.Top }

switch ($Command) {
    'start' {
        Assert-Worker
        if (-not $Summary) { Stop-Refused '-Summary "<5-8 words>" is required' }
        if (@($Summary -split '\s+' | Where-Object { $_ }).Count -gt 8) { Stop-Refused 'the summary is a title of at most 8 words' }
        if ($Minutes -le 0 -or $Minutes -gt 240) { Stop-Refused '-Minutes must be 1-240 (wall-clock minutes at your speed, tests included)' }
        $dirty = @(Invoke-Git @('status', '--porcelain', '--untracked-files=no') -Dir $ctx.Top | Where-Object { $_ })
        if ($Branch -and $Branch -ne $ctx.Branch) {
            Invoke-Git @('branch', '-m', $Branch) -Dir $ctx.Top | Out-Null
            $ctx.Branch = $Branch
        }
        if (-not (Test-TrunkIsAncestor)) {
            if (@(Get-OwnCommits).Count -eq 0) {
                if ($dirty.Count -gt 0) { Stop-Refused 'uncommitted tracked changes; cannot move this branch onto the trunk' }
                Invoke-Git @('reset', '--keep', $ctx.Trunk) -Dir $ctx.Top | Out-Null
                Write-Host "moved $($ctx.Branch) onto $($ctx.Trunk) (it had no commits of its own)"
                Write-Host 'CLAUDE.md on the trunk may differ from the one this session loaded: read its "Your role" section again.'
            } else {
                Stop-Refused "this branch has commits but does not contain $($ctx.Trunk): git rebase $($ctx.Trunk)"
            }
        }
        $rec = [ordered]@{
            schema = 'quest-app/pipeline-work@1'; branch = $ctx.Branch; worktree = $ctx.Top; summary = $Summary
            minutes = $Minutes; started_utc = [DateTime]::UtcNow.ToString('o'); status = 'in-progress'
        }
        $rec | ConvertTo-Json | Set-Content -LiteralPath (Get-WorkRecordPath $ctx.Branch) -Encoding utf8
        Write-Host "registered $($ctx.Branch): '$Summary', about $Minutes min"
        $hist = Join-Path $ctx.StateDir 'estimates.csv'
        if (Test-Path -LiteralPath $hist) {
            Write-Host 'recent estimated vs actual minutes:'
            Get-Content -LiteralPath $hist -Tail 5 | ForEach-Object { Write-Host "  $_" }
        }
        exit 0
    }
    'update' {
        Assert-Worker
        $p = Get-WorkRecordPath $ctx.Branch
        if (-not (Test-Path -LiteralPath $p)) { Stop-Refused 'not registered; run start first' }
        $rec = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
        if ($Minutes -gt 0) {
            if ($Minutes -gt 240) { Stop-Refused '-Minutes must be 1-240' }
            $rec.minutes = [int](([DateTime]::UtcNow - (ConvertTo-UtcDateTime $rec.started_utc)).TotalMinutes + $Minutes)
        }
        $rec.started_utc = (ConvertTo-UtcDateTime $rec.started_utc).ToString('o')
        if ($Summary) { $rec.summary = $Summary }
        $rec | ConvertTo-Json | Set-Content -LiteralPath $p -Encoding utf8
        Write-Host "updated $($ctx.Branch)"; exit 0
    }
    'queue' {
        Assert-Worker
        $status = @(Invoke-Git @('status', '--porcelain') -Dir $ctx.Top | Where-Object { $_ })
        if ($status.Count -gt 0) { Stop-Refused "uncommitted or untracked files; commit everything first:`n$($status -join "`n")" }
        if (Test-Path -LiteralPath (Join-Path $ctx.Top 'INTEGRATION_FAILURE.md')) { Stop-Refused 'INTEGRATION_FAILURE.md is still on this branch: fix the cause, git rm it, commit, then queue' }
        $own = @(Get-OwnCommits)
        if ($own.Count -eq 0) { Stop-Refused "no commits that $($ctx.Trunk) lacks" }
        if (-not (Test-TrunkIsAncestor)) { Stop-Refused "the branch does not contain the trunk tip: git rebase $($ctx.Trunk), rerun the fast checks, then queue" }
        $changed = @(Get-ChangedPaths -Base $ctx.Trunk -Head 'HEAD' -Dir $ctx.Top)
        $owned = @($changed | Where-Object { Test-PathMatch $_ @($ctx.Config.coordinator_owned) })
        if ($owned.Count -gt 0) { Stop-Refused "coordinator-owned file(s) changed: $($owned -join ', '). Revert them and describe the change in CONTRACT_CHANGE.md instead." }
        $sha = @(Invoke-Git @('rev-parse', 'HEAD') -Dir $ctx.Top)[0]
        $ref = "$($ctx.Prefix)$($ctx.Branch)"
        $existing = Invoke-Git @('rev-parse', '--verify', '--quiet', $ref) -Dir $ctx.Top -AllowFail
        if ($existing) {
            $old = @($existing)[0]
            if ($old -eq $sha) { Write-Host "already queued at $sha"; exit 0 }
            if (-not $Replace) { Stop-Refused "a different commit of this branch is queued ($old); pass -Replace to replace it" }
            Invoke-Git @('update-ref', $ref, $sha, $old) -Dir $ctx.Top | Out-Null
        } else {
            Invoke-Git @('update-ref', $ref, $sha, ('0' * 40)) -Dir $ctx.Top | Out-Null
        }
        $shared = @($changed | Where-Object { Test-PathMatch $_ @($ctx.Config.shared_minimal) })
        $work = $null
        $wp = Get-WorkRecordPath $ctx.Branch
        if (Test-Path -LiteralPath $wp) { $work = Get-Content -LiteralPath $wp -Raw | ConvertFrom-Json }
        $subject = @(Invoke-Git @('log', '-1', '--format=%s', @($own)[-1]) -Dir $ctx.Top)[0]
        $rec = [ordered]@{
            schema = 'quest-app/pipeline-queue@1'; branch = $ctx.Branch; sha = $sha; worktree = $ctx.Top
            queued_utc = [DateTime]::UtcNow.ToString('o'); summary = $(if ($work) { $work.summary } else { $subject })
            commits = $own.Count; changed = $changed; shared_files = $shared
            contract_change = (Test-Path -LiteralPath (Join-Path $ctx.Top 'CONTRACT_CHANGE.md'))
            started_utc = $(if ($work) { (ConvertTo-UtcDateTime $work.started_utc).ToString('o') } else { $null }); estimate_min = $(if ($work) { $work.minutes } else { $null })
        }
        $rec | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $ctx.StateDir ("queue/{0}.json" -f (ConvertTo-SafeName $ctx.Branch))) -Encoding utf8
        if ($work) {
            $actual = [int]([DateTime]::UtcNow - (ConvertTo-UtcDateTime $work.started_utc)).TotalMinutes
            Add-Content -LiteralPath (Join-Path $ctx.StateDir 'estimates.csv') -Value ("{0},{1},{2},{3}" -f [DateTime]::UtcNow.ToString('yyyy-MM-dd'), $ctx.Branch, $work.minutes, $actual)
            Remove-Item -LiteralPath $wp
        }
        Add-PipelineHistory -Ctx $ctx -Branch $ctx.Branch -Outcome queued -Detail "$sha $($rec.summary)" | Out-Null
        Write-Host "QUEUED $($ctx.Branch) at $sha ($($own.Count) commit(s), $($changed.Count) file(s))"
        if ($shared.Count -gt 0) { Write-Host "shared files touched (say why in the commit message): $($shared -join ', ')" }
        if (-not $Stay) {
            $leaf = ConvertTo-SafeName (Split-Path -Leaf $ctx.Top)
            $fresh = 'wip/{0}-{1}' -f $leaf, [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
            Invoke-Git @('switch', '-c', $fresh, $ctx.Trunk) -Dir $ctx.Top | Out-Null
            Write-Host "this worktree is now on $fresh (from $($ctx.Trunk)); the queued branch is left for the coordinator"
        }
        exit 0
    }
    'status' {
        Write-Host "trunk: $($ctx.Trunk)   here: $($ctx.Branch)   role: $(if ($ctx.IsRoot) { 'Release Coordinator (root)' } else { 'Feature Worker (worktree)' })"
        $q = @(Get-QueuedRefs -Ctx $ctx)
        Write-Host "queue ($($q.Count)):"
        foreach ($i in $q) {
            $s = if ($i.Record) { $i.Record.summary } else { '(no record)' }
            Write-Host ("  {0}  {1}  {2}" -f $i.Branch, $i.Sha.Substring(0, 9), $s)
        }
        $h = Join-Path $ctx.StateDir 'history.log'
        if (Test-Path -LiteralPath $h) { Write-Host 'history (last 8):'; Get-Content -LiteralPath $h -Tail 8 | ForEach-Object { Write-Host "  $_" } }
        exit 0
    }
    'cancel' {
        Assert-Worker
        $b = if ($Branch) { $Branch } else { $ctx.Branch }
        $p = Get-WorkRecordPath $b
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p }
        if ($Dequeue) {
            $ref = "$($ctx.Prefix)$b"
            $cur = Invoke-Git @('rev-parse', '--verify', '--quiet', $ref) -Dir $ctx.Top -AllowFail
            if ($cur) { Invoke-Git @('update-ref', '-d', $ref, @($cur)[0]) -Dir $ctx.Top | Out-Null; Write-Host "dequeued $b" }
        }
        Add-PipelineHistory -Ctx $ctx -Branch $b -Outcome cancelled | Out-Null
        Write-Host "cancelled $b"; exit 0
    }
}
