# 07 — Adversarial graphic-design review of the five audits

**Scope.** I read all five drafts (8,422 lines / 594 KB), cross-checked every normative number that
appears in more than one document, and verified the load-bearing claims against the shipping repo at
`/Users/clawdio/workspace/macamp` (`app/ui.blood`, `app/main.blood`, `BRIEF.md`, `app/panels.blood`,
`app/skin_vector.blood`). No code was changed.

**Question asked.** The user's requirement is that *every feature has a graphic-design plan* — buttons,
LCD, waveforms, MilkDrop, EQ, now-playing text, playlist, settings — and that plan must be
implementable to the project's own bar (BRIEF: beauty ≥ 97, "clear enabled, disabled, active, hover,
and pressed states").

**Verdict.** The audits contain a great deal of *measured geometry* and very little *design system*.
Individually, 04 and 05 are close to shippable specs; 01 and 03 are measurement logs with a design
section bolted on; 02 invents a second design language for the same widgets. Collectively they cannot
be implemented, because **the same surface is specified two to four different ways and no document is
declared authoritative.** A developer or designer opening all five at once has no way to choose.

**Score: 43 / 100.** (Any Critical caps at 45; five Criticals are open. See §9 for the arithmetic.)

---

## 1. Method and what counts as evidence

| Check | How |
|---|---|
| Number appears in >1 doc | Grepped every token, offset, size and colour; built the contradiction matrix in §3 |
| Claim about "today" | Read the cited Blood source; verified or refuted |
| Claim about Winamp | Accepted where the audit cites a file:line, flagged where it cites nothing |
| Design completeness | Ran each feature against a 9-state checklist (§6) |
| Legibility | Computed WCAG 2.1 contrast for every specified fg/bg pair (§8) |
| Scale | Recomputed the geometry at each factor the docs claim (1×, 1.5×, 2×, 4×) |

Ground truth recovered from the repo (this matters for everything below):

| Fact | Source | Consequence |
|---|---|---|
| Shipping canvas scale is **1.5×** | `app/ui.blood:826` (`scale: 1.5`) | Not 4×, not 1× |
| Window is **413 × 174 pt** | `app/main.blood:175` | 275 × 1.5 = 412.5 → rounded up to 413 |
| Window `min` is still **275 × 116** | `app/main.blood:177` | The floor is expressed at the *unscaled* size, so the min is not enforced at 1.5× |
| Window is `.FloatingPanel` + `focus: .NonActivating` + `close: .Hide` | `app/main.blood:174-178` | The window does not take key focus |
| Hover and pressed states already ship | `app/panels.blood:95-100, 372-383` | `hover_bg 0,51,0`; `pressed_bg 0,80,0` / `0,120,80` |
| Disabled hit zones already exist | `app/panels.blood:314-338` (`pl_*_disabled`) | There is a disabled concept in the shell, with no drawing rule anywhere |
| `error_panel` is a modal overlay | `app/panels.blood` (per 03 §19.0) | Contradicts 01's "never a modal" |
| BRIEF mandates 4× / 1100 × 464 | `BRIEF.md:24` | Contradicts the code, and contradicts 05 |

Two of these are enough to invalidate a large fraction of the design prose: **the docs are written at
4× and 1× and the product runs at 1.5×**, and **the docs prescribe "no hover" while the product ships
hover.**

---

## 2. Critical findings

### AD-01 — Critical — There is no scale authority; the shipping factor is in no document

Four different scale stories, and the real one is missing:

| Doc | Factor | Derived canvas | Where |
|---|---|---|---|
| BRIEF | 4× | 1100 × 464 | `BRIEF.md:24` |
| 01 | 4× | "a 9 × 13 digit becomes 36 × 52 device px in the 1100 × 464 window" | §4 preamble |
| 03 | 4× | "at 4× each line becomes a 4 px hard-edged rectangle" | §19.5 |
| 05 | **1×** | "MacAMP renders its classic skin at native 1× (`ui.Box.fixed(275.0,116.0)`)" | §12 preamble |
| 02 | **1× and 2×, plus 1.5×** | "Render at 1× and 2×; at 1.5× snap every coordinate to the nearest even pixel" | §19.3 |
| 04 | 1× / 1.5× / 2× | "drawn at 1×/1.5×/2× with pixel snapping" | §3.2 |
| **Product** | **1.5×** | **413 × 174** | `app/ui.blood:826`, `app/main.blood:175` |

Three consequences, all fatal to transcription:

1. **01 and 03's "at 4×: …" sentences are unexecutable.** At 1.5× the clock cell x-anchors
   (36/48/60/78/90) land on 54/72/90/117/135 device px — integer by luck — but the ticker
   (111 → 166.5, 265 → 397.5), the volume trough (107 → 160.5), the seek bar (16 → 24, 248 → 372) and
   every 18-px EQ pitch (78 + 18i × 1.5 = 117 + 27i, always integer, but the 14-px slider width
   becomes 21 and the 1-px inset becomes 1.5) do not. The renderer must either round per element —
   which silently breaks the ±1 px relationships inside the bevel — or resample, which blurs the
   bevel the docs say must never be anti-aliased. Both options are excluded by 03 §2.5.
2. **275 × 1.5 = 412.5.** The canvas is not an integer multiple, so the window cannot be 275·k for
   any integer k at 1.5×. The app rounds to 413 and the whole right edge (close button at 264, the
   shade toggle at 254) then sits inside a canvas 1 px wider than the design assumes. That is the
   mechanism behind the collision visible in `macamp-vector-1.5x.png`, where the ticker glyphs of
   `MACAMP CLASSIC` overlap into `MACAMPCLASSCILES`.
3. **02 §19.3's 1.5× rule is arithmetically impossible.** "At 1.5× snap every coordinate to the
   nearest even pixel so 1 px rules stay 1 px": a 1 px rule at 1.5× is 1.5 device px; snapping to
   *even* gives 2. A 2 px rule gives 3, snapping to 2 or 4. You cannot preserve both "1 px stays 1 px"
   and "every coordinate snaps to even" — and a 2 px target at 1.5× is 1.33 logical px, so the rule
   is not even a scale, it is a distortion.

**Why Critical.** Every geometry table in 01, 02, 03, 05 is expressed at a factor the product does not
use. Roughly 60% of the measured prose in this corpus cannot be transcribed without an arbitration
decision that no document supplies. The product already shipped the wrong answer silently.

