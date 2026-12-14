# Headset UX: Quest-specific additions to product UX

Overlay for `app-development:product-ux.md`. Read that first; this file adds only what is Quest-specific.

The general file's rules hold in a headset: every remark is a class, two words not a paragraph, one question per
step, no silent waits, privacy said once and plainly, the self-review before "done". What changes is that the
reader wears the screen, cannot look away from it, may be walking through a real room, and types badly. Section
numbers below match the general file. A section that only says "holds" adds nothing here.

**How far to trust it:** the sizes from Meta's UI skill are documentation-cited. The rules about walking,
pausing and wording come from one reference app (a room-scale capture app) and one owner; numbers marked
**PROPOSED** were never measured on a headset, and numbers marked **UNVERIFIED on device** were never tried. State
which when you use one, and put the owner's ruling in `docs/DECISIONS.md`.

**Contents:** [1 · Every remark is a class](#1--every-remark-is-a-class) · [2 · Words](#2--words) ·
[3 · Guided flows](#3--guided-flows) · [4 · Navigation and page structure](#4--navigation-and-page-structure) ·
[5 · Components and hierarchy](#5--components-and-hierarchy) ·
[6 · Waiting, failure and status](#6--waiting-failure-and-status) · [7 · Settings](#7--settings) ·
[8 · Two people, two devices](#8--two-people-two-devices) · [9 · Privacy people can see](#9--privacy-people-can-see) ·
[10 · Upgrades and recovery](#10--upgrades-and-recovery) · [11 · Documents and exports](#11--documents-and-exports) ·
[12 · State and the next step](#12--state-and-the-next-step) · [13 · Self-review](#13--self-review-before-you-say-its-done)

SDK API detail for UI (interaction rig set-up, canvas performance) is in Meta's `hz-unity-meta-quest-ui` skill;
see `references/ecosystem.md`. This file holds the rules that skill does not.

---

## 1 · Every remark is a class

Applies unchanged. Two extra pairs to check:

| One side | The other |
|---|---|
| Headset prompt | PC companion, editor and report text |
| Controller path | Hand-tracking path, and the left-handed mapping |
| Panel while standing still | Prompt while the wearer moves |
| Wording on the panel | Wording in the protocol the human wearer reads |

**Why:** the reference app's protocol said "tap" for rows that were stick-and-trigger, and said "no input" for steps
that could pause and need a press. The panel and the protocol disagreed, and the wearer was the one confused.

---

## 2 · Words

All of the general section holds. Headset additions:

### Two text classes

Split every string into one of two classes, and key every string in one string table.

| Class | Where | Limit |
|---|---|---|
| Capture prompt | Shown while the wearer moves | At most 2 rows of 32 characters. No input needed. |
| Panel message | Menus, summaries, start-up, the PC | No fixed limit. Shown only while standing still, or on the PC. |

- Enforce the limit with a pure function (`FitsPrompt`) and a unit test over the whole table. At runtime, cut with
  an ellipsis and log an error rather than overflow.
- Prefer an instruction over an internal phase token: "Look slowly around. 0:45 left", not "PHASE_B".
- Put no per-second countdown in a prompt. It reads as a hurry cue.
- Detail, long reasons and counters go in a separate smaller block, or on the panel.

**Why:** the 32-character, 2-row figure follows Meta's caption guidance (accessibility design page; the reference
app cited it as updated 2026-12-07). Re-read the page before quoting the exact numbers. The reference audit
found prompts over the limit while walking, internal tokens shown as instructions, and zeros for counters never
measured.

### Say / never-say, generalised

Keep a table like this in the docs, one row per claim your app could get wrong, with the data-model field that
backs it. Rows to start from:

| Situation | Say | Never say |
|---|---|---|
| A value the app inferred | "estimated" | "measured", "accurate", "exact", a "+-cm" not computed from data |
| A value the person entered with a tool | "measured (tape/laser)" | "estimated" |
| A value read from the OS's own data (Space Setup, scene anchors) | "from Space Setup" | "measured" |
| Headset depth sensing | "headset depth estimate" | "LiDAR", "laser scan", "time-of-flight" (Meta documents the Depth API as stereo-based; the projector's role is unresolved: doc-cited, owner decision, not device-checked) |
| No data | "not measured: <reason>" | 0, blank, "N/A" |
| Cannot exist in this mode | "not applicable: <reason>" | 0, blank, "N/A", "n/a" |
| End of a session with gaps | "Saved. <n> areas not seen." | "complete", "done", "100%" while any gap is unknown |
| Coverage | "seen once", "seen well", "not seen" | "scanned", "verified" |
| Accuracy | "validated against <n> measurements, worst error <x>"; before data, "accuracy not yet measured" | "accurate to 2 cm", "survey grade" |
| Privacy | "Your data stays on your headset and your PC. Meta's system software may collect data under Meta's terms." | "completely private", "nothing leaves", "secure" |
| Deleting data | "Delete <n> sessions (<size>)? This cannot be undone." | "securely erased", "wiped" (flash storage gives no secure erase) |
| The OS's saved room | "Space Setup room not found. Open Space Setup?" (only on the wearer's tap) | "Deleting room", "Resetting Space Setup", launching it unasked |
| Wrong or conflicting data | name the item and the reason | "something went wrong" |
| Product name | "for Meta Quest 3" as a compatibility statement | "Quest" alone in a product name (Meta brand rule; confirm the current terms before naming) |

**Why:** each row prevents a claim the platform cannot back: inferred numbers presented as measured, privacy the
OS services do not allow, erasure flash cannot give. Make the first two rows an invariant ("measured or marked")
with a planted-violation test (`references/testing-and-bugs.md`).

### Empty states

An empty state names what is missing and why. It never shows a zero, a blank or "0% scanned". Give each a stable
id so a test can assert on it. The rows are **examples from a room-capture app**; keep the pattern (what is missing, why, what
to do) and replace the nouns for your app.

| Surface | Text |
|---|---|
| A dimension from no data | "Not measured: room not finished" |
| A reading with no sensor data | "Not measured: no depth data on this wall" |
| A list with nothing in it | "No rooms yet. Pick a room type, then walk in." |
| Photos while the camera permission is off | "No photos: headset camera access is off" |
| Nothing to place a start from | "No start point set. Stand at the start, face forward, tap Set Origin." |

---

## 3 · Guided flows

All of the general section holds. Headset additions:

- **Controllers and hands: decide per surface and say so.** State in the spec, the protocol and the first panel
  whether the app uses controllers, hand tracking, or either. Wording must match: do not write "tap" for a row
  that is stick-and-trigger. Eye gaze needs a permission and Quest Pro-class hardware, so it is optional at best.
  Users switch modality at will; support switching gracefully if you offer both.
- **One input path per action, written down.** The reference app used controllers only: stick moves the
  highlight (0.7 push, 0.3 re-arm hysteresis, so one push moves one item), trigger activates, A or X is the same
  stop button on every screen, and the trigger is used only to resume after a pause.
- **Consume presses.** Compute trigger and button edges once per frame in one input router, expose
  `ConsumeTrigger()` style calls, and disarm the menu after a run ends until the trigger has been seen released.
  Run the router first in update order.
  **Why:** the press that stopped a run also started the next one, and the analysis used the aborted rerun.
- **A controller missing for one frame must not end a run.** Show "No controller found. Wake or pick up a
  controller." as a live condition. Do not latch it from a one-time check, and do not time it with wall-clock.
- **No typing while the wearer moves.** Default names ("<Type> <n>") and rename later, standing still or on the
  PC. No voice notes unless the owner decides.
- **Request permissions once, at launch, with a reason first.** See §6.
- **Say what each press does, where the press happens.** A paused screen says how to resume, in words.

**Input bindings (compiles; the path strings were never exercised on a headset, so UNVERIFIED on device):** `<XRController>{LeftHand}/{TriggerButton}`,
`<XRController>{RightHand}/{Primary2DAxis}`, `<XRController>{LeftHand}/{PrimaryButton}`. They need the Oculus
Touch Controller Profile enabled in the OpenXR settings (doc-cited). See `references/project-setup-and-build.md`.

---

## 4 · Navigation and page structure

Applies, with a placement rule in place of a page layout. Layouts themselves are a design-phase item
(`app-development:design-phase.md`); the rules below decide where a panel may be.

### World-space panel placement

All distances here are **PROPOSED**, taken from the reference app and not yet checked against Meta's comfort
guidance. Verify against it before you fix a design.

| Panel | Placement |
|---|---|
| Idle menu | About 1.3 m ahead on the horizontal head forward, about 0.15 m below eye height. A panel spanning about 68 degrees vertically was too tall: page long menus, about 10 rows. |
| Task block (while the wearer works) | Compact, about 1.4 m ahead and about 0.45 m (about 18 degrees) below eye height. |
| Follow rule | Lazy-follow: ignore head yaw until it differs by 30 degrees or the block is 0.6 m from its target, then ease over about 0.4 s. Snap, do not fly across the room, when the target is more than 1.5 m away. |
| Never | Above eye height, over the floor in front of walking feet, or frozen where the run started. |

- **Do not freeze a panel while the wearer walks.** It ends up in the first room, with the countdown, the pause
  text and the stop hint on it.
  **Why:** the reference audit found exactly this: a status surface that stayed behind.
- **Follow the head only while idle, or lazily during a task.** A small head-locked line below eye level is the
  alternative while a walking task runs. Head-locked distance, size and offset were never taken from Meta's page:
  **UNVERIFIED**; keep it small and off the central line of sight.
- **A head-locked indicator** ("capturing - watch your step") shows only while a safety net is lowered (for
  example the boundary is suppressed) and passthrough renders. Two rows of 32 characters, 4.5:1 on its own
  backing, no flashing or moving text, no input. Pause messages replace it; they do not stack on it.
- **Semi-transparent task blocks** so a floor target behind them stays findable.

---

## 5 · Components and hierarchy

The general rules hold (one primary action, actions are buttons, no wall of text). Headset additions:

### Sizing

Use world-space canvases at scale 0.001 (1 unit is 1 mm) and TextMeshPro only. Sizes below are from Meta's
`hz-unity-meta-quest-ui` skill (documentation-cited, not re-measured here).

| Element | Minimum |
|---|---|
| Standard button | 300 x 120 |
| Small button | 250 x 100 |
| Slider | 600 x 80 |
| Toggle | 120 x 120 |
| Input field | 800 x 140 |
| Panel | 1200-2000 x 800-1400 |
| Gap between interactive elements | 50 (5 cm) |

| Text at 2 m | Size |
|---|---|
| Minimum | 36 |
| Comfortable | 48-56 |
| Title | 72-84 |

At 1.5 m the minimum is 32. Never auto-size text. Use off-white or dark grey instead of pure white or black.

- **Magenta text means TMP Essential Resources are missing.** Import them.
- **Unity 6 has no `Arial.ttf`.** If you use a legacy font, load `Resources.GetBuiltinResource<Font>("LegacyRuntime.ttf")`
  (doc-cited from the Unity 6 manual, not device-run; the name resolves only at runtime, so null-check the returned
  `Font` and show a visible error if it is null).
- **A canvas needs an interaction rig on the headset.** Editor mouse events do not exist on device. Add the
  interaction rig and ray canvas interaction through the Meta quick-actions API (details in the Meta UI skill),
  then fix the child `localPosition.z` and `localScale` the CLI leaves wrong.
- **Disable `raycastTarget` on non-interactive elements,** split static and dynamic content into separate
  canvases, and keep a canvas rebuild under 1-2 ms. Rebuild cost eats the frame budget
  (`references/performance-and-stability.md`).

### Backing, contrast and colour

- **Opaque backing under text.** Passthrough varies with room lighting, so contrast must not depend on it.
  Contrast at least 4.5:1 for text and 3:1 for UI graphics (Meta accessibility guidance; re-read the page before
  quoting).
- **Overlays on real surfaces stay at 0.35 opacity or less.** An opaque tint over a whole wall hides the real
  surface, which is a safety problem as well as a design one. Never dim passthrough.
- **A big opaque panel hides passthrough.** Use one for idle menus only.
- **Colour is never the only cue.** Distinguish states by pattern or label as well: hatch, solid, none, with a
  legend on a wrist panel. Offer a high-contrast option. Test with the headset's colour-correction setting on and
  record the result.

| State (only if your app captures while the wearer walks; example coverage overlay) | Look | Label |
|---|---|---|
| Not seen | Orange diagonal hatch | "not seen" |
| Seen once | Solid blue, low opacity | "seen once" |
| Seen well | No tint, so a finished surface looks normal | "seen well" |

### Estimated against measured

Any glowing signal field, coverage overlay or interpolated surface labels values between measurements as
"estimated" and keeps measured points visually distinct. Dim overlays, fade them near furniture, turn them off on
stairs. If a feature draws on floors, reconcile it with any rule against content on floors before you build it:
amend the rule (only standing still, off on stairs, one-tap hide), slice by height, or leave it out of v1. Fade on
motion start rather than pop.

**Why:** readings exist only along the walked path. A review found two spec statements in conflict and blocked a
feature over it.

### Text size and handedness

- Offer two text sizes (100% and 150%) in the app menu.
- Offer a left/right mapping that mirrors every control: trigger, grip, A/B against X/Y. Do not assume the left
  Menu button can move to the right: the right system button is reserved by the OS, so pick another control
  (long press or stick click) and desk-check it. **UNVERIFIED on device:** which physical control the reference
  app chose for the mirrored menu.

| Right-handed | Left-handed mirror |
|---|---|
| Right trigger: select | Left trigger |
| Right grip: grab | Left grip |
| A / B | X / Y |
| X / Y | A / B |
| Left menu button | Another control, not the system button |

---

## 6 · Waiting, failure and status

All of the general section holds. Headset additions.

### Permissions

Missing permissions fail silently on Quest: a scene permission that is off returns zero anchors and no error,
depth and passthrough-camera streams wait forever, and release builds compile out Meta's "waiting for permission"
warning. So the UI must time out and say why.

- **One component requests every permission** (a gate), once, at launch. Show one sentence per permission,
  naming what it is for, on a panel before the OS dialogs.
- **Give each sensor stream its own timeout and a visible reason.** The reference app used 5 s (**PROPOSED**) per
  stream, and an absolute cap of 60 s.
- **Count the timeout in focused time only.** A dialog the person is reading holds input focus; a wall-clock 5 s
  fires while it is still open. Do not time with `Time.realtimeSinceStartup`.
- **The first result is final.** Mark an unanswered group "timeout", fail with a reason, and drop the group so it
  cannot block starts for ever.
- **A dialog steals focus and looks like a pause.** Suppress focus-loss endings while your own request is open,
  and for about 3 s of focused time after the answer. Headset removal and destroy are never suppressed. Refuse to
  start a feature while a dialog is open, and offer an "Ask for permissions again" row.
  **Why (UNVERIFIED on device, inferred from an audit):** a dialog is expected to cause
  `OnApplicationFocus(false)`/pause, so the first press of every test feature after install would end as `app_paused`
  and the end line would read as success. Never observed on a headset; whether the frame loop keeps running under a
  dialog is unknown. A first-install wearer sitting that logs focus and pause events would verify it.
- **A run ended by a dialog says NOT DONE with the retry action.** Never plain "done".
- **The deny path is a first-class outcome with its own text,** not an error.
- **One launch request versus Meta's wording.** Meta's docs say permission requests of different routes (Scene,
  headset camera, Android runtime) should not be combined, and that a request fails if a dialog is already open. Design
  the gate to request routes sequentially, re-ask a group whole when any member is missing, and treat the exact wording
  as UNVERIFIED until re-read in Meta's docs.

| Situation | Text |
|---|---|
| Scene permission off | "Spatial data permission is off." Capture does not start. |
| Camera permission off or timed out | "Headset camera access is off. No photos will be saved." Offer to continue without photos only if the owner chose that. |
| Boundary suppression unavailable | "Boundary stays visible. Capture continues inside it." |

### Auto-pause table

**Focus handling is doc-cited and UNVERIFIED on device.** That Quest pauses an app on focus loss (system menu, dialog,
headset removal) comes from Meta's documentation; the exact callback order, whether sensors and non-main threads keep
running while paused, and the headset-sleep case have never been observed on a headset. Signals and the wearer sitting
that would settle it: `references/meta-sdk-gotchas.md` section 9.

If your app captures while the wearer walks, define one pause table before you build capture UI. Each row has a trigger, a capture
prompt (2 x 32), and a way to resume that can be refused with a reason.

| Trigger | Prompt (example) |
|---|---|
| Wearer pauses | "Paused." / "Press <button> to resume." |
| Tracking lost, focus lost, headset removed | "Tracking lost. Paused." |
| Passthrough not rendering | "Camera view off. Paused." |
| Depth or camera frames stopped over 3 s | "Depth stopped. Paused." |
| Charger connected (see note below) | "Charger connected. Paused." / "Unplug to resume." |
| Tracking jump (one frame, over 0.2 m) | "Tracking jumped. Paused." |
| Battery at 20% | "Battery 20%. Consider a break." |
| Battery at 15%, or thermal warning | "Battery low. Paused." / "Stop and charge." |
| Storage below its floor | "Storage low. Capture paused." |
| Drift over its limit | "Drift high. Re-walk the start." |
| Resume refused | "Can't resume: <reason>." |

All thresholds here are **PROPOSED**, and the thermal, battery and storage signals were **UNVERIFIED on device**
in the reference app. Decide the numbers with the owner and write them into the spec. Treat the 20 and 15 percent
battery levels and the 0.2 m jump as PROPOSED examples.

**Charger signal, UNVERIFIED on device:** what `SystemInfo.batteryStatus` or the battery intent report on an unplugged
Quest, with a USB cable, and with a powered strap. A wrong reading either misses the charger or pauses a healthy run;
log the raw value first.

Rules:

1. **Pause within about 1 s** of tracking loss, focus loss or headset removal, and restore the boundary.
2. **Every pause names its reason** in a prompt. A pause that shows nothing, or a refused resume that is silent, is
   a defect.
3. **A refused resume says why,** and logs it.
4. **No dead ends.** "Continue without photos" must not end in a pause that can never resume. A "transfer
   sessions" fix must be able to clear a storage-low pause.
5. **A tracking pause needs a visible way back.** "Tracking lost. Paused." then "Tracking back. Press trigger to
   resume." If it ends the run after a timeout (the reference used 120 s), say so on screen. "Look around slowly"
   as a recovery hint is not verified guidance.
6. **Resume is deliberate,** never rushed. If the product chooses auto-resume, wait until tracking has been back
   about 1 s.
7. **Pause messages replace the head-locked indicator** and never stack on it.
8. **Keep passive pose logging running** while a safety state (stairs) is active, whatever the pause reason.
9. **Define "standing still" once** (for example under 0.2 m/s for 1 s) and decide whether opening any menu
   mid-capture pauses capture and restores the boundary. Add a planted test.
   **Why:** no source specified it, and review flagged it as an unresolved safety hole.
10. **Do not auto-resume rigs with nobody wearing them** without a rule. Test features that run unattended need one.

**Why a table:** without one, pause causes were invisible on the test panel and had to be fixed after review.

### Safety for a moving wearer

Encode these as an invariant with planted-violation tests (`references/testing-and-bugs.md`). They protect a
person wearing an occluding headset in a real room.

- Passthrough is always rendered while the wearer moves.
- The boundary is suppressed only inside a capture mode and only while passthrough renders (boundary visibility
  control works only with passthrough).
- Never ask the wearer to hurry, walk backward, close their eyes or stop at a spot.
- Never put virtual content on floors or stairs, and use no hands-only input on stairs.
- On stairs the app asks for no input, places no marker, and shows nothing that needs a look away from the steps.
  Pose logging continues; the boundary is restored.
- A hazard trigger must survive crouching. The reference proposal: floor level changes by over 0.25 m for over
  2 s with the head over 1.0 m above the new floor (**PROPOSED**, not device-verified).
- Watchdogs (**PROPOSED**): depth or camera frames stopping over 1 s, or a tracking-space jump over 0.2 m in one
  frame, pause the run if it lasts over 3 s.

### Non-visual cues

While the wearer walks, the panel may be out of view. Plan a cue at each phase change, pause and completion:
controller haptics (`OVRInput.SetControllerVibration`) or a tone. **UNVERIFIED on device:** the API use. Cite it
from the Meta or Unity package source before relying on it. The alternative is head-locked text, which needs the
comfort rules in §4.

### Status and the rest

- **A checkmark means done and verified.** A run that ended by `app_paused` is not done.
- **Estimates are labelled** until measured (§2 and §5). On a headset this covers every number on a surface.
- **A stop button is the same everywhere,** and the press that ends a run never starts the next.
- Health signals (focus, presence, tracking, recenter) are read from the SDK; see `references/meta-sdk-gotchas.md`.

---

## 7 · Settings

The general section holds. Headset additions:

- **A settings surface exists from the first build** and holds text size, handedness, units and any
  seated or reduced-mobility option. A critic pass found each of these missing from the first flows.
- **Say which settings are on the headset and which are on the PC companion.**
- **Units:** keep data in metres, and let one setting govern every readout. Reject a bare number with the list
  of accepted forms.

---

## 8 · Two people, two devices

On Quest the pair is usually one wearer, one headset and a PC companion, not two people. The general rules
transfer as follows.

- **Both sides show the same truth.** The headset and the PC read one state, with one timestamp.
- **"Transferred" means the PC verified it.** Your upload finishing is not enough. Show "Sent and verified" only
  after every hash matched and the PC wrote an acknowledgement.
- **Say which side acts.** "Waiting for the PC to confirm" on the headset; the matching action on the PC.
- **Interrupted transfer resumes and says so.** "Transfer paused. It will resume."
- **Failed verification keeps the headset copy** and says so: "<n> files failed verification. They were kept on
  the headset."
- **A second wearer is a second person on one device.** If the app holds one person's data, say so before a guest
  puts the headset on.
- **Test the pair, not one half** (`references/testing-and-bugs.md`).

---

## 9 · Privacy people can see

All of the general section holds. On Quest, camera, depth and room data are household data: a scan of someone's
home. Headset additions:

- **Say who sees what, once, with the platform's limit.** Use the privacy row in §2. Meta's system software may
  collect data outside the app's control, and manifest settings cannot disable it
  (`references/permissions-and-data.md`). Do not write "completely private".
- **Delete only after the other side verified.** Never auto-delete headset data for space. Delete confirmations
  show counts and bytes. Uninstall deletes unsent data, and the headset copy may be the only copy.
  **Why:** a critic caught a flow that auto-deleted acknowledged sessions while the open decision said deletion
  needs the owner's confirmation.
- **Never erase or edit the OS's saved room (Space Setup).** It is the household's and shared with other apps.
  Re-running Space Setup alters stored spaces and needs an explicit OK. Wording in §2.
- **Notifications and file names stay neutral,** as in the general file. Add: no coordinates, labels or notes in
  the logcat mirror.
- **Each invariant has a named test.** "The headset app opens no network connection" is one, checked from the
  manifest of the built APK, not the source.

---

## 10 · Upgrades and recovery

The general section holds. Headset additions. Plan the UI and the state for each gap below, because a critic pass
found every one missing from the first flows:

| Gap | Rule |
|---|---|
| Permission revoked after being granted | Fail visibly at the next stream use, with the deny-path text. |
| App update with an unfinished session | Close it with reason `app_update`. Never append across app versions. |
| Cleared physical-space history, or a headset reset | Spatial anchors and origin can vanish. Say so and offer recovery choices. |
| Storage fills before the policy floor | A write error must pause with the storage text, not crash. |
| Start after a crash | "Recovered session <time>: <n> items kept, last <s> s lost." |
| Origin not found after resume (if your app uses a start origin) | "Can't find the start point." Offer: walk to a known anchor, scan a marker, or continue unanchored. |
| A vertical jump of 2 m or more on resume (PROPOSED example; if your app captures while the wearer walks) | "Which level are you on?" Pause until answered. |
| Seated or reduced-mobility use | Decide whether it is supported, and say so. |

Never ask the wearer to uninstall to recover: uninstall deletes unsent data.

---

## 11 · Documents and exports

The general section holds. Add: a headset app's exports carry a provenance for every number (§2), and the first
page of a report states what is estimated and what was not seen. Do not open a printable document in the headset.

---

## 12 · State and the next step

The general section holds. In a capture app the next step is the pause and capture state machine.

- **Compute it in one pure function** from stored state and the active pause reasons, and test it on the host
  (`references/testing-and-bugs.md` §3d shows what host tests can prove).
- **Every pause reason has an exit** (§6 rule 4).
- **Contradictory prompts are a state bug.** Two reasons active at once show the one that blocks resume.
- **Tracking loss does not always stop recording.** If a stream does not depend on pose, let it continue and say
  so on the panel.
- **Stop is the same control in every mode.**

---

## 13 · Self-review before you say it's done

Run the general list, then these. Skip lines that do not apply; every other "no" is a defect.

**Reading**
1. Is every capture prompt 2 rows of 32 characters or fewer, checked by a test over the string table?
2. Is every number tagged "estimated", "measured" or "not measured: <reason>", and is no zero, blank or "N/A"
   shown for missing data?
3. Does every string come from the say / never-say table, including the privacy and deleting rows?

**Seeing**
4. Do buttons, text and spacing meet the §5 sizes, with TMP resources present (no magenta text)?
5. Is text on an opaque backing, with 4.5:1 contrast, and overlays at 0.35 opacity or less?
6. Does every state differ by more than colour, and is it still distinguishable with colour correction on?
7. Is no panel above eye height, over the floor ahead, or frozen where a walking task started?

**Doing**
8. Is it written down whether each surface is controllers, hands or either, and does the wording match?
9. Does the left-handed mapping cover every control, without using the reserved system button?
10. Does the press that ends a run never start one, and does a missing controller for one frame end nothing?
11. Does an unanswered permission dialog time out on focused time, with a reason and a retry?

**Safety**
12. Does every row of the pause table pause within about 1 s, name its reason, and refuse a resume with a reason?
13. Does nothing ask the wearer to hurry, walk backward, close their eyes or look away from stairs?
14. Does a planted-violation test exist for each safety invariant?

**Trust**
15. Is headset data deleted only after the PC verified it, and is Space Setup never erased or edited?

**Not checked**
16. Say what no headset has shown. Placements, thresholds and haptics in this file are **PROPOSED** or
    **UNVERIFIED on device** until a wearer has tried them: "passed the string-table test; please try the panel on
    the headset" is complete. "Comfortable on the headset" is not, unless a wearer said so.
