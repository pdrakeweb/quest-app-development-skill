#Requires -Version 7.4
# Shared helpers for the coordinator/worker pipeline (tools/pipeline/README.md).
# Everything is local: the queue is a set of refs in the shared repository, never pushed.
Set-StrictMode -Version Latest

function Invoke-Git {
    # Runs git, returns @(lines). Throws on a non-zero exit unless -AllowFail; then returns $null on failure.
    param([Parameter(Mandatory)][string[]]$GitArgs, [string]$Dir, [switch]$AllowFail)
    $a = @()
    if ($Dir) { $a += @('-C', $Dir) }
    $a += $GitArgs
    $out = & git @a 2>&1
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        if ($AllowFail) { return $null }
        throw "git $($GitArgs -join ' ') failed ($code): $(@($out) -join ' | ')"
    }
    return @($out | ForEach-Object { "$_" })
}

function Test-Git {
    # True when git exits 0. Use this, not Invoke-Git, for commands whose success prints nothing:
    # PowerShell turns an empty array returned from a function into $null.
    param([Parameter(Mandatory)][string[]]$GitArgs, [string]$Dir)
    $a = @()
    if ($Dir) { $a += @('-C', $Dir) }
    $a += $GitArgs
    & git @a *> $null
    return ($LASTEXITCODE -eq 0)
}

function Get-PipelineContext {
    # Where am I, and what is the pipeline config? Works from the root checkout or any linked worktree.
    param([string]$Dir = (Get-Location).Path)
    $top = @(Invoke-Git @('rev-parse', '--show-toplevel') -Dir $Dir)[0]
    $common = @(Invoke-Git @('rev-parse', '--path-format=absolute', '--git-common-dir') -Dir $Dir)[0]
    $root = (Split-Path -Parent $common) -replace '\\', '/'
    $top = $top -replace '\\', '/'
    $cfgPath = Join-Path $top 'tools/pipeline/pipeline.json'
    if (-not (Test-Path -LiteralPath $cfgPath)) { $cfgPath = Join-Path $root 'tools/pipeline/pipeline.json' }
    $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
    $state = Join-Path $root $cfg.state_dir
    foreach ($d in @($state, (Join-Path $state 'work'), (Join-Path $state 'queue'), (Join-Path $state 'runs'))) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    $branch = @(Invoke-Git @('rev-parse', '--abbrev-ref', 'HEAD') -Dir $Dir)[0]
    [pscustomobject]@{
        Top        = $top
        Root       = $root
        IsRoot     = ([string]::Equals($top.TrimEnd('/'), $root.TrimEnd('/'), [StringComparison]::OrdinalIgnoreCase))
        Config     = $cfg
        Trunk      = [string]$cfg.trunk
        Prefix     = [string]$cfg.queue_ref_prefix
        StateDir   = $state
        Branch     = $branch
    }
}

function ConvertTo-UtcDateTime {
    # ConvertFrom-Json turns an ISO timestamp into a [DateTime] (Kind Local, the Z is consumed); [DateTime]::Parse on its
    # re-stringified form would read it as local time and shift it by the zone offset. Accept both a DateTime and a string.
    param([Parameter(Mandatory)]$Value)
    if ($Value -is [DateTime]) {
        if ($Value.Kind -eq [DateTimeKind]::Unspecified) { return [DateTime]::SpecifyKind($Value, [DateTimeKind]::Utc) }
        return $Value.ToUniversalTime()
    }
    return [DateTimeOffset]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal).UtcDateTime
}

function Move-QueueRecordToDone {
    # Moves .pipeline/queue/<branch>.json to queue/done/ when it describes -Sha (as dequeue and reject both need).
    param([Parameter(Mandatory)]$Ctx, [Parameter(Mandatory)][string]$Branch, [Parameter(Mandatory)][string]$Sha)
    $rec = Join-Path $Ctx.StateDir ("queue/{0}.json" -f (ConvertTo-SafeName $Branch))
    if (-not (Test-Path -LiteralPath $rec)) { return }
    $r = Get-Content -LiteralPath $rec -Raw | ConvertFrom-Json
    if ($r.sha -ne $Sha) { return }
    $doneDir = Join-Path $Ctx.StateDir 'queue/done'
    if (-not (Test-Path -LiteralPath $doneDir)) { New-Item -ItemType Directory -Path $doneDir | Out-Null }
    Move-Item -LiteralPath $rec -Destination (Join-Path $doneDir ("{0}-{1}.json" -f (ConvertTo-SafeName $Branch), $Sha.Substring(0, 9))) -Force
}

function ConvertTo-SafeName { param([string]$Name) return ($Name -replace '[^A-Za-z0-9._-]', '_') }