**Required fix.** One normative section — call it `07-A. Scale` — stating: (a) the logical canvas is
275 × 116; (b) the *only* permitted scale factors are integer (1×, 2×, 4×) **or** the design is
re-authored on a 1.5× grid of its own; (c) if 1.5× is kept, the canvas is **413 × 174 by definition**
(not 412.5) and every offset in 01/03 is re-emitted in a 1.5× table with each of the 200+ constants
recomputed and each ±1 px relationship explicitly re-derived; (d) 1 px chrome becomes 2 device px at
1.5× and the bevel rule in 03 §19.5 is restated as "1 logical px = 1.5→2 device px, nearest-neighbour".
**Acceptance:** grep for "4×" and "1100" across all docs returns only historical notes, and a table of
all 33 main-window tooltip rects exists at the shipping scale.

---

### AD-02 — Critical — The playlist selection colour and its text colour are inverted between two docs, producing a 2.00:1 row

The same widget, three specs:

| Doc | Selection fill | Text on selection | Contrast |
|---|---|---|---|
| 02 §19.4 / UI-02 | `#0000BC` (0,0,188) | white (current-row rule) | 12.17:1 ✓ |
| 03 F-PL-4 | `#00C6FF` (0,198,255) | **near-black** | 10.52:1 ✓ (as written) |
| 05 GD-SPEC-0 | `srgb(0,0,188)` | `ink_bright` (255,255,255) | 12.17:1 ✓ |

Each is legible *in isolation*. Combined, as any implementer will do when reading "selected row
`#00C6FF`" from 03 and "white text for the current row" from 02, the playing-and-selected row is
**white on cyan = 2.00:1** — far below the 4.5:1 floor and visually unreadable. `#00C6FF` is Winamp's
*modern* (5.x/Wasabi) selection colour; `#0000BC` is the *classic* playlist colour; 03's §19.5 token
table also lists `accent.cyan #00C6FF` as the "gen.bmp / video.bmp / PL selection" colour. Three
different eras are being mixed into one widget and the pairing rule (light text on dark fill vs dark
text on light fill) was never stated.

**Required fix.** Declare the selection pair as an atomic token: `sel.bg` **and** `sel.fg` together,
never separately. For Track A (classic fidelity) it is `#0000BC` + `#FFFFFF`. 03 F-PL-4 must be
corrected — its "near-black text on cyan" is the Wasabi look, not the classic playlist — and 03 §19.5
must stop calling `#00C6FF` "PL selection". **Acceptance:** a CI check that no fg/bg pair in the token
table is below 4.5:1.

---

### AD-03 — Critical — There is no state model, and the one stated rule contradicts the brief and the product

The brief requires "clear enabled, disabled, active, hover, and pressed states" (`BRIEF.md:38`). The
audits deliver:

| State | Source of truth offered | Problem |
|---|---|---|
| Enabled | sprite row `y=0` | fine |
| Pressed | sprite row `y=18` (transport), `y=9/27/45/73` (toggles) | fine |
| Active/on | toggle `y=30/73` | fine |
| **Hover** | **02 §19.4: "hover changes nothing (Winamp has no hover states — do not add them)"** | Contradicts `BRIEF.md:38`; contradicts shipped `hover_bg 0,51,0`; contradicts 05 GD-SPEC-0 which defines `hilite srgb(132,148,165)` as "focus ring / hover" |
| **Disabled** | **nothing, anywhere** | Every `.wsz` skin has zero disabled art. When the playlist is empty, or prev/next is at a queue end, or the EQ is off, or there is no track to seek, the control must still draw — and no doc says how |
| **Focus** | 02 §19.11: "the focus state is the *colour of the fill*, nothing else" | No keyboard focus ring on any control; the window ships `.NonActivating` (`app/main.blood:178`) so it may never be key |

The "no hover" rule is not merely unfashionable, it is **unimplementable for skins**: 03 §3.3
establishes that classic sheets encode exactly two transport rows and four toggle rows. If MacAMP adds
hover (which the brief demands, and which the app already has), then hover must be *derived* for every
skin — and no document specifies the derivation (brighten by what? invert the bevel? show a 1 px
outline?). The same hole exists for disabled.

**Required fix.** A states section that (a) fixes the legal state set per widget class, (b) defines the
**derivation rule** for hover/disabled on bitmap skins — proposed: hover = 1 device px `chrome.line.hi`
outline inside the control rect at 40% alpha-equivalent (hard pixels, no AA); disabled = face
`chrome.line.mid` desaturated toward `chrome.bg` with the ink ramped to 45% and *no* hover; (c) states
explicitly that 02 §19.4's "do not add hover" is withdrawn. **Acceptance:** each of the 33 main-window
hot zones is classed and has a drawn state for enabled/hover/pressed/disabled; a screenshot matrix
shows all four.

---

### AD-04 — Critical — The ticker, the most-watched element, is specified twice with three different numbers

| Property | 01 GD-MARQUEE | 03 F-MW-9 |
|---|---|---|
| Field | x 112…258, **146 px** | x 111…265, **154 px** ("clip at 265") — but the same section says "text field is 258−112 = **146** px wide" |
| Rate | "5 px/tick at the UI's 10 Hz tick = **50 px/s**" | "+5 px every 200 ms → **25 px/s**" |
| Separation | `"  ***  "` | `" *** "` (five chars, "25 px in bitmap mode") |
| Hold | 1 tick; 5 ticks for `songlen == -2` | 1 s; 5 s for `songlen == -2` |

03 contradicts *itself* inside four lines — the quoted range (111…265) and the quoted arithmetic
(258−112) cannot both be the field. 01 doubles the speed of 03 by assuming a 100 ms tick; 03's own §16
catalogue (`F-FX-2`, 200 ms) supports 03. The `***` separator is a 3-star vs 2-star difference that
changes the loop period by 5 px, i.e. the marquee rhythm.

This is not a cosmetic disagreement: 25 vs 50 px/s changes the *character* of the signature animation,
and a 146 vs 154 px clip changes where titles ellipsise. Whichever is right, one of the two docs is
wrong about the single most-recognised behaviour in the product.

