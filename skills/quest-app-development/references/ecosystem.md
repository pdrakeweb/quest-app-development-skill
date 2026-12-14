# The Meta Agent-Skill Ecosystem

Meta publishes agent skills for Unity on Quest (`hz-unity-*`) that carry SDK API detail which goes stale within weeks of
each Horizon OS release. This skill does not copy that detail; it routes to it. This file says what each Meta skill
covers, when to load it, how to install a copy safely, where this skill's rules win over theirs, and which primary
sources and samples are worth reading.

**Contents**

- [1 · The rule: defer for API detail, win on tooling and privacy](#1--the-rule-defer-for-api-detail-win-on-tooling-and-privacy)
- [2 · What each Meta skill covers](#2--what-each-meta-skill-covers)
- [3 · Routing by phase](#3--routing-by-phase)
- [4 · Installing the skills safely](#4--installing-the-skills-safely)
- [5 · Where this skill overrides theirs](#5--where-this-skill-overrides-theirs)
- [6 · Primary sources](#6--primary-sources)
- [7 · Samples worth reading](#7--samples-worth-reading)
- [8 · Keeping this file honest](#8--keeping-this-file-honest)

The pin set the skills must agree with is in `references/platform-currency.md`. The licence and data stance behind section 5
is in `references/engine-and-licensing.md` §7.

---

## 1 · The rule: defer for API detail, win on tooling and privacy

**For any question about what a Meta or Unity XR class does, which property to set, or which component to add: load the
matching Meta skill (section 2) and follow it.** It was written against Meta's source and is updated with it.

**For how the project is built, installed, tested, kept private and run by several workers: this skill wins.** The Meta
skills assume a developer at a desk with Meta's own CLI, MCP servers and Editor AI tools switched on, and a headset that
holds nothing private. This skill's build wrapper, install script, manifest gate and data rules exist because those
assumptions fail for a data-holding app (section 5).

**When a Meta skill and a number in this skill disagree on a version or an API fact, the primary source wins** (the
package's own `package.json` and source, `references/platform-currency.md` §2). Then fix whichever file was wrong.

**Why:** Meta's detail rots quickly, so copying it into this skill would make this skill wrong in a month. Meta's process
assumptions are not safe for private data, so deferring to them without a filter would break the project's rules.

---

## 2 · What each Meta skill covers

These are the seven skills from Meta's `agentic-tools` repository (Apache-2.0, tag v1.12.0, 2026-12-12) that fit a Unity
app on Quest. The repository holds 44 skills in all (tree read 2026-12-13). Other Unity ones exist (interaction SDK,
TextMesh Pro resources, placement, device readiness, project analyzer, platform SDK, `hz-unity-vr-game-*`, face tracking,
FBX import), as do skills for the Spatial SDK, WebXR, Godot, the XR simulator, store tasks and native Android. This
skill does not use them unless a feature needs one.

| Skill | Load it when | It covers | It does not cover |
|---|---|---|---|
| `hz-unity-build-deploy` | A batchmode or CLI build fails, the Editor has the project open, or you are reading an `Editor.log` error | Reading `m_EditorVersion` and the package id, Unity CLI preflight and module install, minimal APK build method, open-Editor detection, install, launch, a logcat loop, an install-error table, the log patterns to search first | Licence activation, privacy gates, the manifest and dex checks, the pull ledger. Use `scripts/unity-build.ps1` and `scripts/install-and-launch.ps1` instead of its install step |
| `hz-unity-meta-core-sdk` | Setting up or changing `OVRCameraRig`, `OVRManager`, `OVRProjectConfig`, passthrough, hand tracking, anchors, Scene API, boundaryless mode, `OVROverlay`, controller input, the Project Setup Tool or manifest generation | The rig hierarchy, feature flags, the rule that serialized fields change through `SerializedObject` and not reflection, regenerating the manifest after any `OVRProjectConfig` or `OVRManager` feature change, one reference file per feature | OpenXR setup by code in batchmode, post-edits and asserts on the manifest, the "Auto" INTERNET trap (`references/project-setup-and-build.md`) |
| `hz-unity-meta-mixed-reality-utility-kit` | Any feature that reads the real room: rooms, furniture and anchors, spawning on surfaces, world lock, environment raycast, scene navigation, relighting, QR and keyboard tracking, room sharing | The MRUK object model, enums and loading, `FindSpawnPositions`, `EffectMesh`, `EnvironmentRaycastManager`, `PassthroughCameraAccess` in MRUK, editor testing with a prefab room, how to locate the package source | The traps measured on a build (singleton, `requestSceneCaptureIfNoDataFound`, world-lock side effects, JSON frame and enum traps, 210 limits). Those are in `references/meta-sdk-gotchas.md` |
| `hz-unity-passthrough-camera-access` | Feeding the RGB camera frames to computer vision or ML, or turning a detection into a 3D ray | Prerequisites (OS SDK level >= 74, Quest 3 and 3S only), the Camera2 route, known issues, principal-point-offset projection, detection bounding boxes. It is distinct from Media Projection, which is for casting | Privacy and storage of the images, one-instance rules and polling traps (`references/meta-sdk-gotchas.md`, `references/permissions-and-data.md`) |
| `hz-unity-meta-quest-ui` | Building a world-space `Canvas`, TextMesh Pro text, buttons, sliders or a HUD | Canvas creation, the 0.001 canvas scale, minimum element sizes, font sizes, spacing, colours, validation steps, Interaction SDK wiring, "buttons work in the Editor but not on the device" troubleshooting | Wearer comfort and safety, wording, the auto-pause table, panel placement rules (`references/headset-ux.md`) |
| `hz-unity-code-review` | Reviewing Unity C# or project settings for Quest, or diagnosing a Quest performance problem | URP, Vulkan, single-pass multiview and linear colour checks, draw-call and triangle starting ranges for Quest 2 and Pro versus Quest 3 and 3S, GC patterns, `Update` misuse, `Camera.main`, `Find` in hot paths, physics and audio settings | Measuring frame time on a headset, IO and readback stalls, crash-safe recording (`references/performance-and-stability.md`) |
| `hz-unity-sdk-upgrade` | Moving between Meta XR package versions, from Oculus Integration to `com.meta.xr` packages, or fixing compile and runtime errors after an upgrade | An evidence-driven runbook: inventory, a single checklist, compile after each slice, and the rule that package resolution and a clean compile are checkpoints, not proof the app works. Treats the Meta package version, the native OVRPlugin version, the Unity editor and the XR provider as four separate axes | Re-running the manifest and dex gate afterward, and re-reading which permissions Development Builds inject (`references/platform-currency.md` §6) |

Meta's skills also name sibling skills that are **not** in the set above and were not installed: `hz-vr-debug`,
`metavr-cli`, `hz-api-upgrade` (non-Unity upgrades), `hz-unity-tmp-resources`, `hz-unity-placement`,
`hz-unity-meta-interaction-sdk`, `hz-xr-simulator-install-and-configure` and `unity-cli`. If a Meta skill says "see
`<sibling>`" and it is absent, say so and continue with the primary sources in section 6. Decide per project whether to
add one; `metavr-cli` is excluded by section 5. **`hz-unity-meta-quest-ui` is incomplete without
`hz-unity-tmp-resources` (it sends you there first; without it text can render pink) and `hz-unity-meta-interaction-sdk`
(owner of the Quick Actions and interactive wiring APIs):** add those two if the app has interactive UI.

---

## 3 · Routing by phase

| Phase (`app-development:lifecycle.md`) | Quest question | Load |
|---|---|---|
| 0 Interview, 1 Spec | Which sensors exist, on which headsets, behind which permission | `hz-unity-meta-core-sdk` (feature list), `hz-unity-meta-mixed-reality-utility-kit`, `hz-unity-passthrough-camera-access` (prerequisites only) |
| 1b Design | World-space UI sizing and interaction | `hz-unity-meta-quest-ui`, then `references/headset-ux.md` |
| 2 Plan | Feasibility probe contents | The skill for each sensor the probe exercises |
| 3 Implement | Rig, manifest, MRUK, camera access, UI | The matching skill; `references/meta-sdk-gotchas.md` for the traps |
| 3 Implement (build fails) | Compile, Gradle or batchmode failure | `hz-unity-build-deploy` for the first-error method; `scripts/unity-build.ps1` for the run |
| 5 Audit | Performance and VR pitfalls | `hz-unity-code-review` as one input, then `references/performance-and-stability.md` |
| 6 Release, SDK bump | Package upgrade | `hz-unity-sdk-upgrade`, then re-run the artifact gate |

Load one or two skills at a time. Each `SKILL.md` links reference files; read only the one for the feature in hand.
Do not read a whole skill to answer a one-line question: use the quick-reference table at the top of the MRUK and core SDK
skills, then open the package source (section 6).

---

## 4 · Installing the skills safely

Install the seven skills as **user-level pinned copies**, not through a plugin route, then edit each copy.

```powershell
git clone --depth 1 --branch v1.12.0 https://github.com/meta-quest/agentic-tools.git
```

Copy only the seven `hz-unity-*` folders (they sit under `skills/` in the clone) into the agent's skills directory, and
record the tag and commit (v1.12.0 was commit `fa4da783`) in the project instructions. Then, in each copy:

1. **Delete the `allowed-tools` grant** from the front matter. It pre-approves commands the owner has not seen.
2. **Add a local install note** directly under the front matter. It lists the overrides in section 5, says that the note wins
   on any conflict, and names the project's own deploy script. A template:

```markdown
> **Local install note (modified copy).** Meta agentic-tools v1.12.0, Apache-2.0, installed <date> as reference guidance.
> `allowed-tools` removed. Where this skill conflicts with this note, the note wins:
> - Never run `npx -y metavr`, `metavr init`, `metavr mcp`, `metavr skills install`, `metavr auth login`, `metavr store`
>   or `metavr tools install`. Never enable a Meta MCP server, the Editor AI Tools panel, XR Operator or the AI Agent
>   Bridge. If `metavr` is absent, use plain `adb` and the project's scripts.
> - Headset data stays home: do not bring screenshots, recordings, pulled files, UI dumps or logcat that holds the
>   owner's data into the conversation unless the owner approves that specific file in chat.
> - Deploy with `scripts/install-and-launch.ps1`. Never `adb uninstall` or `pm clear`. Never build the data-holding app
>   as a Development Build.
```

**Why not the plugin route:** the repository is also a Claude Code plugin marketplace. That route auto-starts an
**unpinned** `npx -y metavr mcp server`, which can pull headset screenshots, logcat and files into the model's context,
downloads a binary, accepts Meta's SDK licence and sends telemetry that cannot be turned off. Plain copies of Markdown
carry none of that. A copy also does not change when the upstream repository does, so the pin means something.

**Why edit the copies:** the upstream steps are written for a developer who accepts the tooling. A note at the top is
the cheapest way to make an agent that follows an upstream step stop before it breaks a project rule.

**Check after installing:** search the copies for `metavr` and read each hit once. Steps that run `metavr` (the device
list, install, log and GPU-metric commands in `hz-unity-build-deploy` and `hz-unity-code-review`) have a plain `adb`
equivalent; use that, or the project script. `metavr docs search` steps (in `hz-unity-meta-core-sdk` and
`hz-unity-sdk-upgrade`) have no `adb` equivalent: use Meta's developer-centre pages and the package changelog instead, as
`hz-unity-sdk-upgrade` itself allows.

---

## 5 · Where this skill overrides theirs

| Upstream step | Do this instead | Why |
|---|---|---|
| `metavr ...` anywhere (device list, install, logs, screenshots, UI dump, docs search, store) | Plain `adb` and `scripts/`. Meta's developer-centre pages and the package source for docs | The CLI is networked, telemetry cannot be switched off, and screenshots, logs and UI dumps put a household into the conversation |
| Enable the Meta MCP server, Editor AI Tools panel, XR Operator or AI Agent Bridge | Do not | They add agent bridges and network surface; XR Operator comes with media projection and `debuggable` |
| Build as a Development Build | A non-Development build; a distinct `.dev` application id for desk-only debugging. Scrub DevAgent settings on every build | Core SDK 210 injects XR Operator into Development Builds only, but writes the DevAgent LAN address and token on every build, release included (`references/engine-and-licensing.md` §8) |
| `adb uninstall`, `pm clear`, or a fresh install to "reset" | `scripts/install-and-launch.ps1` (`install -r` only), and pull data first | Uninstall deletes the data on the headset, including unpulled sessions (`references/permissions-and-data.md`) |
| Drive the Editor through the `unity` CLI bridge and one-shot scripts | Batchmode with `scripts/unity-build.ps1` and idempotent editor setup code; use the bridge only on the owner's say-so | The bridge needs an extra package and an open Editor; it is Unity's tool, not Meta's, and has Windows caveats (`references/toolchain-windows.md`) |
| Find the Editor path and licence by trying a build | `scripts/quest-preflight.ps1`; a missing licence is BLOCKED and a human activates it | Agents never sign in or activate a licence (`references/engine-and-licensing.md` §3) |
| Accept the Project Setup Tool as the setup | Apply the same rules by code and assert them; have a human run the tool once and record the result | The reference project never ran Meta's tool; whether it completes in batchmode is UNVERIFIED (`references/platform-currency.md` §3) |
| Use Meta sample code verbatim | Cite the package file and line; do not paste more than one line into a public repo | Oculus SDK License (`references/engine-and-licensing.md` §5) |

Everything else in the Meta skills (API names, component wiring, sizing tables, review checklists) is safe to follow as
written, subject to the primary-source rule in section 1.

---

## 6 · Primary sources

Prefer these over any blog, forum thread or this file.

| Source | Use it for |
|---|---|
| The installed package source: `Library/PackageCache/<name>@<hash>/`, found through `Packages/packages-lock.json` | The ground truth for any Meta or Unity XR API at the pinned version. Cite `file:line`; never paste more than a line into a repo. To locate MRUK, search for `**/com.meta.xr.mrutilitykit*/Core/Scripts/MRUK.cs` |
| `https://npm.developer.oculus.com` (Meta's package registry; `npm view <pkg> unity unityRelease dependencies --json --registry <url>`) | Minimum editor and dependencies of every Meta package (`references/platform-currency.md` §2) |
| `https://packages.unity.com` | Unity XR package versions and dependencies |
| `https://services.api.unity.com/unity/editor/release/v1/releases?stream=LTS&order=RELEASE_DATE_DESC` and `https://unity.com/releases/unity-6-releases` | Editor patches, changesets, support end dates |
| `https://developers.meta.com/horizon/documentation/unity/unity-openxr/` | Meta's OpenXR-on-Unity setup page. Its "recommended" OpenXR version has been stale; take versions from `package.json` |
| `https://developers.meta.com/horizon/resources/permissions-review-required/` | Which permissions Meta reviews for store distribution |
| `https://developers.meta.com/horizon/policy/data-use/` | Developer Data Use Policy (camera images are Device User Data; `references/engine-and-licensing.md` §9) |
| `https://developers.meta.com/horizon/blog/meta-quest-apps-android-14-march-1` | Android target-level requirement for store apps |
| `https://github.com/meta-quest/agentic-tools` (tag v1.12.0) | The skills in section 2 |
| `https://developers.meta.com/vr/llmstxt/essentials/metavr-overview.md` | What the Meta VR CLI does and sends, so the owner can decide with facts |

Each page is a snapshot of the day it was read. Record the read date next to any fact copied from one.

---

## 7 · Samples worth reading

Read, do not copy. Check each repository's own `LICENSE` against its README before reusing any file
(`references/engine-and-licensing.md` §6).

| Sample | What it is good for | Licence note |
|---|---|---|
| `oculus-samples/Unity-MRUtilityKitSample` | A combination Meta builds itself: Unity 6000.0.66f2, openxr 1.16.1, meta-openxr 2.4.0, management 4.5.3. The fallback pin set when the primary set blocks. MRUK usage patterns | MIT per the repository; confirm the README against `LICENSE` |
| `oculus-samples/Unity-DepthAPI` | The Depth API wiring and occlusion setup. It targeted Unity 6000.3.10f1 with Core SDK 210 when read on 2026-12-12 | Depth and Meta files are under the Oculus SDK License |
| `oculus-samples/Unity-PassthroughCameraApiSamples` | The permission request, camera start and pose handling | Licence not declared by GitHub (NOASSERTION, read 2026-12-13): reference only; read its `LICENSE` and file headers |

Existing community scanners and capture apps are useful for ideas. Several have camera components with no licence at all,
and some are dormant. Treat "reference only" as the default until the licence audit is done.

---

## 8 · Keeping this file honest

- Meta's skills change with each SDK release. Re-read the seven descriptions when the pin set moves
  (`references/platform-currency.md` §6) and update section 2.
- **UNVERIFIED:** the skill list above was read from copies installed on 2026-12-12 (agentic-tools v1.12.0). Skills added
  after that tag, and the contents of the reference files that were not opened in detail (hand tracking, boundaryless, `OVROverlay`,
  Scene API), are not described here. Open them when a feature needs them. For spatial anchors,
  `hz-unity-meta-core-sdk` ships a spatial-anchors reference file (it exists in the local copy; this skill's anchor traps
  are in `references/meta-sdk-gotchas.md` section 8).
- If a Meta skill gains a step that runs a networked tool, add it to the section 5 table rather than trusting the local
  note to catch it.