function Get-QueuedRefs {
    # @( [pscustomobject]{Branch; Sha; Ref; Record} ), oldest first by the recorded queue time.
    param([Parameter(Mandatory)]$Ctx)
    $lines = Invoke-Git @('for-each-ref', '--format=%(refname) %(objectname)', $Ctx.Prefix) -Dir $Ctx.Root
    $items = @()
    foreach ($l in @($lines | Where-Object { $_ })) {
        $parts = $l -split ' '
        $ref = $parts[0]; $sha = $parts[1]
        $branch = $ref.Substring($Ctx.Prefix.Length)
        $recPath = Join-Path $Ctx.StateDir ("queue/{0}.json" -f (ConvertTo-SafeName $branch))
        $rec = $null
        if (Test-Path -LiteralPath $recPath) { $rec = Get-Content -LiteralPath $recPath -Raw | ConvertFrom-Json }
        $when = if ($rec -and $rec.queued_utc) { [string]$rec.queued_utc } else { '9999' }
        $items += [pscustomobject]@{ Branch = $branch; Sha = $sha; Ref = $ref; Record = $rec; Order = $when }
    }
    return @($items | Sort-Object Order)
}

function Get-LiveSessions {
    # Claude Code's session registry (~/.claude/sessions/<pid>.json): live = its process still runs.
    # UNVERIFIED as an interface: this is an undocumented Claude Code internal (shape observed 2026-12: one file per pid with a
    # "cwd" field) and may change without notice. It sees Claude sessions only; an editor or a shell sitting in a worktree is not seen.
    $dir = Join-Path $HOME '.claude/sessions'
    $out = @()
    if (-not (Test-Path -LiteralPath $dir)) { Write-Host "note: no Claude Code session registry at $dir; live sessions were NOT checked"; return $out }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -ErrorAction SilentlyContinue)) {
        try { $s = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json } catch { Write-Host "note: unreadable session file $($f.Name); skipped"; continue }
        $procId = 0
        if (-not [int]::TryParse($f.BaseName, [ref]$procId)) { continue }
        if (-not (Get-Process -Id $procId -ErrorAction SilentlyContinue)) { continue }
        $cwd = if ($s.PSObject.Properties['cwd']) { ([string]$s.cwd) -replace '\\', '/' } else { '' }
        $out += [pscustomobject]@{ Pid = $procId; Cwd = $cwd; Raw = $s }
    }
    return $out
}

function Test-SessionInside {
    param([Parameter(Mandatory)][string]$Path)
    $p = ($Path -replace '\\', '/').TrimEnd('/')
    foreach ($s in @(Get-LiveSessions)) {
        if (-not $s.Cwd) { continue }
        $c = $s.Cwd.TrimEnd('/')
        if ($c.Equals($p, [StringComparison]::OrdinalIgnoreCase) -or $c.StartsWith("$p/", [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Add-PipelineHistory {
    # One line per branch per outcome: <UTC> | <branch> | <outcome> | <detail>
    param([Parameter(Mandatory)]$Ctx, [Parameter(Mandatory)][string]$Branch,
        [Parameter(Mandatory)][ValidateSet('integrated', 'merged-no-unity', 'rejected', 'reverted', 'split', 'infra', 'skipped', 'blocked', 'queued', 'cancelled')][string]$Outcome,
        [string]$Detail = '')
    $line = '{0} | {1} | {2} | {3}' -f ([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')), $Branch, $Outcome, ($Detail -replace '[\r\n]+', ' ')
    Add-Content -LiteralPath (Join-Path $Ctx.StateDir 'history.log') -Value $line -Encoding utf8
    return $line
}

function Get-ChangedPaths {
    param([Parameter(Mandatory)][string]$Base, [Parameter(Mandatory)][string]$Head, [string]$Dir)
    return @(Invoke-Git @('diff', '--name-only', '--no-renames', "$Base...$Head") -Dir $Dir | Where-Object { $_ })
}

function Test-PathMatch {
    # Prefix entries end with '/'; others match exactly.
    param([string]$Path, [string[]]$Patterns)
    foreach ($p in $Patterns) {
        if ($p.EndsWith('/')) { if ($Path.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
        elseif ($Path.Equals($p, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Get-UnityLockPath {
    # The file a running Unity editor holds open for the project (Temp/UnityLockfile under the Unity project folder named in pipeline.json).
    param([Parameter(Mandatory)]$Ctx)
    $dir = if ($Ctx.Config.PSObject.Properties["unity_dir"]) { [string]$Ctx.Config.unity_dir } else { "unity" }
    return (Join-Path $Ctx.Root (Join-Path $dir "Temp/UnityLockfile"))
}

Export-ModuleMember -Function *