**Required fix.** One row in a shared geometry table: `ticker: {x: 111, w: 154, clip: 265, rate_px_s:
25, step: 5, period_ms: 200, sep: " *** ", hold: {title: 1 s, stream: 5 s}}`, with the source
(`Ui.cpp:1160`, `main_command.cpp:382`) as the citation, and 01 §4 rewritten to reference it instead of
restating it. **Acceptance:** grep for `146` and `50 px/s` returns zero hits.

---

### AD-05 — Critical — The spectrum analyser has two incompatible implementations, a contradictory idle state, and one impossible geometry

| Question | 01 GD-SPEC | 04 VIS-01 / GD-01 |
|---|---|---|
| Bar count | "75 bars … each 1 px wide with 1 px gap" | "75 bands → 4-band average → **19 drawn bars at 4 px pitch**" |
| Data source | "worker computes **20** log-spaced values … UI **upsamples to 75 by linear interpolation**" | "add `Told.VisBands{[f64;75]}` … **no 4-bar averaging**" |
| Idle / stopped | "**MacAMP must not** [draw a demo pattern] — idle is a flat line" | "stopped (dot grid + **idle sweep**)" |
| Ramp | prose: "bright at the top, dim at the bottom … a function of height" | measured 16 hex values, explicitly "**not** a hue sweep … a heat ramp" |

Three defects:

1. **01's geometry is impossible.** 75 bars at a 2 px pitch need 150 px. The field is 76 px
   (04 §3.1, `draw.cpp:437`). 01's own sentence cannot be built inside the window it describes.
2. **01 and 04 propose opposite data paths.** Interpolating 20 bands up to 75 produces a smooth,
   fabricated comb with no information between the 20 real bands; 04's 75-band producer is the
   faithful path and explicitly recommends against averaging. A designer reading 01 will draw a
   smooth gradient of bars that no Winamp ever showed.
3. **The idle state is the first thing a user sees** (app launched, nothing playing) and the two docs
   disagree about whether it is a flat line or a moving sweep. 01 forbids the animation; 04 specs it.
4. **01's prose silently licenses the wrong palette.** 04's measured ramp is deliberately not a
   brightness gradient — indices 8–11 are four near-yellow steps to make mid-levels read "loud"
   early. 01's "bright at the top, dim at the bottom" describes a *different* artifact, and a designer
   working from 01 will produce a green→yellow→red hue sweep that 04 says is wrong.

**Required fix.** 04 owns the analyser; 01 §4 GD-SPEC is deleted and replaced with a pointer. Idle is
decided once: **stopped = dot grid only, no sweep** (matches the classic `draw_sa(NULL,…) ≈ clear` and
01's screenshot evidence); if a sweep is wanted it is a separate, opt-in "Demo" state. Bar count is
**19 at 4 px pitch** for the 76 px field (faithful) with the 75×1 px variant explicitly labelled a
remaster divergence and gated behind the same switch as §3.2. **Acceptance:** one analyser spec, one
palette table, and a screenshot of the stopped state.

---

## 3. The contradiction matrix (the real deliverable)

Every row is a property that appears in two or more documents with different values. This table is why
the corpus cannot be implemented as-is.

| Property | 01 | 02 | 03 | 04 | 05 | Product |
|---|---|---|---|---|---|---|
| Canvas scale | 4× | 1×/2×/1.5× | 4× | 1×/1.5×/2× | 1× | **1.5×** |
| Chrome bg | — | `#000000` | `#39395A` | — | `43,43,60` | `57,57,90` |
| Well / list bg | — | `#000000` | `pl.bg #2F374D` | `#000028` (vis) | `0,0,0` | — |
| Row ink | — | `#00FF00` | `#FFFFFF` (`pl.text`) | — | `0,255,0` | `0,255,0` |
| Selection fill | — | `#0000BC` | `#00C6FF` | — | `0,0,188` | `0,0,188` |
| Text on selection | — | white | near-black | — | white | — |
| Row height | — | 19 pt | 13 px (29 px window quantum) | — | 19 pt | 19 pt |
| List inset | — | 14 pt left / 24 right | 12 left / 20 right | — | — | 14 pt |
| Body type | 5×6 / 9×13 bitmap | 8 pt, 7 pt, **6 pt min** | **12 pt TrueType** (measured) | SF Mono/Inter at 2× | 8.0 / 9.0 / 7.0 pt | 8.0 mono |
| Ticker rate | 50 px/s | — | 25 px/s | — | — | — |
| Ticker width | 146 px | — | 154 px | — | — | — |
| Ticker font | 5 px advance bitmap | — | bitmap 5×6 **or TTF 12 pt** | — | — | — |
| EQ slider x | 78 + 18·i | — | `13 + 15·n` (§3.3, source sheet) / 78 + 18i (§5) | — | — | — |
| EQ presets UI | "two-scroll-area list" | 12 factory presets | **menu** (`winamp.q1`) | — | — | `PRESET_OPTIONS` (12) |
| Spectrum bars | 75 × 1 px | — | — | 19 × 4 px or 75 × 1 px | — | 20 bars, 3 px + 1 gap |
| Spectrum idle | flat line, no animation | — | — | dot grid + idle sweep | — | — |
| Hover | — | **none, by rule** | — | — | `hilite` used for hover | `0,51,0` shipped |
| Disabled | — | — | — | — | — | `_disabled` zones, no art |
| Motion | tick counts only | **"none"** | full catalogue + "stepped" | 60 fps, px/s | 120 ms press flash | — |
| Window shadow | — | "no shadows" | "no drop shadows **in chrome**" | — | "no shadows" | native macOS shadow |
| Tooltip | — | native menu | **native, rounded, vibrancy** | — | — | — |
| Destructive red | — | `#C03030` | — | — | — | — |
| Error red | — | — | — | — | `255,80,80` | `255,80,80` |
| Accessibility | **none** | one section | **none** | 1 mention | 1 mention | — |

Three observations that make the table worse than it looks:

- **The chrome colours form three unrelated families.** 02's world is pure black + pure green (a DOS
  terminal); 03's is a blue-grey plastic (`#39395A` / `#2F374D`); 05's is a third blue-grey
  (`43,43,60`). A library window built from 02 and a playlist window built from 03 will not read as
  the same application, and neither matches the product's shipped `57,57,90`.
