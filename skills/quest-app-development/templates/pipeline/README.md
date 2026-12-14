# pipeline: Feature Workers and a Release Coordinator (local queue)

TEMPLATE: copy this folder to `<repo>/tools/pipeline/` and `integrate.md` to `<repo>/.claude/commands/integrate.md`. Edit
`pipeline.json` and the marked block at the top of `integration-suite.ps1`. Also copy the skill's `scripts/` folder (with
`QuestCommon.psm1`) to the folder `quest_scripts_dir` names (default `tools/quest/`); the `unity`, `apk` and `scripts` checks call
`unity-build.ps1` and four more from there, and report INFRA when they are missing. `quest-app.json` is found by walking up from the
repository. Create the trunk branch before the first run (`git branch integration main`); `pipeline.json` ships `integration`, not
`main`, because the coordinator owns the trunk and `main` moves only with the owner's OK. Explained in
`references/parallel-development.md` (section 6, the local queue variant, and section 5, the suite).

Several implementation sessions run at once, each in its own git worktree. One session in the repository root, the
**Release Coordinator**, merges their work into the trunk branch, runs the checks the merged files can affect, and
reports back. Nothing is pushed: the queue is a set of refs in the shared repository (`queue_ref_prefix`), so worktrees
share it with no remote.

## Quest differences from the general pipeline (`app-development:parallel-development.md`)

| General pattern | Here | Why |
|---|---|---|
| Queue = `ready/<branch>` tags on origin | Local refs `<queue_ref_prefix><branch>` | Pushing needs the owner's OK |
| Coordinator owns `main` | Coordinator owns the `trunk` in `pipeline.json` | Same |
| Headless watcher runs `/integrate` | The interactive root session is the coordinator and waits on `coord.ps1 wait` | A headless Unity run can collide with an editor the owner opens; the headset needs a person |
| Workers run unit tests | Workers run only host-side checks (shadow `dotnet test`, linters); **never Unity, adb or the headset** | One Unity editor per project; a worktree has no `Library/`; the headset is the owner's |
| A batch builds a release | A batch that touches the headset app gets an APK build with the manifest and dex checks; installing it is a separate owner-approved step | |
| Contract docs edited by anyone | Coordinator-owned (`coordinator_owned`); workers write `CONTRACT_CHANGE.md` | One editor keeps docs and code strings in step |

## Files

| File | Who runs it | Does |
|---|---|---|
| `pipeline.json` | read by all | Trunk, queue prefix, state folder, Unity folder, scene to revert, scripts folder, run-log folder, check commands, coordinator-owned and shared files |
| `work.ps1` | Feature Worker | `start`, `update`, `queue [-Replace] [-Stay]`, `status`, `cancel [-Dequeue]` |
| `coord.ps1` | Coordinator | `precheck`, `list`, `dequeue`, `reject` (re-runnable), `history`, `remove-worktree`, `wait` (exit 3 = timed out, nothing changed) |
| `integration-suite.ps1` | Coordinator | Change-aware checks over a range; `-PlanOnly`, `-All`, `-SelfTest`; exit 0 passed, 1 change failed, 2 infrastructure |
| `idscan.py` | the suite | Scans added lines for private identifiers; private terms come from the git-ignored `.pipeline/private-terms.txt`; `--self-test` |
| `Pipeline.psm1` | the scripts | Shared helpers (`Invoke-Git`, `Test-Git`, `Get-PipelineContext`, queue and history helpers) |
| `integrate.md` | Coordinator | The runbook (`/integrate`) |

State lives in `.pipeline/` at the repository root (git-ignore it): `work/` (registrations), `queue/` (one record per queued
branch, `done/` after), `history.log` (`<UTC> | <branch> | <outcome> | <detail>`), `estimates.csv`, `private-terms.txt`.
Suite runs write to `run_log_dir` (outside the repository: Unity logs hold local paths).

## The suite

The rules are a table at the top of `integration-suite.ps1` (first match wins; **an unknown path runs everything**). The
shell commands of the `guard`, `host` and `shadow` checks are in `pipeline.json` (`commands`); a check with no command is
reported SKIP. The `unity` and `apk` checks call `unity-build.ps1` from `quest_scripts_dir` (`-Compile`, `-EditMode`, `-Build`) and
map its exit codes: 10 and a lock message are infrastructure, 11/12/13/15 are the change's fault. Every run also runs `idscan.py`
over the added lines. Check the rules with `pwsh -NoProfile -File tools/pipeline/integration-suite.ps1 -SelfTest`; add a
self-test case for every rule you add.

## Details worth knowing

- **Exit 2 means infrastructure everywhere:** a bad `-Base`/`-Head`, a missing tool, and a configured `guard`/`host`/`shadow` command that itself exits 2.
- **`PASSED (n skipped: ...)`:** unconfigured checks are SKIP, never PASS, and the verdict names them; tell the owner what did not run.
- **`-Paths a,b`** (comma-separated) is the form that works under `pwsh -File`; `-Paths a b` is not supported.
- **`remove-worktree`'s live-session check** reads Claude Code's own session registry (`~/.claude/sessions`). That is an undocumented internal
  (shape observed 2026-12), may change, and sees Claude sessions only; an editor or shell in the worktree is not detected. It prints a note when it cannot read it.
- **Starting workers (from one app, not re-checked since):** a phone-started session must use `claude remote-control --spawn worktree --no-create-session-in-dir`;
  without the second flag the session starts in the repository root and becomes a second coordinator. A worktree cut from `main` has not read the trunk's
  rules: `work.ps1 start` moves a branch with no commits of its own onto the trunk (`reset --keep`); re-read CLAUDE.md afterwards.
- **Self-tests:** only the suite (and `idscan.py`) carry `-SelfTest`: path rules, config keys, helpers including the timestamp round trip.
  `work.ps1` and `coord.ps1` are driven by git state, so their check is the throwaway-clone rehearsal below, not a self-test.

## PowerShell traps the scripts already handle (do not undo them)

- `Test-Git` returns a boolean from the exit code. Use it, not `Invoke-Git`, for commands whose success prints nothing:
  PowerShell turns an empty array returned from a function into `$null`, so an `Invoke-Git` result of "nothing" looks like failure.
- Collections are wrapped in `@()` and filtered with `Where-Object { $_ }` before looping.
- Scripts are ASCII and run with `pwsh` 7.4 or newer (`#Requires -Version 7.4`).
- Timestamps read back by `ConvertFrom-Json` are `[DateTime]`s: use `ConvertTo-UtcDateTime`, never `[DateTime]::Parse` (off by the zone offset outside UTC).

## Checks before trusting it

- `-SelfTest` on the suite (path rules, config keys, `Test-Git`) and `idscan.py --self-test`.
- A rehearsal in a throwaway clone: start, queue, list, precheck, reject and dequeue, without Claude.
- The first real batch with a planted failing test must be rejected with a report before a real feature goes through.
