# Working on this skill

This skill is the Meta Quest / Horizon OS half of a pair. The platform-neutral process (calibration, the
interview method, the phases and gates, the audit method, subagent patterns, parallel Feature Workers with
one Release Coordinator, context economy, release discipline) lives in
[`app-development`](https://github.com/pdrakeweb/app-development-skill), which this plugin requires. The
Android skill, [`android-app-development`](https://github.com/pdrakeweb/android-app-development-skill), is
the model for structure and tone.

- **Put a lesson where it is true.** If it would hold on Android, the web or any other platform, it is a
  change to `app-development`, not here. A command, tool, version, number or trap that only means something
  for a Quest headset, Unity, the Meta SDKs or this Windows toolchain stays here. If the lesson is Meta SDK
  API detail that a Meta `hz-unity-*` skill already owns, point to that skill instead of copying it.
- **Files here with the same name as one there are overlays.** They open with "Overlay for
  `app-development:<file>.md`. Read that first; this file adds only what is Quest-specific." and keep the
  general file's `## N` / `## Phase N` numbers, so `§N` means the same topic in both. Add sections without
  renumbering (`5c` after `5b`).
- **Pointers into the other skill are written `app-development:<file>.md` (and ` §N`).** Pointers within
  this skill are `references/<file>.md` (and ` §N`), `scripts/<name>` and `templates/<path>`. The validator
  checks all of them. It checks the `app-development` ones against the release pinned in
  `.github/workflows/validate.yml` and `release.yml` (`ref: vX.Y.Z`); locally it uses
  `APP_DEVELOPMENT_SKILL_DIR=<path>/skills/app-development` or a sibling checkout at
  `../app-development-skill`. When `app-development` releases a version you need, move that pin and the
  `dependencies` range in `.claude-plugin/plugin.json` and `marketplace.json` together.
- **Label confidence.** A fact checked on a build says so and carries a date if it can go stale. A fact
  never checked on a headset is marked **UNVERIFIED on device**, with what would verify it. Do not promote a
  lesson from one app to a rule without saying it came from one app.
- **Privacy is a release gate.** No people's names, host names, user paths, emails, IP or MAC addresses,
  serials, Wi-Fi names, or house details, and never the reference app's code name. Use `<app>`, `<TAG>`,
  `com.example.app`, and the documentation ranges `192.0.2.x` and `02:00:00:00:00:00`. The validator
  greps for IPv4 and MAC addresses, Windows and Unix user-directory paths and the code name; people's names, host
  names, emails, serials, Wi-Fi names and house details are a manual review step. **Why:** the reference app scans a home; its data and identifiers are a household's.
- **Scripts are PowerShell 7 and ASCII-only,** each with `-SelfTest` and an exit-code table in its header,
  configured through a project's `quest-app.json` (`templates/quest-app.json`). **Why:** Windows PowerShell
  5.1 misreads a UTF-8 file without a BOM, and a self-test is the only check CI can run with no headset.
- **claude.ai uploads have no dependency mechanism**, so a release note here must say that
  `app-development.zip` has to be uploaded too.
- **Validate before you commit:** `bash tools/validate-repo.sh`.

## Tag a new version for every merge

**Every time a PR or branch is merged into `main`, or the skill's abilities change significantly in any
other way, release a new version.** Do it in the same sitting: the merge isn't finished until its tag is
pushed. **Why:** people install tagged releases, so an untagged change never reaches them, and two different
copies can carry the same version number.

1. **Update `main`** and find the last version: `git fetch origin --tags`, then
   `git tag --list 'v*' --sort=-v:refname`.
2. **Pick the level, then the version** (Release levels, below). If `main` already declares a version higher
   than the last tag, use that.
3. **Set it in both places** if it isn't there yet: `version:` in
   `skills/quest-app-development/SKILL.md` and `"version"` in `.claude-plugin/plugin.json` (also
   `metadata.version` in `marketplace.json`). Commit to `main` as `Release vX.Y.Z`. Leave the version alone
   in feature branches: two branches that both change it conflict.
4. **Validate:** `bash tools/validate-repo.sh`. Don't tag if it fails.
5. **Push `main`, then tag that commit:** `git push origin main`, `git tag vX.Y.Z`,
   `git push origin vX.Y.Z`.
6. **Check that it was published:** `gh run list --workflow release.yml --limit 1`, then
   `gh release view vX.Y.Z`. The workflow refuses a tag that disagrees with `SKILL.md`.
7. **Lead the release notes with the level and why:** `gh release edit vX.Y.Z --notes` with a first line
   like `Minor: new section 4 in meta-sdk-gotchas.md (depth timing)`, then one bullet per change, then the
   install text the workflow wrote.

- **One version per merge.** When several PRs are merged together, they share one version, tagged after the
  last.
- **Never move or reuse a pushed tag.** Fix the problem and release the next version.
- **When the owner asks for a merge, that includes its tag.** It doesn't include merging anything else.
- **A tag doesn't update the copy on claude.ai.** Tell the owner that the new zip, attached to the GitHub
  release, still has to be uploaded there (README, "Installing").
- **Re-verify the pins first** when a release is more than a few weeks after the pins' date
  (`references/platform-currency.md`): a stale pin table is the commonest reason a Quest skill misleads.

## Release levels

The same rubric as `app-development` (its `CLAUDE.md`, "Release levels"), with Quest's own rows. The level
comes from everything merged since the last tag, judged as one change; the first row that matches wins.
**Why:** a version should say what changed for the person installing it.

| Level | Version | When (any one is enough) |
|---|---|---|
| **Major** | `X.0.0` | Something that depends on the skill breaks or must change: a reference file or script renamed or removed, or a `## N` section renumbered; a script's parameters, exit codes or output, or the shape of `quest-app.json`, changed incompatibly; the required phases or gates reordered or changed in meaning; the `app-development` floor raised across one of its majors. Or the owner calls it. |
| **Minor** | `X.Y.0` | The skill does something new, or its advice changes what an agent does: a new reference file, a new numbered or lettered section, a new script or template, a new or changed rule, gate or default, a changed pin (Unity, Meta XR, OpenXR, API levels). The `app-development` floor raised within its major. 300 or more changed lines under `skills/`. Ten point releases since the last minor. Or the owner calls it. |
| **Point** | `X.Y.Z` | Everything else: typos; wording, examples and evidence that don't change what an agent does; the README; the validator, build and CI. |

- **Several merges released together** share one version, at the highest level among them.
- **The patch number counts point releases** since the last minor, so a patch of 10 makes the next release a
  minor.
- **1.0.0:** the next major-level change releases as `1.0.0`, or sooner if the owner calls it. Until then
  the skill is a draft from one project, and a major is cheap.
- **Raising the `app-development` floor** changes four places together: the dependency in
  `.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`, and the `ref:` the release and
  validate workflows check out.
- **The owner's word wins,** but a point never covers a major-level change.