- **The two selection colours are from different eras** and one of them (cyan) requires inverted text,
  which nobody specified. See AD-02.
- **The type ramps differ in *floor*, not just size** — 02 permits 6 pt, 05 permits 7 pt, 03 measures
  12 pt. A designer cannot tell whether the smallest legal text in this product is 6 pt or 12 pt.

---

## 4. High findings

### AD-06 — High — "Every feature has a design plan" is false for 18 features

The brief's requirement is per-feature design coverage. These have **no graphic-design specification
in any document** (or only a one-clause mention):

| Feature | Where the feature is defined | Design spec |
|---|---|---|
| **Mute** | BRIEF calls it "interaction-only" | None. Mute changes the volume slider's visible state (thumb at 0? struck-through speaker? lamp?) — unspecified |
| **Queue / "Play next"** | 02 QU-01…03 | None at all. It is a user-facing list with no geometry, no empty state, no reorder affordance |
| **Podcasts** | 02 PD-01…04 | None: no list, no episode row, no download progress, no played/unplayed marker |
| **Radio / station info** | 01 §2.8 | None. The metadata panel for streams has no layout |
| **Gracenote / auto-tag** | 02 MD-02, MD-03 | None: no progress, no per-row result, no conflict resolution |
| **Smart views / query language** | 02 DB-07 | None. A query surface exists with no UI whatsoever |
| **iTunes import** | 02 IM-01 | None: no progress, no duplicate resolution |
| **Transcoding / encoding** | 01 §2.11 | None |
| **CD audio** | 01 §2.13 | None |
| **Ratings column** | 02 §19.5 (width 60), 03 F-PL-08 | Width only. No glyph design: stars? 0–5? half-steps? hover-preview? |
| **Playlist "Save As" overwrite** | 02 PF-05 | None: no name field spec, no overwrite confirmation |
| **Skin load failure** | 03 §19.3 | None: what does the user see when a `.wsz` is corrupt? |
| **Keymap conflicts** | 03 §14 | None |
| **MilkDrop preset picker / shader fail** | 04 §2.5 | Overlay HUD only; no picker, no error state |
| **Visualizer: no preset loaded** | 04 | None |
| **Prefs ▸ Settings ▸ Advanced** | 05 GD-SPEC-2 lists the row | **The page itself has no GD spec** — safe mode, config folder, reset all live there |
| **Output "Write to folder…"** | 05 GD-SPEC-3 | The list row is spec'd; the folder picker and its failure/space-full states are not |
| **History flush on quit failure** | 02 HI-03 | None |

**Fix.** Add a coverage table to the front of the corpus with a column per feature and a hard rule:
no feature is `PORT` without a GD ID. Eighteen rows are currently empty.

---

### AD-07 — High — There is exactly one empty state in 594 KB

Grep for "empty"? One hit: `02 §19.5` `No tracks. Add a folder to start.` plus the `⌘O` hint. That is
the *library content pane*. Everything else has no defined appearance when it is empty, which is the
state a new user sees first:

- Main window with no track: 01 covers the marquee fallback ("app name + version") but not the LCD
  (blank? `0:00`? dimmed?), not the readouts (01 GD-BITRATE says blank not zero — good), not the
  analyser (disputed, AD-05), not the seek bar (thumb at 0? hidden?), not the transport (prev/next
  disabled how?).
- Playlist: 275 × 116 of black and a caption. No "drop files here", no hint.
- EQ preset menu with an empty `winamp.q1`.
- History, bookmarks, podcasts, queue, search results.
- Visualization with no audio: unspecified (AD-05).
- Library with a folder that has no audio in it (distinct from "no folder").

**Fix.** One empty-state pattern (7 pt, 60% ink, centred, one imperative sentence, one key hint) applied
to all eleven surfaces, plus a decision on whether the main window ever shows zero-state copy at all
(recommended: no copy, but *dimmed* LCD digits rather than blank).

---

### AD-08 — High — Error design is one sentence, and it contradicts the shipped app

`01 GD-ERR` is the entire error design in the corpus: "short and specific … shown in the marquee
position, not a modal — Winamp never opens a dialog for a failed track."

Unspecified: how long it stays, whether it can be dismissed, whether it can be recalled, what colour it
is (all ink is green; an error in green is invisible as an error), whether it interrupts the marquee
scroll, what happens when two errors occur in a row, and what the user can *do* (retry? reveal in
Finder? skip?). 05 defines `error srgb(255,80,80)` for plugin failures — a red that appears nowhere in
01's error plan.

And the product contradicts the rule: `app/panels.blood` ships an `error_panel` **modal overlay**
(03 §19.0 lists it), so "never a modal" is already false, and no doc reconciles the two.

**Fix.** An error token set (`error.ink`, `error.well`, `error.icon`), a duration and dismissal rule,
a distinction between *transient* (marquee, 5 s, replaced by the next message) and *blocking* (panel,
requires dismissal), and an explicit ruling on which of the two MacAMP uses for: unreadable file,
missing file, no output device, unsupported codec, network loss, skin failure.

---

### AD-09 — High — The material language has five registers and no rule for which applies where

| Register | Source | Conflicts with |
|---|---|---|
| Flat 1 px bevel, zero AA, no shadow, no radius | 02 §19.1, 03 §19.5, 05 GD-SPEC-0 | — |
| **Native macOS menu** (rounded, blurred, AA) | 02 §19.10, 03 §12 | the bevel rule |
| **Native macOS tooltip** ("rounded, vibrancy") | 03 §15 | the bevel rule |
| **Native macOS confirmation sheet** | 02 §19.8 | the bevel rule |
| **Anti-aliased remaster** (1 px glow at 20%, 8% vignette, AA scope) | 04 §3.2 | "never anti-alias a bevel" and "geometry and colour are invariant" |

04 §3.2 further contradicts *itself*: it states the remaster rule as "**geometry and colour are
invariant; only sampling density and frame rate change**", then in the same table adds a 1 px glow, an
8% vignette, a "spectrum-cyan" alternate ramp, anti-aliasing (which changes how colour is sampled at
edges), and a font substitution from 5×6 bitmap to **SF Mono/Inter**. Changing the typeface changes
glyph construction and width — that is typography, not sampling density. The paragraph licenses exactly
the drift it forbids.

