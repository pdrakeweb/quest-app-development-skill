# The Intake Interview: Quest overlay

Overlay for `app-development:intake-interview.md`. Read that first; this file adds only what is Quest-specific.

**How it slots in.** Question numbers are the general file's numbers, so `Q4` means the same thing in both. The
general file leaves Q3, Q4 and Q8 as slots: ask them from here, at that point in the sequence and in the same batches of
2-4. The other sections here add to the general question of the same number (Q0, Q2, Q5, Q6, Q7, Q9, Q10) or to the
dynamic follow-ups. Ask Q0 first and alone, as the general file says.

**Contents**

- [0 · Question 0, in headset words](#0--question-0-in-headset-words)
- [2 · What feel should it have? Headset readings](#2--what-feel-should-it-have-headset-readings)
- [3 · Which headsets, mixed reality or VR, and which engine?](#3--which-headsets-mixed-reality-or-vr-and-which-engine)
- [4 · Which headset and system version do you actually have?](#4--which-headset-and-system-version-do-you-actually-have)
- [5 · What visual style? Headset readings](#5--what-visual-style-headset-readings)
- [6 · AI or cloud: what leaves the headset?](#6--ai-or-cloud-what-leaves-the-headset)
- [7 · What data does it hold? Rooms and camera images](#7--what-data-does-it-hold-rooms-and-camera-images)
- [8 · Which headset sensors does it need?](#8--which-headset-sensors-does-it-need)
- [9 · The invariant: a person moving in a real room](#9--the-invariant-a-person-moving-in-a-real-room)
- [10 · Who gets the app, and how?](#10--who-gets-the-app-and-how)
- [Questions that only this platform has](#questions-that-only-this-platform-has)
- [Dynamic follow-ups: Quest rows](#dynamic-follow-ups-quest-rows)
- [Plain-language glossary by audience level](#plain-language-glossary-by-audience-level)

---

## 0 · Question 0, in headset words

> Before we start: how much software or VR experience do you have? I'll match how much I explain to your answer and pick
> sensible defaults for anything you'd rather not decide. No wrong answer, and you can tell me to speed up or slow down at
> any point.

**Novice** (never written code) · **Beginner** (some scripts or tutorials) · **Intermediate** (can program, new to
headset apps) · **Advanced** (professional developer, other platforms) · **Professional app developer**.

At Intermediate and Advanced, a strong engineer who has only built phone or web apps knows what a build system is and
does not know what a passthrough layer, a tracking space, a scene anchor or Developer Mode is, and will not ask. A
strong *game* developer is the opposite: fluent in engines and frame budgets, new to Android sideloading, signing and
adb. Ask which of the two they are if the answer is Advanced. The glossary is at the end of this file and is used with
the naming rule in `app-development:user-calibration.md` §7.

The wearer question (who puts the headset on for tests, and how often) decides the whole test plan, but it is asked in
the batch after Q10 (platform question 1 below), not here: Q0 goes alone.

---

## 2 · What feel should it have? Headset readings

| Option | Headset reading |
|---|---|
| **Native app** | Quest has no phone-style design system. Use a world-space panel with Meta's comfort sizes (`references/headset-ux.md`) |
| **Kiosk / single-purpose surface** | A fixed, one-job scene. No menus a wearer must reach for; pause and resume are the main design problem |
| **Background operator** | **Not available as on a phone.** Quest pauses the app on focus loss (system menu, headset removed): doc-cited from Meta's focus-aware docs, **UNVERIFIED on device**. A "background" job means running only while the app has focus. Ask whether that is acceptable |
| **Tool / utility** | Dense info does not work on a headset panel; use few big controls and a PC companion for detail |
| **Remote control** | The headset controls something, or something controls the headset. Latency and who holds the headset matter more than screens |
| **Conversational / AI surface** | Voice or text in a room; ask what is heard by whom |

Then the question that has no phone equivalent: **is this mixed reality (the real room is visible through the headset),
fully virtual, or both?** It decides the next questions.

| Answer | Implies |
|---|---|
| **Mixed reality (passthrough)** | Passthrough layer, transparent clear colour, scene and anchor permissions. The wearer sees their real room, so the app must not hide hazards (Q9) |
| **Fully virtual (VR)** | Full opaque scene. The wearer is blind to the room: the boundary system and a stationary or room-scale choice become safety decisions |
| **Both, switchable** | Two comfort designs and a transition. Ask what happens on tracking loss in each |

---

## 3 · Which headsets, mixed reality or VR, and which engine?

Say which headsets: **Quest 3, Quest 3S, Quest 2, Quest Pro**, or "whatever I own". For each: is the app *the* thing on
the headset, or a companion to something on a phone or PC?

Why it matters: Passthrough Camera Access works only on Quest 3 and 3S, not Quest 2 or Pro. Scene and depth features
differ by model and OS version. A feature promised for a headset that cannot run it is the most expensive intake miss.
Record the real device list in the spec, and the `supportedDevices` manifest value follows from it
(`references/platform-currency.md` §7).

Then, in the same batch:

- **Which engine?** Default **Unity 6 + Meta XR SDKs + OpenXR**; alternatives are Meta Spatial SDK (Kotlin), Godot 4 +
  OpenXR and native OpenXR (`references/engine-and-licensing.md` §1). Ask in outcome words: *"Do you already use Unity, or
  have a preference?"* If the person has none, pick Unity and say you picked it.
- **Is it a game or entertainment app, or a tool?** This is the Unity licence question in plain words. If it is not
  clearly a game, say that Unity's free tier may not cover it and **ask the person for a ruling now**: it is theirs to
  make, with Unity's terms in front of them (`references/engine-and-licensing.md` §2). Record the answer and the date.
- **Who will install and sign in to the engine?** Unity licence activation is a human step an agent never does
  (`references/engine-and-licensing.md` §3). If nobody on the project can, that is a blocker to name now.

---

## 4 · Which headset and system version do you actually have?

**Never ask for an SDK number or an API level.** Those are outputs of this question.

Ask: *"Which headset will you test on, and does it update itself?"* Then read the version off it: doc-cited path Settings >
General > Software update (older builds: System), **UNVERIFIED on device**; or ask the person to read it out. Never guess it from the release date of a headset.

| Answer | Means | Cost |
|---|---|---|
| **Just my own headset** | The OS version it runs sets the floor | Cheapest. One device to test |
| **Anyone with a current Quest 3 / 3S** | Current OS builds on those two models | Usual default. Check each feature's OS minimum |
| **Older headsets too (Quest 2, Pro)** | No passthrough camera, different tracking and depth support | Feature fallback paths and a second test device. Say what each older model cannot do |

"You choose" is a legitimate answer: pick **Quest 3 and 3S**, say you picked it, and record it as your decision.
`references/platform-currency.md` §7 maps each answer to the manifest numbers.

Record separately: **which exact headset(s) will be used for tests**, and the **Horizon OS version on each**. The OS
cannot be reliably frozen: Meta updates headsets on a release cadence and updates cannot be rolled back, so tell the
person that device behaviour can change under them, and that tests are re-run after an update
(`references/platform-currency.md` §6).

---

## 5 · What visual style? Headset readings

"Native platform design system" has no direct meaning in a headset. Offer instead:

- **Clean panel in the room** (flat, readable, opaque backing) · **Anchored to real objects** (labels on walls,
  furniture) · **Fully immersive** (a virtual world) · **Minimal heads-up** (a few small readouts).
- **Will it be used in a dark room, a bright room, or both?** Passthrough contrast and text legibility depend on the
  room, and a panel that works at night can wash out near a window. Two themes from the first commit
  (`app-development:design-phase.md` §4).

Colour must never be the only cue, and text has hard size limits at viewing distance (`references/headset-ux.md`). Mock-ups
are screenshots of a flat panel, so say plainly that a mock-up cannot show comfort, depth or scale, and that real
comfort is judged by a person wearing the headset.

---

## 6 · AI or cloud: what leaves the headset?

Add to the general Q6: **does anything leave the headset: images, room scans, positions, voice, logs?** The headset can
see inside someone's home. Three things the general question must now cover:

- **Is the app allowed to have network access at all?** Many apps do not need it. An app with no network access cannot
  leak images, and Unity adds the internet permission even when told not to, so this is a build decision with a build
  check (`references/project-setup-and-build.md`).
- **Meta's own services are outside the app's control**, such as Meta's telemetry and the headset's "Enhanced spatial
  services" setting. If the app promises "local only", scope that promise to what the app controls
  (`references/permissions-and-data.md`).
- **Who pays for any cloud model, and what must never be sent?** Camera frames and room scans are the likeliest
  "never".

---

## 7 · What data does it hold? Rooms and camera images

Add to the general Q7 these options and follow-ups:

| Data | Ask |
|---|---|
| **Room layout / scene scan** | A scan is a map of a home. Is the scan data the product, or a by-product? Who may see it? Is it ever put in a bug report or a shared repo? |
| **Camera images from the headset** | Meta treats these as Device User Data: identification is prohibited, sharing only by the person's direction, deletion on request, public privacy policy required (`references/engine-and-licensing.md` §9). Is the person recording others who did not consent? |
| **Positions and movement** | How long is it kept? Is it linked to anyone? |
| **Saved spatial anchors / the OS's room setup** | **The room setup belongs to the household, not the app.** Ask who owns it. The app must not erase or edit it (`references/permissions-and-data.md`) |

And two Quest-specific follow-ups:

- **Where does the data go once recorded?** Default: stays on the headset and is pulled to a PC over a cable or wireless
  adb on request. That needs a **pull procedure that never loses a session** (`references/permissions-and-data.md`).
- **What happens if the app is uninstalled or the signing key changes?** On-device data is deleted on uninstall. If the
  data is irreplaceable, say so now: it decides the signing and install rules (`references/releasing.md`).

The general file's backup/export question, on a headset, is the pull procedure, not a cloud backup. Cloud backup of app
data is a separate decision with a manifest flag (`references/permissions-and-data.md`).

---

## 8 · Which headset sensors does it need?

Quest's capability list for the general Q8 slot. For each, classify **essential** or **enhancing** yourself, from the app's purpose, and confirm
the split in plain words (the same method as the general Q8). Record the reasoning.

| Capability | Plain description | Notes |
|---|---|---|
| **Passthrough** (see the room) | The real room shown through the headset | The base of mixed reality |
| **Scene / room model (MRUK)** | The headset's own room scan: walls, floor, furniture as shapes | Needs the person to have scanned the room in the headset's Space Setup first; the app does not own that scan |
| **Depth** | A per-pixel distance to real surfaces | Needs passthrough and scene permission; a GPU-texture path with timing caveats (`references/meta-sdk-gotchas.md`) |
| **Passthrough camera access** | The headset's colour camera images given to the app | Quest 3/3S only; a runtime permission; camera images are household data (Q7) |
| **Spatial anchors** | Pins that keep virtual things fixed to real places across sessions | Can be wiped by the OS or the person; plan for re-origin |
| **Hands** | Tracked bare hands as input | Optional; the controller fallback must exist |
| **Eye / face tracking** | Where the person looks | Quest Pro only; sensitive data |
| **Controllers** | The two handheld controllers | Left-handed mapping must be decided (`references/headset-ux.md`) |
| **Voice / microphone** | Speech in or out | Note who else may be heard |
| **Wi-Fi / Bluetooth scanning, location** | Radio signals around the headset | **UNVERIFIED on Horizon OS.** Standard Android behaviour has never been confirmed on a headset; if it is essential, **the first milestone is a feasibility probe on the real headset** (`app-development:lifecycle.md` Phase 2, `references/lifecycle.md`) |

**The rule behind the classification:** an essential sensor decides the whole plan, so every essential sensor gets a
**feasibility gate** in the spec: a short test on the real headset that proves the sensor works as the app needs before
any product code is written on top of it. Enhancing sensors degrade gracefully, with the degradation
contract defined in the Android skill's `permissions-storage-cloud.md` ("The degradation contract") and applied to Quest
in `references/permissions-and-data.md`.

**Also ask, because the wrong default silently breaks the feature:** *"Does the sensor have to keep running if the person
takes the headset off, opens the system menu, or the headset sleeps?"* Quest pauses the app on focus loss (doc-cited,
`references/meta-sdk-gotchas.md` on focus handling). Whether sensors and non-main threads keep running while paused, and
the headset-sleep case, are **UNVERIFIED on device**: a feasibility probe on the headset would settle them.

---

## 9 · The invariant: a person moving in a real room

Add to Q9: **the worst thing this app can do is get someone hurt.** In mixed reality a wearer walks through a real
room: stairs, furniture, a pet, a child, a window. In VR the wearer cannot see any of it. Ask:

- *"Will the person walk while wearing it? Do they ever need to see the real room (a stair, a doorway) while the app
  covers the view?"*
- *"What should happen if tracking is lost, the boundary is crossed, or a permission dialog covers the view?"*

Turn the answer into a named invariant, for example *"the app never fully covers the real world while the wearer is
moving"* or *"a hazard (stairs, drop) is never drawn over by virtual content"*. State it verbatim in every audit prompt,
as the general file says. If the answer is "the wearer sits still", **write that down**; the invariant then becomes the
rule that the app must stop requiring walking if that assumption fails.

Privacy is the second invariant for any app with scene or camera data: *"scene and camera data never leave the
headset except by the person's own act of pulling it."* Say whether it applies.

---

## 10 · Who gets the app, and how?

Only you, sideloaded · a handful of named people · a public APK download · **Meta's store** · undecided.

On top of what the general file says this answer decides:

- **Sideload** (install an APK file over a cable or wireless link, with Developer Mode on): needs Developer Mode on each
  headset (switched on from the Meta Horizon phone app, signed in to the headset owner's account, after a developer
  organisation exists; plus an "Allow USB debugging" prompt on the headset), a Meta developer account, and a PC. Cheapest,
  and the only path this skill's scripts target. The APK builds and the install script passes its self-tests; install and
  launch on a headset are **UNVERIFIED on device**. Developer-mode enablement was reported to fail on some 2026
  builds, workaround not found (**UNVERIFIED**). Signing key continuity is the rule (`references/releasing.md`).
- **A handful of named people:** each needs Developer Mode and adb, or a link to the APK and help installing it. A
  non-technical recipient usually cannot sideload without a guided session. Ask whether someone will be on the call.
- **Meta's store:** a distribution identity and review. Meta's store policy sets requirements beyond sideloading
  (for example the Android target level, `references/platform-currency.md` §5, and a permissions review). **Store
  submission is UNVERIFIED in this skill**: mark it a gap in the plan, and read Meta's current policy before committing.
- **A public APK:** a public APK of an app that uses Unity needs the Unity licence re-checked (`references/engine-and-licensing.md`
  §2), and a privacy policy if the app touches camera images.

Ask also **how updates reach people** and whether a changed signing key would delete someone's data.

---

## Questions that only this platform has

Ask these in a batch after Q10, and write each answer into the spec.

1. **Who wears the headset for tests, and how often?** A real headset test needs a **human wearer**; an agent drives the
   build, install, log reading and data pulling, but cannot stand in a room and look. Name the person, the weekly
   time they can give, and where the headset is when nobody is wearing it (another room? then wireless adb has to
   work; `references/toolchain-windows.md`). Tests that need the wearer are scheduled; tests that need only adb are not.
2. **Standalone, or also over a PC link?** The app can run on the headset alone, or stream from a PC (Link). Results
   from one do not count for the other. Meta documents that Space Setup cannot run over Link and that scene data over Link
   needs the "Spatial Data over Meta Quest Link" setting; scene discovery on a standalone APK versus Link (errors -2 and
   -10035) is a predicted risk, **UNVERIFIED on device**. Default **standalone sideloaded APK**, and acceptance is gated on
   that.
3. **Is there a PC companion?** Something on a PC that reads pulled data, converts it or shows it larger. If yes, it is
   a second project with its own language and tests; ask who owns it.
4. **Network egress.** Any network access from the headset at all? If none, say so in the spec and add a no-network check
   to the build (`references/project-setup-and-build.md`). If some, what and why.
5. **Space Setup ownership.** The room scan in Meta's headset settings is the household's. Who runs it before tests? The
   rule: the person does it; the app never deletes or edits it, and never taps "Clear physical space history".
6. **Developer account and phone.** Developer Mode needs a Meta developer account on the headset's owner account, and the
   Meta Horizon phone app signed in to that account. Who owns the account and the phone? Ask early: it is a human
   identity step, not something an agent can do. Developer-mode enablement can fail on some builds, workaround not found
   (**UNVERIFIED on device**).
7. **Safety of the test space.** Which room, and is it clear of hazards for a wearer who cannot see?
8. **Dev hardware on the build host.** Is the Windows build host shared with someone's other work or streaming? If so,
   follow the host's rules and the build-host etiquette in `references/toolchain-windows.md`.

---

## Dynamic follow-ups: Quest rows

Rows for the general file's trigger table:

| An answer of… | asks next |
|---|---|
| **Mixed reality** | Which real-world objects must the app see (walls, tables, a person)? What if the room was never scanned or the scan is out of date? What does the person see while a permission dialog is open? |
| **Scene / room model** | Who runs Space Setup, and before which test? What if the room has more than one floor, a wall that moved, or more rooms than the system allows? Does the app need the live room or a saved copy? |
| **Depth or passthrough camera** | What frame rate and resolution does the feature really need? Is the data processed on the headset or pulled for a PC? How hot and how long (a feature that runs 45 minutes is a thermal question, **UNVERIFIED on device**)? |
| **Spatial anchors** | What if the OS wipes them? What is the re-origin step, and how does the person know it happened? |
| **Hands or controllers only** | Which is primary and which is fallback? Is a left-handed mapping needed? |
| **Long sessions (more than 15 minutes)** | What if the headset overheats, runs low on battery, or is taken off mid-session? How does the app resume, and what is saved if it is killed? |
| **Moves through a house** | Stairs, outdoors, shared floors? What does the person see when tracking is lost? Who else is in the space, and are pets or children expected? |
| **Wearer-assisted tests required** | When can the wearer test (day, time), for how long, and how are test steps handed over: a written protocol the wearer follows while an agent reads logs? (`references/testing-and-bugs.md`) |
| **Camera or scene data recorded** | Where does it live on the headset? How is it pulled, checked and then deleted from the headset? Who can see it on the PC, and is it ever put in an issue or a chat? |
| **Radio scanning (Wi-Fi, Bluetooth)** | Has anyone proven it works on this headset's OS? If not, the plan starts with a probe, and the feature may not exist (`references/meta-sdk-gotchas.md`) |
| **Engine not Unity** | Which of this skill's build and test chapters still apply? Say which do not, and who owns the replacements |
| **Public release** | Unity terms re-read? Privacy policy? Meta store policy? A keystore the owner has backed up? |

Two questions worth asking at the end of every Quest interview:

1. **"What should this app never do to the person or their home?"** For a headset: never hide a hazard, never send a
   room or an image off the device, never delete a household's room setup. Collect them verbatim into the spec.
2. **"What would make you stop wearing it?"** Comfort (heat, weight, nausea, text too small, a menu you cannot reach)
   usually decides whether the app is used, and it is invisible in a desk test.

---

## Plain-language glossary by audience level

Use with the naming rule in `app-development:user-calibration.md` §7: at Novice and Beginner, lead with the right-hand
column and name the real term once, in parentheses, the first time; at Intermediate and Advanced, lead with the term and
give the plain version once; at Professional, use the term. The right-hand column does not lean on another glossary term.

| Term | Say instead |
|---|---|
| **Quest / headset** | The standalone VR headset worn on the head, with no PC needed |
| **Mixed reality (MR)** | The headset shows the real room through its cameras, with virtual things drawn on top |
| **Passthrough** | The live camera view of the real room shown inside the headset |
| **Passthrough camera access (PCA)** | Letting the app receive the headset's colour camera images, not just show them to the wearer |
| **Space Setup** | The headset's own room scan, made once by the person; it holds walls, floor and furniture as simple shapes |
| **Scene / room model (MRUK, Mixed Reality Utility Kit)** | Meta's toolkit that reads the room scan the person made on the headset, so an app can place things on real walls and tables |
| **Spatial anchor** | A pin that keeps a virtual thing fixed to one real spot, even after the app closes |
| **Depth (Depth API)** | A distance for every pixel of the view, so virtual things can sit behind real ones |
| **Boundary (Guardian)** | The safe play area the wearer draws; the headset warns when they near its edge |
| **Controllers vs hand tracking** | Holding two handheld controllers vs using bare hands that the headset sees |
| **Sideload** | Installing an app straight onto the headset from a PC, without a store |
| **Developer Mode** | A headset setting that allows sideloading and debugging; it needs a developer account |
| **adb (Android Debug Bridge)** | A command-line tool on the PC that talks to the headset over a cable or Wi-Fi |
| **Wireless adb** | Using the command-line tool that talks to the headset, but over Wi-Fi instead of a cable; it needs a pairing step and can be lost when the headset restarts |
| **APK** | The single file that is the installable app |
| **Development Build / release build** | A debugging version with extra remote-control parts vs the real one |
| **Signing key** | A private file that proves the app is yours; installing a differently signed copy forces a delete that wipes the app's data |
| **OpenXR** | The open standard that apps use to talk to a headset |
| **Unity / editor** | The game engine and its desktop program in which the app is built |
| **Batchmode** | Running the engine without opening its windows, for scripted builds |
| **Link (Quest Link)** | Using the headset as a display for a PC-run app, over a cable or Wi-Fi |
| **Frame budget** | The tiny slice of time (about 11 milliseconds at 90 frames a second) each picture must finish in, or the view stutters |
| **Logcat** | The headset's running text log of what the app and the system are doing |
| **Tracking loss** | The headset can no longer tell where it is, so the view drifts or freezes |
| **Recenter** | Telling the headset that where you stand now is the front |
| **World lock** | Keeping virtual things fixed to the real room even if tracking shifts slightly |
| **Feasibility probe** | A tiny throwaway app that tests one sensor on the real headset before the product is built on it |

**What a glossary cannot fix at Novice:** the person has probably never worn the headset long enough to know what is
uncomfortable. Offer a short session of wearing a known-good Meta app first, and ask what bothered them, before you design
the panel sizes.
