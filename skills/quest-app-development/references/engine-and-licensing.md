# Engine Choice and Licensing

The engine choice gates all headset work, and licences are human decisions that an agent can block on but never settle.
This file covers which engine to pick and when, the Unity Personal eligibility ruling, who activates a licence, what
Meta's SDK licence lets you commit to a public repository, how to check reuse licences of samples and existing apps,
and where Meta's own agent tooling is allowed.

**Contents**

- [1 · Engine options](#1--engine-options)
- [2 · Unity Personal eligibility is the owner's ruling](#2--unity-personal-eligibility-is-the-owners-ruling)
- [3 · Licence activation is a human step](#3--licence-activation-is-a-human-step)
- [4 · Secrets that must never enter git](#4--secrets-that-must-never-enter-git)
- [5 · Meta SDK licence boundaries for open-source repos](#5--meta-sdk-licence-boundaries-for-open-source-repos)
- [6 · Reuse licences of samples and existing apps](#6--reuse-licences-of-samples-and-existing-apps)
- [7 · Meta's agent tooling: what it is, and the default stance](#7--metas-agent-tooling-what-it-is-and-the-default-stance)
- [8 · Development builds](#8--development-builds)
- [9 · Meta's data policy for camera images](#9--metas-data-policy-for-camera-images)

The pin set is in `references/platform-currency.md`. The Meta skills that cover SDK API detail are in
`references/ecosystem.md`.

---

## 1 · Engine options

This skill is written for **Unity 6 + Meta XR SDKs + OpenXR**, because that is the path with the most documentation,
Meta agent skills and samples. State the choice in the spec and ask the owner before assuming it
(`references/intake-interview.md`).

| Engine | Fits when | Costs | Status here |
|---|---|---|---|
| **Unity 6 + Meta XR SDK + OpenXR** | Mixed reality with scene, depth or passthrough camera; anything that wants Meta's samples, MRUK and Meta's Unity agent skills | A licence ruling (section 2); Windows build host with a large Unity install; slow single-instance batch builds | The whole skill. Verified end to end (build, not device) |
| **Meta Spatial SDK** (Kotlin, Android-native) | Panel-style or light 3D apps by an Android team that does not want an engine; reuses Android tooling | Smaller sample base; different toolchain, so most of this skill's build chapters do not apply, though the `android-app-development` skill does | **UNVERIFIED**: not built in the reference project. Costed alternative only |
| **Godot 4 + OpenXR** | Open-source engine, no licence question, small apps | Meta-specific features (scene, MRUK, passthrough camera) come from community plugins; fewer references | **UNVERIFIED**. Alternative if Unity terms block the project |
| **Native OpenXR** (C++/Android) | Maximum control, no engine | Most work by far; every Meta extension is yours to wire | **UNVERIFIED**. Alternative only |
| **WebXR / Immersive Web SDK** | Browser-delivered experiences | Not an installable app; scene and camera access limited | Out of scope. Meta ships a separate `hz-iwsdk-webxr` skill (and `hz-spatial-sdk`, `hz-godot-vr-on-xr-simulator` for the Spatial SDK and Godot rows above), none installed here (`references/ecosystem.md`) |

**Rule: do not plan against an engine whose licence is unresolved.** Settle section 2 before scaffolding, because the
first plan in the reference project assumed Unity Personal was ineligible, paused all headset work, and a debate was
run on the wrong premise before the owner ruled. One early question would have avoided both.

---

## 2 · Unity Personal eligibility is the owner's ruling

Unity's terms, read 2026-12-12 (Editor Terms of Service, last updated 2026-11-16; product page unity.com/products):

- Unity Personal is described as being **for gaming and entertainment applications only**, and **"Industry customers may
  not use Unity Personal."**
- The Editor Terms define an Industry Customer as any use not solely for games or entertainment, and **Unity decides
  Industry status at its sole discretion.**
- No carve-out was found for a hobbyist, an individual or an open-source project. A non-game tool (a scanner, a
  measuring tool, a utility) can be classed as Industry use even when one person builds it.
- Runtime distribution for Industry customers (Terms 2.2.1) needs fees and express authorisation.

The thresholds on revenue or funding that separate Personal from Pro were **not captured** in the reference project's
sources. Read the current terms and write the number into the ruling.

**What to do:**

1. **Ask the owner at intake**, in plain words: is this a game or entertainment app, or a tool? Is it for you, a few
   people, or the public? Is there revenue or funding? (`references/intake-interview.md`.)
2. **Do not decide it.** Present the quoted terms above (re-read them first: they change), the options and costs, and
   ask for a ruling. "You choose" is not a legitimate answer to this question, because Unity, not the owner or you,
   decides Industry status.
3. **Record the ruling** in a decision file: date, the owner's words, the quoted clauses, the terms' last-updated date,
   and what would reopen it.
4. **Add "re-read Unity's current terms" to the pre-publication checklist.** Risk is highest when a public APK is
   distributed. A ruling of "personal non-commercial use" made for a private build does not obviously cover a
   public release.

Costed alternatives, as quoted 2026-12-12 (prices change; re-quote before presenting): Unity Pro from about $2,310 a
year; Unity Industry about $4,950 a year per seat, with a 30-day trial (whether the trial terms cover this use was
**unverified**). Unity's product page (unity.com/products, read 2026-12-13, re-read before relying on it) adds a
condition for Pro: "Industry customers may only use Unity Pro or Unity Enterprise if your total finances do not exceed
$1,000,000 USD." Above that an Industry customer needs Unity Industry. The non-Unity routes in section 1 avoid the
licence question. Present the options and ask the owner; do not decide.

**Why:** the ruling in the reference project was "personal, non-commercial, open source, so Personal", made by the
owner after the plan had already stalled on the wrong assumption. The answer was easy once asked and expensive when
assumed.

---

## 3 · Licence activation is a human step

Unity install and licence activation are **identity steps owned by a person**. An agent never signs in to Unity Hub,
never accepts terms, never enters credentials, never passes licence arguments to the editor, and never "activates" or
"returns" a licence to get a build going. If the editor reports no licence, report it as BLOCKED with the human steps
and wait.

Human steps for a Personal licence: Unity Hub > Settings (Preferences) > Licenses > Add > Get a free personal licence.
Hub installs editors and modules too (`references/toolchain-windows.md` has the module list and the Visual Studio and
reboot trap).

**Detect state without activating anything.** Newer Hub builds keep the licence in the Hub licensing client and write
no `.ulf` file, so a file-presence check alone gives false negatives. Strongest evidence first:

| Check | Evidence |
|---|---|
| Editor log (strongest) | A line matching `^\s*Product: Unity (Personal\|Pro\|Plus)` in a recent batch log. A log older than about 14 days is **no evidence** |
| Entitlement file (weaker; seen on one machine, doc-cited) | `Test-Path "$env:LOCALAPPDATA\Unity\licenses\UnityEntitlementLicense.xml"` prints `True`. A licensed machine was also seen compiling with neither this file nor a `.ulf` |
| Legacy file (older Hub, weaker) | `%ProgramData%\Unity\Unity_lic.ulf` |
| Missing licence | Log matches `No valid Unity Editor license\|Unity has not been activated\|no valid license\|License is not active` |

`scripts/quest-preflight.ps1` tests the entitlement file and the legacy `.ulf` (a bare `licenses` directory is ignored,
because a leftover directory proves nothing) and reads the newest editor log. **A log that reports no valid licence
wins over any file.** With no file and no recent log showing a licence group, it reports BLOCKED "unknown" (exit code 10
in the scripts); that means no evidence, not proof of no licence, and re-running `scripts/unity-build.ps1 -Compile`
writes a fresh log. A preflight exit 0 does not mean ready: read the BLOCKED lines or use `-Strict`.

**CI.** GitHub-hosted runners can build only the engine-free parts (the shadow dotnet project in
`references/project-setup-and-build.md`). Building the Unity project in CI needs the owner's licence or credentials as
secrets, and **never a self-hosted runner on a public repository**.

**Android and JDK licences** (SDK licence agreements) are also accepted by a person, in Hub or `sdkmanager --licenses`,
with the person's approval.

**Why:** licence terms bind the owner, not the agent; and batchmode fails opaquely with no activated licence, so the
check has to be explicit.

---

## 4 · Secrets that must never enter git

Block these in a pre-commit and CI guard run over all tracked files:

| Pattern | What it is |
|---|---|
| `*.ulf`, `*.alf` | Unity licence and activation request files |
| `.keystore`, `.jks`, `.p12`, Java keystore magic bytes | Android signing keys |
| PEM private keys (`-----BEGIN ... PRIVATE KEY-----`) | Any private key |
| Meta or Unity tokens, `cloudProjectId`, organisation ids | Found in generated settings assets |

Back up keystores outside the repo. Scan generated Unity assets before the first commit (`ProjectSettings`,
`Assets/Resources/*Settings.asset`, Meta runtime settings) for user names, absolute paths, LAN addresses and tokens
(`references/permissions-and-data.md` has the ignore list and the guard).

**Why:** a public repo leaks a key or licence file permanently; and a signing-key change later forces an uninstall that
deletes data on the headset (`references/releasing.md`).

---

## 5 · Meta SDK licence boundaries for open-source repos

Meta's package source, MRUK fixtures and Meta's sample code (Depth API, Passthrough Camera Access samples) are under the
**Oculus SDK License**. They are not open source.

| Do | Do not |
|---|---|
| Cite package code as `package@version file:line` | Commit Meta package source, MRUK fixture rooms or Meta sample code to a public repo |
| Quote at most **one line** from a package | Paste larger excerpts into docs, comments or issues |
| Isolate any sample-derived code under a `ThirdParty/` folder with its original header and licence | Mix sample-derived code into your own files |
| Write "for Meta Quest" only as a compatibility statement | Use "Quest" without "Meta" in a product name, or imply endorsement |
| Keep a guard rejecting package content, keystores, licence files and files over a size cap | Rely on review to catch it |

Read the package source from `Library/PackageCache/<name>@<hash>/` (located through `packages-lock.json`) to verify an
API, and keep `Library/` out of git. A sample repository's own licence can differ from the files inside it: Meta's MRUK
sample repository is MIT, but verify its README against its LICENSE and check each file's header.

**Why:** a public repository must not redistribute proprietary SDK files, and an annotation of "verified:
<package> <file>:<line>" proves the check without copying anything.

---

## 6 · Reuse licences of samples and existing apps

Before copying any code, check **each file's licence**, not the repository's:

1. Read the repository `LICENSE` and every source header you will reuse.
2. Check binary components separately: an app's code can be MIT while its bundled camera AAR has no licence at all.
3. Check whether the code includes Meta files, which are under the Oculus SDK License even when the app is MIT.
4. Check whether the project is maintained. A dormant project has no one to answer a licence question.

In the reference project's survey (2026-12-12): one existing Quest room scanner was MIT (v1.5.0); another's app code was
MIT but its camera AAR had no licence, its depth and Meta files were under the Oculus SDK License, and it was dormant.
The original spec had said existing apps were closed source; the check found that stale.

**Default: reference-only use** (read, learn, cite) until a licence audit says copying is allowed. Never paste Meta SDK
source verbatim into a public repo.

---

## 7 · Meta's agent tooling: what it is, and the default stance

Meta ships agent tooling that a session may find installed or may be tempted to install:

| Tool | What it does |
|---|---|
| **Meta VR CLI** (`metavr`, formerly Horizon Debug Bridge `hzdb`; npm `metavr`, also `@meta-quest/metavr`) | adb wrapper, docs search, device screenshots, logs, UI dumps, store commands. Downloads a binary from Meta's CDN, accepts Meta's SDK licence, sends telemetry that cannot be turned off |
| **metavr MCP server** (`npx -y metavr mcp server`) | Exposes the above as MCP tools. The plugin route starts it **unpinned** and can pull headset screenshots, logcat and files into the model's context |
| **`meta-quest/agentic-tools`** repo (Apache-2.0, tag v1.12.0, 44 skills) | The `hz-*` skills. These are plain Markdown and are safe to read as reference (`references/ecosystem.md`) |
| **Unity Editor AI tools panel**, **AI Agent Bridge**, **Meta XR Operator** | Editor- and device-side agent bridges. Core SDK 210 injects XR Operator into **Development Builds**, with media projection and debuggable (section 8) |
| **`unity` CLI** (`com.unity.pipeline`) | Drives an open Editor. Unity's own tool, not Meta's. Useful, with the caveats in `references/toolchain-windows.md` |

**Default stance, and it is the default for any app that holds sensitive or location-bearing data (a scanner, a camera app):**

- Treat Meta's `hz-unity-*` skills as **reference reading**. Do not take their steps that run `metavr`.
- Do not run `npx -y metavr`, `metavr init`, `metavr mcp`, `metavr skills install`, `metavr auth login`, `metavr store`
  or `metavr tools install`. If `metavr` is absent, use plain `adb` and the project scripts (`scripts/`).
- Do not enable a Meta MCP server, the Editor AI tools panel, XR Operator or the AI Agent Bridge.
- Install Meta's skills as **user-level pinned copies**, remove their `allowed-tools` grants, and add a short local note
  at the top: *project data rules win on any conflict*. The note must also say which deploy script to use and that
  `adb uninstall` and `pm clear` are forbidden (`references/permissions-and-data.md`).

**When the owner explicitly opts in** for a project with no sensitive data, the tooling is allowed. Record the opt-in in
the project instructions, pin the version, and still keep headset screenshots, recordings, logs and pulled files out of
the conversation unless the owner approves that file.

**Why:** the upstream skills assume `metavr`, MCP servers and Editor AI tools are acceptable. For an app whose data must
stay local that is wrong: they add network-capable agents and bridges whose artifacts (DevAgent settings, the XR
Operator AAR) can end up in a build, and they can pull images and logs of the owner's home into the model context. The
build guards in `references/project-setup-and-build.md` exist because of them.

No Meta entry was found in Anthropic's plugin directory or the MCP registry as of 2026-12-12; the route is Meta's own
repository.

---

## 8 · Development builds

Two Meta injections, with different triggers (build-verified in Core SDK 210 source, 2026-12-12):

- **Meta XR Operator** (AAR, `INTERNET`, media projection, a debuggable app) comes in **only with Unity's Development Build
  flag** (`MetaXROperatorBuildProcessor.cs`, gated on `BuildOptions.Development`).
- **DevAgent** writes the build PC's LAN address and an access token into `Assets/Resources/DevAgentSettings.asset`, which
  is packed into the APK, on **every** Android build, release included (`DevAgentBuildProcessor.cs`, an unconditional
  `IPreprocessBuildWithReport`, `callbackOrder` 1).

So rule 1 below is necessary but **not sufficient**: a release build still carries the DevAgent address and token unless
scrubbed (rule 6; `templates/unity/Editor/BuildGuard.cs`, `references/project-setup-and-build.md` §8).

**Rules:**

1. **Never build the data-holding app as a Development Build**, and never run it on a headset that holds real data. The
   build script refuses a Development Build for the data-holding application id (`templates/unity/Editor/BuildGuard.cs`).
2. Offer a separate `-Dev` switch for desk-only debugging with a **distinct applicationId** suffix (for example `.dev`),
   so a different-policy build cannot overwrite or collide with the data-holding install.
3. Enforce the policy in an `IPreprocessBuildWithReport` as well as in the batch entry point, so File > Build from the
   Editor menu cannot bypass it.
4. Check the built APK for `debuggable` and for forbidden dex markers (`references/project-setup-and-build.md`).
5. After each Meta SDK upgrade, re-read which permissions a Development Build injects. The guards check package property
   names and fail the build if they change, but the injected set can change in versions after 210.0.0.
6. **Scrub `DevAgentSettings` on every build:** blank the address and token in an `IPreprocessBuildWithReport` with a
   `callbackOrder` later than DevAgent's (1), and scan the finished APK for the build PC's address and a token
   (`references/project-setup-and-build.md` §8).

---

## 9 · Meta's data policy for camera images

Passthrough camera images are **Device User Data** under Meta's Developer Data Use Policy
(`https://developers.meta.com/horizon/policy/data-use/`; sections 4.6 and 2.2 re-read 2026-12-13, sections 5 and 6.2-6.3
last read 2026-07-02, so re-read them): there is no on-device-only rule, but
**identification is prohibited** (section 4.6), **sharing only by user direction** (5), **deletion on request**
(6.2-6.3), and a **public privacy policy is required** (2.2). Plan a `PRIVACY.md` before publishing any app that uses the
cameras. How the app should handle the images is in `references/permissions-and-data.md`.