Separately, **no document specifies a window shadow**, and every macOS window has one. 03 says "the
classic skin has no drop shadows" — true of the *chrome art*, false of the *window*. Combined with
`region.txt` shaped windows (`§2.3`), this is the classic macOS "floating sticker with no shadow" bug.

**Fix.** A register table: `skinned` (chrome, all interior surfaces), `native-chrome` (menus, sheets,
tooltips — allowed, and *only* these three), `remaster` (explicitly opt-in, per-surface, never mixed
inside one window). Restate the remaster rule as "geometry and palette are invariant; density, AA and
frame rate may change" and delete the glow/vignette/font-substitution rows or move them under a
clearly-labelled `DIVERGENCE` heading. Decide the window shadow in one line ("native macOS window
shadow on; chrome art never draws one").

---

### AD-10 — High — Two type ramps, two faces, and a font that contradicts the stated rule

- 02 §19.2: 8/7/6 pt, all **monospaced**, "numbers tabular by construction".
- 05 GD-SPEC-0: 8.0 / 9.0 / 7.0 pt, mono body, "9.0 for prose".
- 03 F-MW-9: ticker is "bitmap 5×6 **or TTF 12 pt**"; §19.5: "TrueType ticker/playlist **12 pt measured**".
- 04 §3.2: "**SF Mono/Inter** at 2×".
- Product: `ui.Font.sized(8.0, ui.FACE_MONO)` only.

Problems: (a) 12 pt vs 8 pt is a 50% difference for the same string in the same window; (b) **Inter is
proportional**, so the moment it appears the "numbers are tabular by construction" claim is false and
every right-aligned numeric column starts jittering; (c) 02 permits 6 pt — at 1.5× that is 9 device px,
below any legible floor, and 02's own accessibility section does not exempt it; (d) no document states
a baseline grid, so "19 pt row with 8 pt text" has 11 pt of unexplained leading and no rule for where
the baseline sits inside the row.

**Fix.** One ramp: `7.0` (readout, uppercase, tracked), `8.0` (body), `9.0` (prose/empty state),
`12.0` (nothing — delete). One face: the mono. Delete Inter. State the baseline: `row 19, text 8,
baseline at +13 from row top`, so every list in the product shares a horizontal rhythm.

---

### AD-11 — High — No focus model, and the shipping window cannot take focus

`app/main.blood:178` sets `focus: .NonActivating`. Meanwhile:

- 03 §19.2 requires "four key maps (Main/PL/EQ/Global) **selected by focus**";
- 03 F-MW-2 defines four caption states that encode "active";
- 02 §19.11 defines focus purely as a fill colour;
- 05 GD-SPEC-0 defines `hilite` as "focus ring / hover" — a focus ring that appears nowhere else.

macOS gives exactly one key window. Winamp's model is four independently-active captions with an
internal focus notion. Nobody has resolved: when MacAMP is frontmost but the EQ is clicked, which
caption is lit? When MacAMP is *not* frontmost, do all four dim (macOS) or does the last-active stay
lit (Winamp)? What draws a focus ring on a canvas-drawn button, and is it visible at all given "no
chrome AA"?

**Fix.** A three-state focus model stated once: `key` (app frontmost + this window), `sub-key`
(frontmost app, focus in another MacAMP window), `inactive` (app backgrounded), with a drawn treatment
for each caption and a decision on the focus ring (recommended: none on hot zones — Winamp has none —
but a 1 px `hilite` inset on the *list* and *text field* focus, which does exist in the reference).
**Acceptance:** a screenshot with four windows open and the EQ focused, frontmost and backgrounded.

---

### AD-12 — High — Accessibility exists in one document out of five, and fails on its own numbers

`grep -ci 'voiceover|accessib|reduce motion|contrast'`: **01 = 0, 03 = 0**, 02 = 2, 04 = 1, 05 = 1.
The document that owns every visible control (03) has none. 02 §19.12 is a genuine four-point floor and
is the best a11y text in the corpus — but its own tokens violate it (see §8): the missing-file marker at
7 pt / 45% ink computes to **3.45:1**, and the destructive button label at `#C03030` computes to
**3.71:1**, both below the 4.5:1 needed at those sizes. The floor also says "never encode state in
colour alone" while the *entire* focus model in §19.11 is "the focus state is the colour of the fill".

Missing across the corpus: VoiceOver for canvas-drawn chrome (03 draws everything as `ui.canvas` — a
canvas is one accessibility element unless rows are exposed, and 02 asks for table semantics in the
library but not for the playlist, EQ, or main transport); reduce-motion (the marquee and analyser must
have an off switch); and any statement about the `.NonActivating` window's effect on assistive tech.

**Fix.** Move 02 §19.12 into a shared `07-B. Accessibility` section that binds all five docs; fix the
two failing tokens (`(missing)` to 70% ink, destructive to `#E05A5A` — 5.9:1); add a reduce-motion rule
(marquee advances on track change only; analyser falls instantly); require an AX tree for the transport
(5 buttons + seek + volume + toggle) regardless of canvas rendering.

---

### AD-13 — High — Playlist geometry: no two documents agree on how many rows fit

| Source | Row pitch | Rows at 275 × 116 |
|---|---|---|
| 03 §2.1 quantum `20 + n·29 + 38` | 29 px | **2** |
| 03 F-PL-1/F-PL-4 "row pitch = measured font height … 13 px in practice" | 13 px | **4.46** (non-integer, so the window can never be full) |
| 02 §19.1 / 05 GD-SPEC-0 | 19 pt | **3.05** |
| Product `PLAYLIST_VISIBLE_ROWS = 3` | 19 px | 3 |

The canonical playlist is 275 × 116 and there are three incompatible answers for the most obvious
visible property it has. Note also that 03's quantum and 03's own row pitch disagree with each other:
`(116 − 20 − 38) / 29 = 2` but `(116 − 20 − 38) / 13 = 4.46`, so the window sizing rule and the row
rendering rule cannot both be true.

**Fix.** Row pitch is a token (`row.h = 19`), the window height is `20 + n·19 + 38`, and one screenshot
of the default playlist proves the count. 03's 29 px quantum is a *resize* quantum, not a row height —
say so explicitly.

---

### AD-14 — High — EQ presets are a menu in one doc and a scrollable list in another, with no long-list behaviour

- 03 F-EQ-6: "Left-click opens the presets menu (Load / Save / Presets submenu built from `winamp.q1` +
  the factory list)."
