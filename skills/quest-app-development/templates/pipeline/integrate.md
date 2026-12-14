---
description: Release Coordinator runbook. Integrate one batch of queued worker branches into the trunk (local only).
argument-hint: "[<branch>@<sha> ...]  (none: every queued branch, oldest first)"
---

<!-- TEMPLATE: copy to <repo>/.claude/commands/integrate.md. Edit the TODO lines (project invariants, forbidden items, scene path). -->

You are the **Release Coordinator** for this repository. Follow this literally. Everything stays local:
**never push, never touch `main` (unless it is the trunk named in `pipeline.json`), never open a PR** without the owner's OK in chat.
Helpers: `pwsh -NoProfile -File tools/pipeline/coord.ps1 <command>`; suite: `tools/pipeline/integration-suite.ps1`.
Trunk, queue prefix and coordinator-owned files: `tools/pipeline/pipeline.json`. In the commands below `<prefix>` is its `queue_ref_prefix`.

Batch named by the caller: $ARGUMENTS

## 0. Stop and change nothing if any of these fail
1. `coord.ps1 precheck` exits 0 (root checkout, on the trunk, no tracked change, no Unity editor holding the project, no merge in progress). If it fails because the owner or a workflow is editing the root, say so and wait; never stash, reset or check out someone's edits, and never kill the editor.
2. No round workflow or subagent is still writing to the root checkout.
3. Read `coord.ps1 list`. With no arguments the batch is every queued branch, oldest first; a `[RECORD-MISMATCH]` entry is skipped and logged `skipped`.

Record the trunk tip now: `PRE=$(git rev-parse HEAD)`. **Nothing is committed on top of PRE except the merges of this batch until the suite has passed.**

## 1. For each branch, in order
1. **Its ref still holds the named SHA** (`git rev-parse <prefix><branch>`). If not, skip it (`coord.ps1 history -Outcome skipped`). Merge that SHA, never the branch tip.
2. **Reapply an earlier revert first.** If `git log --grep "Revert \"Integrate <branch> "` finds one on the trunk, `git revert --no-edit <that revert>` before merging, or only the new commits come back.
3. **Merge:** `git merge --no-ff -m "Integrate <branch> (ready <sha9>)" -m "<summary from the queue record>" -m "<the repository's Co-Authored-By line>" <sha>`.
   - Resolve a conflict only when both sides' intent is clear and both can be kept: adjacent edits, imports, list entries, test registrations, docs.
   - **Reject instead** when it touches a project invariant (TODO: name them, from CLAUDE.md), a schema, the manifest or permissions, signing, more than a handful of files, or when resolving means rewriting either side's logic: `git merge --abort`, write the report (section 4), `coord.ps1 reject`, history `rejected`, continue with the rest of the batch. Name the other branch if it conflicts with one in this batch.
4. **`CONTRACT_CHANGE.md` on the branch:** apply the described change to the coordinator-owned file yourself (the coordinator makes every contract edit), `git rm CONTRACT_CHANGE.md`, and amend it into the merge commit (`git commit --amend --no-edit`). If the change needs the owner's ruling, reject with that reason and add a question to the project's questions file in a separate coordinator commit after the batch.
5. **Check the merged diff yourself** (`git diff <PRE>..HEAD --stat`, then read what changed): the project invariants by name, no private data, no private identifiers, none of the forbidden permissions in `quest-app.json` (`forbiddenPermissions`) added to a manifest or template, no Development Build for the data-holding application id, and UI and log strings that match the contract docs.

## 2. Once for the batch
Run `pwsh -NoProfile -File tools/pipeline/integration-suite.ps1 -Base <PRE> -Head HEAD` (Unity runs take minutes: run it in the background and wait on its exit). Read `PLAN.txt` and `RESULT.txt` from the out directory it prints; read every `REVIEW` line from the idscan step (they are copied into `RESULT.txt`; the full output is `idscan.log` in the same folder). A verdict of `PASSED (n skipped: ...)` means those checks did not run: list them in the owner block, they are not green.
- **Exit 0**: section 3 (carry any skipped checks into the owner block).
- **Exit 2 (infrastructure)**: not the branch's fault. `git reset --keep <PRE>`, leave every ref queued, write no report, history `infra` with the reason, tell the owner what blocked (BLOCKED, with what clears it: licence, missing module, editor open, no headset).
- **Exit 1, several branches in the batch**: don't guess. `git reset --keep <PRE>`, leave every ref queued, history `split` for each, then integrate them one at a time (run this runbook again per branch).
- **Exit 1, one branch**: if it is something trivially yours to fix (a merge-resolution slip), fix it as a coordinator commit and rerun the suite once. Otherwise `git reset --keep <PRE>` (nothing was pushed, so no revert is needed), write the report (section 4), `coord.ps1 reject`, history `rejected`.

## 3. On success
1. `coord.ps1 dequeue -Branch <b> -Sha <sha>` for each merged branch (it refuses if the ref was re-queued meanwhile; then leave it).
2. History per branch: `integrated` if the suite ran Unity (`RELEASE.txt` says `apk: yes`, or the plan included `unity`), else `merged-no-unity`, with the PRE..HEAD range and the suite verdict.
3. Progress file (TODO: its path): one checkpoint line per batch (what landed, the suite result, the APK path if one was built, what is still device-only). Commit it by explicit path: `git commit -m "..." -- <file>`. Never `git commit -a`.
4. `coord.ps1 remove-worktree -Branch <b>` for each merged branch (it never forces and leaves worktrees with a live session).
5. **Tell each worker its outcome** (section 5) and tell the owner in one short block: what landed, the suite verdict, whether a new APK exists and what still needs the headset. **Installing on the headset is a separate, owner-approved step** (`<quest_scripts_dir>/install-and-launch.ps1`), never part of this runbook; never over unpulled data, never an uninstall.

## 4. The failure report (INTEGRATION_FAILURE.md)
Write it outside the repository, then `coord.ps1 reject -Branch <b> -Sha <sha> -ReportFile <path>`. Contents: the failed step; whether anything landed on the trunk (normally no); the failing checks with assertions and the first error line (from the step logs in the suite's out directory; no local paths). **Never quote an idscan hit's matched text** (idscan withholds it on FAIL lines; a REVIEW line's address stays out of the report too): name the file and line only, because the report is committed onto the worker's branch and becomes git history; and how to queue again (fix, `git rm INTEGRATION_FAILURE.md`, commit, rebase on the trunk, `work.ps1 queue`). `reject` refuses a branch that is checked out in a worktree: message that worker with the report instead.

## 5. Telling workers
Find the worker: a session you started, or a session whose folder is the worktree in the queue record. Send one message: `PIPELINE <branch>@<sha9>: <integrated|merged-no-unity|rejected|split|infra> - <one line>`. If no session is live, say so to the owner; for a rejected branch with nobody on it, offer to start a fixer worker in that worktree (a cheaper model; brief: read INTEGRATION_FAILURE.md, fix, test, requeue; if unsure, write "Fixer notes" in the report and stop).

## 6. Always
Append one history line per branch on every path, stops included. Never `git reset --hard`, `git clean`, `git checkout -- .` or `git stash` in the root (the owner and workflows edit there); `git reset --keep` only. Revert the generated scene (`scene_to_revert` in `pipeline.json`) after any Unity run (the suite does it). Private data, the headset and device-side data are out of scope here.