- 01 GD-EQ3: "two-scroll-area list matching the skin's preset box; `Default` pinned first".
- 02: 12 factory presets in `panels.blood`.

Unspecified in both: what happens at 50 presets (scroll arrows? submenu columns? search?), whether the
current preset is checked, how "modified since load" is shown (01 says the list "drops to none" — but
where is that visible?), what the save dialog looks like, whether a preset can be renamed or deleted,
and the file-association rule (01 says save goes to the *folder* library when the track has a folder —
a rule with no visible affordance telling the user which library is being written).

**Fix.** One control: a menu with a scroll cap of 20, then a "More presets…" submenu; checkmark on the
active preset; a `*` suffix on the menu item when modified; the save dialog specified as a 275-wide
panel with a name field, a target-library selector (Global / This folder) and a conflict rule.

---

### AD-15 — High — 05's Preferences window has no place in a 275-wide product

`05 §12`: "1 Winamp dialog unit (DLU) is used as 1 pt … That makes the Preferences window **386 × 256
pt** — the right size for a macOS utility window."

At the shipping 1.5× that is **579 × 384 device px** — 2.1× the width of the player, 1.9× its height.
At BRIEF's 4× it would be 1544 × 1024. The document also asserts the classic skin renders "at native
1×", which is false (AD-01). The preferences tree (99 pt) and page host (272 pt) are inherited straight
from a Windows `.rc` with no redesign for macOS conventions (no toolbar, no search, no per-page
scroll), and the "Close" button is a **99 × 14 pt default button at (5,238)** — i.e. a Return-key
button in the bottom-left corner, which is wrong on macOS on both counts (default button belongs
bottom-right; closing is `⌘W`, not a button).

**Fix.** Either (a) restate the prefs window at the shipping scale with a macOS-correct footer
(`Cancel` left, `OK`/`Apply` right, `⌘W` to close), or (b) decide the prefs surface is a native
macOS settings window and hand it to AppKit, keeping only the *content* rules (tokens, rows, chips)
from 05. Pick one; right now the doc asserts a Windows-shaped window inside a 275-px design system.

---

## 5. Medium findings

| ID | Finding | Evidence | Fix |
|---|---|---|---|
| AD-16 | **Motion has no owner.** 02 §19.11 says "Motion: none." 05 specs a 120 ms press flash. 04 specs a 1.7 s preset blend and a 5 s HUD fade. 03's catalogue is classic-only and excludes all new surfaces. No reduce-motion rule anywhere. | 02 §19.11, 05 GD-SPEC-4, 04 GD-F/G | One motion table with `{property, from, to, duration_ms, easing: none\|linear, reduce_motion: instant}` covering: press flash, marquee, analyser, shade toggle, preset blend, HUD fade, prefs page swap. Default easing is `none` per 03 — say it once. |
| AD-17 | **Header/footer hierarchy in the library is not budgeted.** 550 × 232 window: 12 pt header + 12 pt footer + 14 pt column header = 38 pt (16%) of chrome, leaving 194 pt for rows. 02 never states the row count that results, nor what the footer does when the window is at its 275 minimum. | 02 §19.5 | State `rows = floor((h − 12 − 14 − 12) / 19)` and give a 275-wide collapsed layout. |
| AD-18 | **Sort triangle is 5 × 3 pt.** At 1.5× that is 7.5 × 4.5 — not a renderable axis-aligned shape, and at 4× it is 20 × 12 with a 5:3 aspect that reads as a smudge. No alternative is spec'd. | 02 §19.5 | Define the indicator as a 3-step pixel triangle at 1× (▲ = 5×3 built from rows of 1/3/5) and give the 1.5× and 2× variants explicitly. Same for the 4 × 7 playing-row marker. |
| AD-19 | **Drag-and-drop has no target state.** 03 F-MW-22 ports drop-onto-window behaviour; nothing draws it. No highlight, no count badge, no rejection state for a non-audio file, no rule for dropping onto the playlist vs the main window. | 03 F-MW-22 | A drop-target state: 1 px `chrome.line.hi` inset on the whole window, marquee replaced by `Drop to enqueue 12 files` / `Can't play .txt`, reverting on exit. |
| AD-20 | **Scrollbars are unspecified for every new list.** 02/05 say "every scrollable list" but give no thumb minimum, no overlay-vs-legacy decision, no hover, no "more below" affordance. 03 specs only the classic 8 px PL scrollbar. | 02 §19.5, 05 GD-SPEC-0, 03 F-PL-6 | Adopt the classic 8 px scrollbar for all in-window lists (consistent with the material rule), thumb min 18, no overlay, no hover; state that macOS overlay scrollers are suppressed. |
| AD-21 | **Ratings have a width and no design.** 60 pt column, nothing else. | 02 §19.5, 03 F-PL-08 | 5 × 9 pt glyph cells, filled/hollow, click-to-set with a 1-step preview on hover — or delete the column from 1.0. |
| AD-22 | **The 1 px relationships inside the bevel are never enumerated.** The docs say "raised = hi top/left, lo bottom/right, mid face"; nobody states what happens at 1.5× where one line is 1.5 px. | 03 §19.5 | A bevel primitive definition: `raised(rect, 1 logical px) → hi at floor(x·s), lo at ceil((x+w)·s − 1)`, with worked examples at 1×/1.5×/2×. |
| AD-23 | **Window shadow, shaped windows, and the sticker problem.** `region.txt` masks + native shadow + no rule. | 03 §2.3, §19.5 | "Native shadow on; chrome art draws none; shaped windows keep the shadow" and a screenshot of one shaped skin. |
| AD-24 | **Scan progress strip geometry does not fit.** "A 232 × 44 strip" in a 550 × 232 window; where it sits, and whether the content list shrinks or is overlaid, is unstated. 44 pt is also taller than the 38 pt bottom bar — a new chrome metric with no family resemblance. | 02 §19.7 | Place it inside the footer (12 pt) or as a 232-wide panel pinned bottom-left; give the collapsed state's exact height. |
| AD-25 | **Seek-thumb motion is triple-spec'd.** 01: "the thumb does not animate between frames — it steps". 03 §16: "the 100 ms clock tick is visible on the seek thumb; keep it". 04 §3.2: "decay expressed in px/s so speed is identical" at 60 fps. | 01 GD-POSBAR, 03 §16, 04 §3.2 | One rule: thumb position updates on the 100 ms position message, hard-set, never interpolated; at any UI frame rate the thumb simply holds. |
| AD-26 | **The EQ "PRESETS" button, the `AUTO` button and the graph have no disabled state** when EQ is off — the graph keeps drawing a live curve for a disabled EQ in every doc's silence. | 01 GD-EQ1, 03 F-EQ-3/4 | EQ-off: curve and preamp line at 45% ink, sliders still draggable (Winamp does this), bands visibly "cold". |

---

## 6. State-coverage matrix

`●` spec'd, `◑` partial, `—` absent. This is the table the brief's "enabled/disabled/active/hover/pressed"
requirement should have produced.

| Surface | enabled | hover | pressed | active/on | disabled | focus | error | empty | loading |
|---|---|---|---|---|---|---|---|---|---|
| Transport buttons | ● | **—** | ● | ● | **—** | **—** | — | — | ◑ (buffer lamp) |
| Titlebar buttons (4) | ● | **—** | ● | ◑ (AOT) | **—** | — | — | — | — |
| Toggles (shuffle/repeat/EQ/PL) | ● | **—** | ● | ● | **—** | — | — | — | — |
| Volume / balance | ● | **—** | ● (thumb) | ◑ (mute) | **—** | **—** | — | — | — |
| Seek bar | ● | **—** | ● | — | **—** | — | — | **—** | ◑ |
| LCD clock | ● | — | — | ◑ (time-left) | **—** (no track) | — | ◑ | **—** | ◑ (frozen) |
| Ticker | ● | — | — | — | — | — | ◑ (text only) | ◑ | ◑ |
| Readouts (kbps/kHz/mono) | ● | — | — | ● | ◑ (blank) | — | — | ◑ | — |
| Analyzer / scope | ◑ | — | — | ● | — | — | — | **—** | ◑ |
| EQ sliders | ● | **—** | ● | ● | **—** (EQ off) | **—** | — | — | — |
| EQ graph | ● | — | — | **—** | **—** | — | — | **—** | — |
| EQ ON/AUTO | ● | **—** | ● | ● | **—** | — | — | — | — |
| EQ presets menu | ● | **—** | ● | ◑ (check) | — | **—** | **—** | **—** | — |
| PL rows | ● | — | ● (drag) | ● | ◑ (missing = dim) | ● (fill colour) | **—** | **—** | ◑ |
| PL scrollbar | ● | **—** | ● | — | **—** | — | — | — | — |
| PL add/rem/sel/misc | ● | **—** | ● | — | **—** | — | — | — | — |
| Library list | ● | — | ● | ● | ◑ | ◑ | ◑ | ● | ● |
| Library sidebar | ● | **—** | ● | ● | — | ● | — | **—** | — |
| Buttons (05 `classic_button`) | ● | ● | ● | ● | ◑ (40% rim, chips only) | **—** | — | — | — |
| Chips (file types) | ● | **—** | ● | ● | ● (OS-refuse) | **—** | — | — | — |
| Prefs tree | ● | **—** | ● | ● | — | ◑ | — | **—** | — |
| Menus (native) | ● | native | native | ◑ (check) | ● (40%) | native | — | **—** | — |

Column totals: **hover — 1 of 22**, **disabled — 4 of 22 (none on the player itself)**, **empty — 2 of 22**,
**error — 3 of 22**. The brief asks for five states per control; the corpus delivers one to three.

---

## 7. Typography and hierarchy

Specific defects, beyond AD-10:

1. **7 pt uppercase with 0.5 pt tracking** (02 §19.2) is under one device pixel of tracking at 1.5×
   and exactly 1 at 2×. At 1× it is sub-pixel and will either round to 0 or to 1, inconsistently
   between renderers. Section headers need a tracking value in *device* px at each scale, or drop the
   tracking.
2. **"7 pt monospace, right-aligned" for numeric columns** with no stated digit width means the column
   width (26/36/60) and the content width are unrelated. A 9:59:59 duration in 7 pt mono is ~29 pt;
   the Time column is 36 — fine — but the number column is 26 and 4-digit track numbers do not fit.
3. **No hierarchy between "the file name" and "the metadata".** 02 renders the row as
   `N. Title` + `artist · album` both in the same green at 8/7 pt; 03 renders a single
   `N. Title  m:ss`. These are two different information models for the same row, and neither states
   which element carries the eye first.
4. **The window title is 8 pt bold as-typed** (02 §19.2) while every classic caption is 5×6 uppercase
   bitmap (03 F-PL-3 requires `CharUpperW`). Title case and uppercase coexist in one product.
5. **No line-height / baseline token** anywhere (see AD-10).
6. **05's "9.0 for prose"** appears once, in a table, and never in a layout; the plugin page intro text
   is then specified as "9 pt mono, ink, 2 lines" (GD-SPEC-3) inside a 272 × 246 page — two lines of
   9 pt mono at 272 pt wide is ~45 characters per line, which is below the ~60 needed for the sentence
   quoted. The ASCII wireframe shows it fitting, so the wireframe is not to scale.

---

## 8. Legibility audit (computed, WCAG 2.1)

| Pair | Where specified | Ratio | Verdict |
|---|---|---|---|
| `#00FF00` on `#000000` | 02, 05 | 15.30:1 | ✓ |
| `#00FF00` on `#39395A` | 03 chrome | 8.03:1 | ✓ |
| `#00FF00` on `43,43,60` | 05 chrome | 10.11:1 | ✓ |
| `#00FF00` on `#2F374D` | 03 `pl.bg` | 8.62:1 | ✓ |
| white on `#0000BC` | 02 selection | 12.17:1 | ✓ |
| near-black on `#00C6FF` | 03 selection | 10.52:1 | ✓ (as written) |
| **white on `#00C6FF`** | **the mix an implementer will produce** | **2.00:1** | **✗ fail** |
| `#C03030` on `#000000` | 02 destructive | **3.71:1** | **✗ fail at 7–8 pt** |
| `#FF5050` on `#000000` | 05 error | 6.52:1 | ✓ |
| ink at 60% on black (empty state) | 02 §19.2 | 5.56:1 | ✓ (marginal) |
| **ink at 45% on black (missing marker)** | **02 UI-02** | **3.45:1** | **✗ fail** |
| ink at 70% on black (inactive sidebar) | 02 §19.5 | 7.37:1 | ✓ |
| disabled 40% ink | 02 §19.10 | 2.90:1 | ✓ exempt (disabled) |
| `#798A9E` on `#2F374D` (scrollbar) | 03 `pl.gutter` | 3.35:1 | ✓ pass 3:1 non-text, barely |

Two genuine failures, both in 02, both in the document that claims the accessibility floor. Fix the
tokens, not the floor.

---

## 9. Score

Scored against the requirement in the prompt ("every feature has a graphic-design plan"), not against
the beauty rubric (which needs renders).

| Axis | Max | Score | Why |
|---|---|---|---|
| Feature → spec coverage | 20 | 13 | Broad but 18 features have none (AD-06) |
| Cross-document consistency | 15 | 3 | 24 contradicting rows (AD-01/02/04/05/13) |
| State completeness | 15 | 4 | Hover 1/22, disabled 4/22, empty 2/22 (AD-03, §6) |
| Typography / hierarchy / spacing | 15 | 8 | Real ramps exist but disagree; no baseline grid (§7) |
| Colour & material language | 10 | 5 | Within-doc sound, across-doc three families (AD-09) |
| Scalable geometry | 10 | 2 | Four factors, shipping factor absent, 1.5× rule impossible (AD-01) |
| Motion spec | 5 | 3 | 03's catalogue is excellent; new surfaces unowned (AD-16) |
| Accessibility | 5 | 2 | One doc of five; two own-token failures (AD-12) |
| Faithfulness discipline (measured vs invented) | 5 | 3 | 04 is exemplary; 01's prose invents, 02 invents a 2nd language |
| **Total** | **100** | **43** | Any Critical caps at 45; five Criticals open |

**What is genuinely good and should not be lost:**

- `03 §16` — the motion catalogue with source lines and the "stepped, never eased" rule. This is the
  single best piece of design specification in the corpus and should be the model for every other
  table.
- `05 GD-SPEC-3` — ASCII wireframes with *verified* `.rc` rects, per-page deltas, and explicit
  rejections ("Get plug-ins: REJECT — do not replace it with a 'Learn more' link that goes nowhere").
  That sentence is worth more than a page of adjectives.
- `04 §3.1` — the 16-step measured heat ramp with hex values and the explanation of *why* indices 8–11
  are four near-yellows. The only place in 594 KB where a palette decision is explained by its
  perceptual purpose.
- `02 §19.1` — the prohibition list (no gradients, no radius, no shadows, no colour outside the table).
  Correct discipline; it just needs to be the *only* one, not one of five.
- `03 §2.2` — "hit regions are not the drawn rectangles". The kind of finding that only comes from
  reading the source, and it will save weeks.

---

## 10. Must-fix list (ordered, blocking)

Each item is a gate: the design corpus is not "done" until all ten pass. Ordered by leverage — item 1
unblocks 2, 3, 5.

| # | Must fix | Owner doc | Acceptance test |
|---|---|---|---|
| 1 | **One scale authority.** Declare the shipping factor, re-emit every measured constant in a table at that factor, kill the "at 4×: …" prose everywhere else. If 1.5× ships, the canvas is 413 × 174 and 275 × 1.5 = 412.5 is documented as the reason. | new `07-A` + edits to 01, 02, 03, 04, 05 | Full main-window rect table at the shipping scale; the 1.5× render shows no ticker glyph collision |
| 2 | **One token table.** Single source for chrome, well, ink, sel.bg+sel.fg (atomic pair), error, destructive, rule. Every doc cites it instead of restating. | new `07-B` | `grep -c '39395A\|2F374D\|00C6FF\|43,43,60'` in 01–05 returns only references to `07-B` |
| 3 | **A state model with derivation rules** for hover/disabled on bitmap skins; withdraw 02's "do not add hover". | new `07-C` | 33 main hot zones × 4 rendered states; screenshot matrix |
| 4 | **Resolve the five Critical conflicts** (ticker ×3, analyser ×4, selection pair, row height, scale) with one number each and a one-line citation. | 01 §4, 03 F-MW-9, 04 VIS-01, 02 §19.4 | No property appears twice with two values in the matrix |
| 5 | **Empty + error + loading states** for all 22 surfaces, one pattern each, one duration each. | 01 GD-ERR, 02 §19 | Screenshot of: empty playlist, no-track main window, failed-track error, first-run library |
| 6 | **One type ramp, one face, one baseline.** Delete 6 pt, delete 12 pt, delete Inter. | 02 §19.2, 03 §19.5, 04 §3.2 | Every text size in the corpus ∈ {7, 8, 9}; no proportional face named |
| 7 | **Accessibility binding all five docs**: shared section, fixed tokens (`(missing)` → 70%, destructive → ≥4.5:1), reduce-motion rule, AX tree for canvas chrome. | new `07-D`, from 02 §19.12 | Contrast CI green; marquee off-switch; VoiceOver reads transport |
| 8 | **Motion table for new surfaces** (press flash, preset blend, HUD fade, prefs swap, drop target) with `reduce_motion: instant`. | 03 §16 extended | Every animated property has duration + easing + reduce-motion value |
| 9 | **Close the 18-feature design gap** or mark each `DEFER` with a reason. No feature is `PORT` without a GD ID. | all | Coverage table has no empty cell in the GD column |
| 10 | **MacOS-shell decisions**: focus model (key / sub-key / inactive), window shadow, native-vs-skinned register table, prefs footer convention. | 03 §19.5, 05 §12 | Four-window screenshot, frontmost and backgrounded, with the focus rule visible |

---

## 11. If I could only say one thing

The corpus is 594 KB of **measurements** and about 12 pages of **design**. It answers "where is the
ticker" three times and "what colour is a selected row" three times, and never answers "what does a
disabled seek bar look like" once. The fix is not more auditing — it is one short normative document
(tokens, scale, states, type, motion, a11y) that all five audits defer to, with the audit prose
reduced to *citations of it*.

Until that exists, any implementer will pick the numbers they read first, and the five documents will
have produced six designs.
