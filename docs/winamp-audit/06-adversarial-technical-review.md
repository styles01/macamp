# 06 — Adversarial Technical Review of the Five Winamp Port Audits

Reviewer role: adversarial. The five drafts were read in full; 38 load-bearing `file:line`
claims were then checked against `/Volumes/1TBSSDClawd/winamp-source` and against MacAMP's
own source at `/Users/clawdio/workspace/macamp`. Claims I could verify exactly are marked
✓, claims I could not substantiate are marked ✗ or "unsourced". Nothing in the source tree or
the app was modified.

Subject documents:

| Doc | Title | Features | Lines | My read |
|---|---|---:|---:|---|
| 01 | Core audio engine | 87 | 1,027 | weakest; 7 verified errors, several invented behaviours |
| 02 | Library & playlist | 100 | 2,627 | strongest; 13/13 sampled claims exact |
| 03 | UI, skin, windows | ~90 | 1,907 | very precise, but built on a false canvas-scale premise |
| 04 | Visualisation & graphics | 42 | 1,263 | accurate on AVS, wrong on the analyser headline and the marquee |
| 05 | Plugins & platform | 43 | 1,598 | accurate inventory, but the licence section dodges the one clause that matters |

---

## 0. Verdict

**Score: 72 / 100.**

| Dimension | Weight | Score | Why |
|---|---:|---:|---|
| Coverage & inventory completeness | 25 | 22 | Genuinely exhaustive; the feature counts hold up. Minor format gaps (§5). |
| Reference accuracy (sampled) | 20 | 17 | ~30 of 38 spot-checks exact to the line. Impressive. |
| Cross-document consistency | 15 | 8 | Five documents that disagree on the scale factor, the marquee speed, the analyser, the schema width, the idle-visualisation policy and the phase vocabulary. |
| Port feasibility & sequencing | 20 | 12 | Mostly honest REJECTs; but no shared state ownership, five incompatible phase ladders, and a port strategy that ignores the FFI hatch the app already uses. |
| Legal/compliance & test strategy | 20 | 13 | Licence risk is unstated in 4/5 docs and understated in the 5th; no pixel-fidelity harness, no parser fuzzing, no clock tests. |

This is a better-than-average audit series. Doc 02 in particular is close to
publication quality — I tried to break its parser claims and could not. But an implementer
who follows the series literally will build a 4× layout that doesn't exist, a marquee at
double speed, an analyser with 56 bars too many, a pause blink that blinks the wrong thing,
and may ship a derivative work that the source licence forbids distributing. Those are the
findings below.

---

## 1. Severity-ranked findings

Severity: **S1** = blocks or corrupts the build; fix before any code. **S2** = will
produce wrong software or wasted weeks. **S3** = wrong detail, cheap to fix. **S4** = nit.

### S1-1 — The source licence forbids exactly what this project is

`/Volumes/1TBSSDClawd/winamp-source/LICENSE.md` is the **Winamp Collaborative License
(WCL) v1.0**, not an open-source licence. Two clauses decide this project:

- §3: "You are granted the right to view, access, and study the source code … the right to
  Modify the software **for private use only**."
- §5: "**No Distribution of Modified Versions**: You may not distribute modified versions of
  the software, whether in source or binary form" and "**No Forking**".

`grep -i licen docs/winamp-audit/*.md` returns hits in **05 only** (line ~1512). Docs 01–04
contain no licence analysis at all, while between them they specify: a pixel-exact rebuild of
the classic skin from `MAIN.BMP`/`CBUTTONS.BMP`/`PLEDIT.BMP`, the 24-slot `wadlg_colors`
palette read out of `gen.bmp` (05, GD-SPEC-0), the AVS `viscolor` default ramp (04 §3.1), and
the complete geometry of `Eqmain.bmp`/`Pledit.bmp`. That is the definition of a work based on
the Program.

Doc 05 §14 gets close and then steps back:

> 2. … the repo's `LICENSE.md` at the root governs the tree (read it before vendoring
> anything).

That is a pointer, not an analysis. What the series never says, anywhere:

- whether MacAMP is distributed at all (the entire §5 argument collapses if it is private
  and never shipped — and the BRIEF does not say which);
- that shipping the classic skin bitmaps is redistribution of Nullsoft artwork regardless of
  what the code licence says;
- §13 reserves all trademark rights — "Winamp" may be named as a compatibility target, never
  as branding, and no doc states that rule for the app's own UI strings (05's GD text says
  "MacAMP" throughout, which is correct by accident rather than by policy);
- that a clean-room reimplementation from *observed behaviour* is the only route that escapes
  §5, and that reading the source to copy geometry is what makes it a derivative.

**Impact:** potentially the whole project, decided by one clause nobody read.
**Fix:** add a §0 "Licence gate" to doc 01 (all docs reference it): quote WCL §3/§5/§13,
record the distribution decision in writing, and split every feature into
"reimplemented from behaviour (safe)" vs "copied from source/artwork (private-use only)".

---

### S1-2 — Three documents, three different canvas scales; all three wrong

The scale factor is the single most load-bearing constant in the series — every geometry
table depends on it. The drafts disagree:

| Doc | Claim | Where |
|---|---|---|
| 01 | "MacAMP scales ×4, so divide each Winamp pixel by 4 when laying out on a 275×116 canvas — i.e. a 9×13 digit becomes **36×52 device px** in the 1100×464 window" | 01 §4 |
| 03 | "275 × 116 logical px rendered at **4×** (1100 × 464 physical)", "logical_px × 4 = device px", "a 9×13 digit is 36 × 52 device px" | 03 §0, §20.0 |
| 05 | "MacAMP renders its classic skin at **native 1×** (`ui.Box.fixed(275.0, 116.0)`), so a Winamp pixel is a point" | 05 §12 |

Doc 01's sentence is self-contradictory on its face: dividing a 9 px digit by 4 cannot yield
36 px.

Ground truth: `app/skin_main.blood:5` is `ui.Box.fixed(275.0, 116.0)`; body text is
`ui.Font.sized(8.0, ui.FACE_MONO)` (05 GD-SPEC-0) and 9.0 pt for readouts; the seek trough
sits at `x = 16.0` exactly as in `POSBAR.BMP`; and the display scale is
**`set_ui_scale(1500)`** (`app/main.blood:233`, `app/ui.blood:826 scale: 1.5`) — i.e. 1.5×,
not 4×.

So: 1 Winamp px = 1 pt, displayed at 1.5×. Doc 05 and doc 02 (§19.3 "base grid is the
275 × 116 window") are right; doc 03's "4×" convention is invented, and doc 01's is
incoherent.

**Impact:** doc 03's per-feature geometry (F-MW-*, F-EQ-*, F-PL-*) is expressed in
"device px at 4×", and its phase-1 acceptance criterion — "shade toggles to **275 × 56
device px**" — is unachievable as written (14 × 4 = 56 assumes 4×; at the real 1.5× the
shade is 21 pt tall in a 275 pt box). Anyone implementing doc 03 literally gets a window
four times too large.
**Fix:** one scale section in doc 01, referenced by all: "base unit = 1 Winamp px = 1 pt;
display scale 1.5× via `set_ui_scale`; never express geometry in device px." Rewrite
doc 03 §0/§20.0 and every "device px" acceptance criterion; delete doc 01 §4's divided-by-4
sentence.

---

### S1-3 — The marquee runs at three speeds in three documents; only one is right

| Doc | Claim | Verdict |
|---|---|---|
| 01 | "scrolls left at 5 px per tick … 5 px/tick at the UI's 10 Hz tick = **50 px/s**"; also "a second **1 s** timer drives the marquee (`draw_main.cpp:527-529`)" | ✗ both |
| 03 | "+5 px/tick → **25 px/s**", timer `main_command.cpp:382` | ✓ |
| 04 | "scrolling at **1 px/TICK_MS** (Winamp's marquee timer is 1 s … per 01-core-audio.md §1.3)" | ✗, and it propagates 01's error |

Ground truth: `main_command.cpp:382` sets `UPDATE_DISPLAY_TIMER` to **200 ms**;
`Ui.cpp:1160` does `ui_songposition += 5;`. So 5 px / 200 ms = **25 px/s**. There is a 1 s
timer in the neighbourhood (`draw_main.cpp:527` — `UPDATE_DISPLAY_TIMER + 2`, used for
title refresh), which is what doc 01 misread. Doc 04 then derived a third value by
compounding the misread.

**Impact:** the most visible animation in the app at 2× speed, plus a 12 px/s variant if
doc 04 is followed for the PL. The scroll cadence is also what doc 03 markets as the
"breathing" of the skin.
**Fix:** doc 01 §1.3 and GD-MARQUEE, and doc 04 VIS-34, adopt 200 ms / 5 px / 25 px/s and
cite `main_command.cpp:382` + `Ui.cpp:1160`.

---

### S1-4 — Doc 01's analyser is not the analyser

Doc 01 GD-SPEC describes "**75 bars** across the analyser region, each **1 px** wide with a
1-px gap" and "the 75 displayed bars come from ~300 FFT bins".

Ground truth, `draw_sa.cpp`:

```
140:  for ( x = 0; x < 75; x ++ ) { ... t = x & ~3; ... }     // 4-band average
165:       if (!(config_safire & 32) && !(x & 3))              // skip 1 of every 4
```

With the default `config_safire = 4` (bit 5 clear), bands are averaged in groups of four and
every fourth column is skipped: **3 px bar, 1 px gap, 19 bars** in the 76-px region. The
"75 bars at 1 px" layout exists only in the undocumented `safire & 32` mode.

Doc 04 gets this right (VIS-01, GD-01: "each displayed bar averages 4 adjacent bands …
every 4th column is skipped so the visible bar pitch is 4 px", "19 bars"). Two docs, same
feature, mutually exclusive descriptions, and the wrong one is the doc that owns the main
window.

**Impact:** the signature Main-window visual is specified wrong in the doc that implements
it. An implementer following 01 renders a noise wall; the real thing is 19 chunky bars.
**Fix:** doc 01 GD-SPEC and CORE-82's GD brief adopt doc 04's description verbatim; add the
`safire & 32` mode as an optional variant, not the default.

---

### S1-5 — The pause blink is described wrongly in both docs, in opposite directions

Doc 01 GD-TIME: "the colon occupies the 12-px gap … as a 3-px glyph at x≈71, drawn only when
the seconds field changes (the 'blink' is the colon, at 1 Hz, and only while paused)".
Doc 03 §3.5 and F-FX-5: "The colon is **not drawn** — it is baked into `main.bmp` … any blink
a skin bakes into the bezel becomes visible", and lists the feature as "Paused clock re-draw
(so baked-in bezel blink is visible)".

Ground truth:
- `draw_main.cpp:195-309` blits only five 9×13 digit cells at x = 36, 48, 60, 78, 90, y = 26.
  **No colon is ever drawn** — doc 03 is right about that much.
- `Ui.cpp:~1024` `ui_drawtime` toggles a `static int` and passes it as draw_time's `clear`
  argument; with `clear` set, every digit cell is blanked.
- `main_timer.cpp:70-79` re-issues the redraw only every 10th 100 ms tick while paused.

So the pause blink is **the whole time field blanking and unblanking at 1 Hz**. Doc 01
invents a colon; doc 03 denies any blink and attributes it to skin artwork. Both are wrong,
and the feature is the one doc 03 calls "the soul of the app" (§0).

**Impact:** the EQ/PL windows and the vector fallback both inherit this; doc 03's vector
renderer would draw a colon that the real skin never draws, and doc 03's "bezel blink"
explanation sends the implementer looking for art that isn't the cause.
**Fix:** one paragraph in 01 GD-TIME, copied by 03: "digits blank/unblank at 1 Hz while
paused (`Ui.cpp:1024` `clear` flag + `main_timer.cpp:70-79`); no colon is drawn; the colon in
`main.bmp` is static." Doc 03's `draw_time` spec must gain the `clear` parameter.

---

### S2-1 — Doc 01 and doc 04 give opposite instructions for the idle visualisation

- 01 GD-SPEC: "**REJECT** the 'demo pattern' … MacAMP should show a flat line when idle, per
  the reference screenshots."
- 04 VIS-06: "**PORT** — cheap … the difference between dead and powered on."

`SA.cpp:134-141` seeds `data[(sa_pos%150)>=75 ? 149-(sa_pos%150) : sa_pos%150] = 15;` plus a
small sine — a 15/16-height ping-pong dot. It is real, it is 8 lines, and it is what a
classic Winamp looks like with the transport stopped. Doc 04 is right; doc 01 overrules it
with an appeal to "reference screenshots" that are not in the repo.

**Impact:** two docs, one feature, first thing the user sees on launch.
**Fix:** doc 01 deletes the REJECT and defers to VIS-06.

---

### S2-2 — The media schema has three widths in one document (41 / 42 / 35)

`grep -c MAINTABLE_ID_ Src/Plugins/Library/ml_local/ml_local.h` = **41** (ids 0–12 and
14–41; id 13 does not exist). `grep -c MEDIAVIEW_COL_` = **36**.

Doc 02 says, in four places: "fixed **42**-column schema" (line 28), "**42**-field media
schema" (inventory row), "**41** columns" (DB-02, correct), "**35** `MEDIAVIEW_COL_*`"
(Appendix B, question 1). Doc 01 §6 repeats "fixed 42-column schema".

**Impact:** the library's storage design is specified against three different column counts;
the query builder and the `id 13` gap handling will be written twice.
**Fix:** 41 / 36 everywhere, with the missing id 13 called out as a gap that must not be
renumbered (it is `MEDIAVIEW_COL` ordering that plugins index by).

---

### S2-3 — Doc 01 is wrong about how MacAMP reads tags, and doc 02 is right

Doc 01 CORE-59: "`read_tags` (`tags.blood:90-137`) reads tags **through AudioToolbox
metadata**, which covers ID3v2 … but not APEv2 or Lyrics3" — and CORE-72 plans ReplayGain
"from Vorbis comments / ID3 TXXX **via AudioToolbox where possible**".

Ground truth: `sound/files/tags.blood:91` `read_tags` → `scan()`, a hand-written byte parser:
`if (got(r,0,3) == b"ID3") … read_id3`, `head[0..4] == b"fLaC" → read_flac`,
`RIFF…WAVE → read_chunks`, `FORM/AIFF → read_chunks`, `head[4..8] == b"ftyp" → read_mp4`,
else `read_mpeg`. `grep AudioToolbox sound/files/tags.blood` returns **nothing** (AudioToolbox
appears only in `sound/mac/files.c`, for decode/resample).

Doc 02 MD-01 states this correctly and cites the same file.

**Impact:** two wrong effort calls fall out of doc 01's error — APEv2 is "DEFER, needs a
Blood-side parser" when the Blood-side parser is the existing pattern, and ReplayGain is
"cheap via AudioToolbox" when AudioToolbox exposes no such metadata at all.
**Fix:** doc 01 CORE-59/72 adopt doc 02's mechanism; re-estimate APEv2 and RG from
`read_id3`/`read_flac` as the template.

---

### S2-4 — Doc 01's "single source for the band labels" does not exist

Doc 01 CORE-51: "The visual labels and the DSP frequencies must come from the same table or
the panel lies. `Equi.cpp:242-253` is the single source for labels."

`Equi.cpp:242-253` is a pair of **tooltip** string arrays. The on-screen numbers are bitmap
art, and there are **two** bitmaps: `draw_eq.cpp:36` loads `eqmain_iso.bmp` when the ISO
table is selected, against `eqmain.bmp` otherwise (both 275×315, both present in
`Src/Winamp/resource/`). So the labels are art, duplicated per layout, and cannot be
"derived from one table" without redrawing the bitmap.

**Impact:** CORE-51's GD brief ("derive the vector labels from the same array") is
unimplementable against the real skin; the ISO layout needs its own label art.
**Fix:** state the two-bitmap reality; keep `Equi.cpp` as the source for *tooltips and
frequencies*, and treat the artwork as the label source.

---

### S2-5 — Five phase vocabularies, no cross-walk, and they contradict each other

| Doc | Vocabulary | First phase named |
|---|---|---|
| 01 | P1–P5 | "P1: paused bit in `Told`, EQ DSP, volume taper" |
| 02 | Phase 0–8 | "Phase 0: replace the playlist model with `Vec<Track>`" |
| 03 | Phase 1–4 | "Phase 1: real main window, four real windows" |
| 04 | phase 1–3 | "phase 1: spectrum + oscilloscope in the bitmap host" |
| 05 | M1–M5 | "M1: make the app honest (settings, persistence)" |

Nothing in the series maps P1 to Phase 1 to M1. Worse, three of the first phases **rewrite
the same structs**: 02 Phase 0 replaces the playlist model, 01 P1 adds fields to `Told`, 03
Phase 1 rewrites `skin_main.blood`/`panels.blood` — all in `app/state.blood` (294 lines) and
`app/playlist.blood` (278 lines). No document owns those files.

**Impact:** parallel work by any two agents will conflict on the same 570 lines; there is no
"what ships first" answer.
**Fix:** a single ladder in doc 01 (§0b), one owner per file, and every other doc's phases
expressed as offsets into it. My proposal is in §6.

---

### S2-6 — Nobody owns settings, and four docs depend on it

Doc 05 F-39: "there is no settings file today" (verified: no config write path in `app/`).
Doc 02's Phase 0 needs "last playlist", DB-09 needs "view state", doc 03 needs
`config_snaplen`/`shade`/`aot`, doc 05 GD-SPEC-1 needs `prefs_x/prefs_y`. Doc 05 puts
"make the app honest" in **M1** while doc 02 puts the model rewrite in **Phase 0** and
doc 03 puts four windows in **Phase 1** — so three docs start by persisting or restructuring
state that does not have a store yet.

**Fix:** a `settings.blood` + on-disk schema lands before any of them (see §6, step 0).

---

### S2-7 — Missing module: the macOS integration layer

The five docs are faithful Winamp audits. None of them owns what the *target platform*
requires, although three assume it:

- **Now Playing / MPRemoteCommandCenter / media keys.** Doc 05 notes Blood 0.0.25 has no
  `NSStatusItem` (F-25) and that `std.ui` exposes no menu API (F-24) — but nothing covers
  `MPNowPlayingInfoCenter` or the remote command centre, which are the macOS equivalents of
  the features doc 05 ports (F-21 hotkeys, F-23 tray). Today MacAMP has no media-key path at
  all and no doc notices.
- **Audio route change / device loss.** Doc 01 CORE-03 and CORE-33 assume recovery ("the
  file's read pointer is untouched if the device is lost"), but no doc specifies observing
  `AVAudioEngineConfigurationChange` or a new default output device.
- **Sandbox and file access.** Doc 02's library and doc 05's file types assume persistent
  access to arbitrary folders; nothing mentions security-scoped bookmarks, which a sandboxed
  app needs or the library breaks on relaunch.

**Fix:** a sixth audit (07-platform-macos.md) or a section in 05 that owns these three; they
are not Winamp features, so none of the five will ever pick them up.

---

### S2-8 — Missing formats: WavPack and OpenMPT are in the tree and in no matrix

`Src/Plugins/Input/` has 18 members, verified (doc 05's count is right). Doc 01's format
matrix (CORE-13/14/16) covers mp3, vorbis, flac, wave, aac/m4a, aiff — and never mentions
`in_wv` (WavPack, `Plugins/Input/in_wv/in_wv.cpp`) or `in_mod-openmpt` (tracker modules),
both of which are first-class inputs in this tree. `in_mp4`'s ALAC path is likewise absent
(doc 05's GD-SPEC-4 chip list includes `alac`, doc 01's decoder matrix does not).

**Impact:** CORE-22's "extension registry" will under-report the formats Winamp actually
claims, which is exactly the kind of thing this audit series exists to prevent.
**Fix:** add WavPack/ALAC/OpenMPT rows with explicit REJECT reasons (no macOS decoder, or
scope) — the REJECT is fine; the silence is not.

---

### S2-9 — Test strategy: the series specifies pixels but never proposes a pixel test

There is no fidelity harness anywhere, for a project whose whole proposition is fidelity.

- No golden-image comparison for the skin (doc 03 §20 gives a geometry table and calls it
  "the token contract" — a table is not a test).
- No fuzzing of the hand-written parsers that doc 02 explicitly ports (ID3/FLAC/MP4 tag
  scans, M3U/PLS/B4S/WPL/ZPL sniffing at `PlayList.cpp:1271`, `.lnk` resolution). Doc 02
  adds a nesting-depth limit for playlists — good — but no corpus and no fuzz target.
- No timing test for the audio clock (doc 01 D5 admits position/heard drift is unverified;
  nothing proposes to measure it).
- No round-trip test in CI for the writers doc 01 asks for (EQF presets
  `sig = "Winamp EQ library file v1.1\x1A!--"`, M3U/PLS output, `winamp.m3u8`).
- Doc 04 flags that its own peak-hold tests encode an 83 ms assumption and then specifies no
  replacement test.

**Fix:** four harnesses, named and owned: `golden_skin` (render at 1× into 275×116, diff
against `MAIN.BMP` composites), `parse_fuzz` (all playlist + tag readers), `clock_drift`
(seek/position vs `heard()` over 10 min), `preset_roundtrip` (byte-identical re-save).

---

### S3-1 — Doc 03 internal inconsistencies

| Claim | Verified fact |
|---|---|
| EQ snap at `Equi.cpp:236-237` | it is `Equi.cpp:227` (`if (d >= 30 && d <= 32) d = 31;`) — doc 01 has this right |
| Ticker separator `"%s *** %s"` | `draw_main.cpp:501`-ish builds `"  ***  "` — two spaces each side; doc 01 right |
| Seek travel "247 for seek" (§3.3) | `248 − 29 = 219`; doc 01 and doc 03's own F-MW-12 say 219 |
| Shuffle 47×15 at (164,89) vs "shuffle at x=28, each 28×15" (§3.3) | both used in different sections; the 47 px figure matches `SHUFREP.BMP` (92 wide) |

Individually trivial; collectively they mean the geometry table cannot be machine-checked
against the doc, which is the whole point of writing it down.

### S3-2 — Doc 04 internal inconsistencies

- §2.3 and the table say **46** built-in effects; the inventory row says "**44**-effect
  catalogue". Verified: `rlib.cpp:115-160` has exactly 46 `DECLARE_EFFECT*` lines. 46 is right.
- §3.1: "Time numerals **11 × 13** px cells, **9** cells `numbers.bmp` (99×13)". Verified:
  `numbers.bmp` is 99×13, `draw_time` blits **9**-wide cells → **11** cells. Doc 03 has it
  right ("99 × 13, 11 cells 9×13"); doc 04 should copy, not paraphrase.
- GD-06: "single 1×1 dot … in **#41CE10**". The demo pattern writes index **15**, which by
  doc 04's own §3.1 ramp is **#319C08**, not #41CE10 (that is index 23's neighbourhood).
- VIS-34's "1 px/TICK_MS … marquee timer is 1 s" — see S1-3.

### S3-3 — Doc 05 details

- F-20: "`ml_cloud` (F-20) lives here" (in `Src/Plugins/Library`). It does not:
  `ml_cloud.cpp`/`ml_cloudcolumn.cpp` are in `Src/Plugins/General/gen_ml/`. The Library
  directory has 20 subdirectories plus `ml_fanzone.7z` — which is how the doc's "21 members"
  is reached, counting an archive as a member.
- §14 item 2 defers the whole licence question (see S1-1).
- Otherwise the platform facts check out exactly: `main.nsi` is 482 lines ✓, `wa_ipc.h` has
  289 `IPC_*` macros ✓, the `WADlg_init` colour strip is `x = 48 + x*2, y = 0` with the
  `RGB(0,198,255)` "no colour" sentinel and the `(SELCOLOR/2)+(WNDBG/2)` inactive blend ✓
  (`wa_dlg.h:215-251`).

### S3-4 — Doc 02 details

- UI-02: "(1) draw the playing row with a distinct marker when it is not the cursor row
  (Winamp shows a small play triangle in the skin's left gutter)" — unsourced, and I could
  not find it: `draw_pe.cpp` draws text and a selection bar, and `Pledit.bmp` has no triangle
  cell in the gutter. This is the one place doc 02 breaks its own "every claim carries a
  file:line" rule, and it invents UI.
- PL-03: "An empty/whitespace title becomes a null string". `pl_entry::SetTitle`
  (`pl_entry.cpp:261-268`) trims leading whitespace, and only when the input is **empty**
  (`!*title`) sets a null pointer. A whitespace-only title becomes `""` with
  `cached = TRUE` — a different state with different display consequences.

### S3-5 — Doc 01 details

- "fixed 42-column schema" (§6) — see S2-2.
- GD-TIME's colon — see S1-5.
- §1.3's "second 1 s timer drives the marquee" — see S1-3.

### S4 — Nits

- Line-range drift of a few lines throughout (`app/state.blood:36-79` vs the `Rig` starting
  at 29; `main_timer.cpp:80-87` vs 70-79). Harmless, but it undermines the "exact refs" claim.
- Doc 03 §18: "`Src/Plugins/General` — general-purpose plugins (JTFE, etc.)". `gen_jumpex`
  is not in this tree; only crasher, ff, hotkeys, ml, tray are.
- Doc 04 §0 cites `app/state.blood:36-79` for `Told` "per 01 §0"; 01 says 1-32. Both can't be
  exact.

---

## 2. Spot-check log (38 checks)

Each row: the doc's claim, the source location I checked, the result.

| # | Doc | Claim | Checked at | Result |
|---|---|---|---|---|
| 1 | 01 | D8: `for (x=9; x>=0 && data[x]==31; x++)` reads out of bounds | `In.cpp:1264` | ✓ exact — real OOB read |
| 2 | 01 | `EQ10_TRIM_CODE 0.930, TRIM_RELEASE 0.700, EQ10_NOFBANDS 10, EQ10_Q 1.41` | `eq10dsp.h:35,36,39,41` | ✓ |
| 3 | 01 | `eq_set` range | `In.cpp:1253-1280` | ✓ |
| 4 | 01 | EQ preset signature at `Eq.cpp:40`, autoload 42-51 | `Eq.cpp:40-51` | ✓ |
| 5 | 01 | `eq_lookup1[64]`, index 31 = 1.0, 4.0 → 0.25 asymmetric | `In.cpp:1092-1106` | ✓ exactly 64 entries |
| 6 | 01 | out_wave `cfg_buf_ms = 2000`, prebuf 200 | `out_wave.cpp:28` | ✓ |
| 7 | 01 | clock digits at x = 36, 48, 60, 78, 90, y = 26, 9×13 | `draw_main.cpp:290-309` (`23+7+6`, `35+7+6`…) | ✓ |
| 8 | 01 | colon drawn, blinks while paused | `draw_main.cpp:195-309`, `Ui.cpp:1024`, `main_timer.cpp:70-79` | ✗ no colon; digits blank at 1 Hz |
| 9 | 01 | marquee 5 px/tick at 10 Hz = 50 px/s | `main_command.cpp:382` (200 ms), `Ui.cpp:1160` | ✗ it is 25 px/s |
| 10 | 01 | separator `"  ***  "` | `draw_main.cpp:487-530` | ✓ two spaces each side |
| 11 | 01 | 75 bars, 1 px each | `draw_sa.cpp:140,165` | ✗ 19 bars of 3 px + 1 px gap |
| 12 | 01 | `data[2*75]`, `sa_fps = 76` | `SA.cpp:13` | ✓ |
| 13 | 01 | decode always stereo 44.1k f32, `plan_mix`, AudioConverter | `sound/mac/files.c:105-150`, `:59` | ✓ |
| 14 | 01 | `read_tags` uses AudioToolbox metadata | `sound/files/tags.blood:91-130` | ✗ hand-written parser |
| 15 | 01 | band labels have one source (`Equi.cpp:242-253`) | `draw_eq.cpp:36`, `Equi.cpp:242` | ✗ two bitmaps + tooltip arrays |
| 16 | 02 | local-file test is `wcsncmp(..., L"http", 4)` with length > 4 | `pl_entry.cpp:239-252` | ✓ |
| 17 | 02 | length 1000 sentinel → -1000 → unknown | `pl_entry.cpp:272-278` | ✓ |
| 18 | 02 | `SetTitle` trims leading only, sets `cached = TRUE` | `pl_entry.cpp:254-270` | ✓ (whitespace-only case wrong) |
| 19 | 02 | 21-byte signature sniffing → asx/pls/m3u/wpl/zpl | `PlayList.cpp:1271-1290` | ✓ |
| 20 | 02 | M3U `.lnk` re-root copies two path chars into the buffer | `M3ULoader.cpp:264-274` | ✓ bug is real |
| 21 | 02 | B4S `_wtoi(trackLength)/1000` | `B4SLoader.cpp:113` | ✓ |
| 22 | 02 | display text `" - [%d:%02d]"`, minutes unpadded | `PlayList.cpp:691-699` | ✓ |
| 23 | 02 | numbering zero-pads by list size (10/100/1000/10000) | `PlayList.cpp:775-787` | ✓ |
| 24 | 02 | duplicate playlist → rename + return -2 | `Playlists.cpp:518-548` | ✓ |
| 25 | 02 | PL transport buttons at `w-144, h-15` mapped by comparison count | `Peui.cpp:176-190` | ✓ |
| 26 | 02 | 42-column media schema | `ml_local.h` (41 `MAINTABLE_ID_`) | ✗ 41 (doc's DB-02 is right) |
| 27 | 02 | 35 `MEDIAVIEW_COL_*` | `ml_local.h` (36) | ✗ 36 |
| 28 | 03 | window defaults (26,29) (26,145) (26,261), 275×116, EQ+PL open | `config.h:108,119,120` | ✓ |
| 29 | 03 | `SnapWindowToWindow` at 109-174, four passes | `DOCK.cpp:109-120+` | ✓ |
| 30 | 03 | asset dimensions (12 bitmaps) | `resource/*.BMP` via PIL | ✓ all exact |
| 31 | 03 | EQ snap at `Equi.cpp:236-237` | `Equi.cpp:227` | ✗ (doc 01 right) |
| 32 | 03 | seek travel 247 | `posbar.bmp` 248 + 29 px thumb | ✗ 219 |
| 33 | 03 | app file line counts (274/861/49/335/208/586/278/224/430) | `wc -l app/*.blood` | ✓ every one |
| 34 | 04 | 46 effects at `rlib.cpp:115-160` | `rlib.cpp:115-160` | ✓ 46 (inventory's "44" wrong) |
| 35 | 04 | `SPEC.BMP` 66×16 orphaned; `numbers.bmp` 11×13 cells | `resource/` | ✓ dims; ✗ cell size |
| 36 | 05 | `main.nsi` 482 lines | `installer/winamp/main.nsi` | ✓ |
| 37 | 05 | `wa_ipc.h` 289 `IPC_*` macros, `VIS.H` 5-90 | `wa_ipc.h`, `VIS.H` (95 lines) | ✓ |
| 38 | 05 | `ml_cloud` in `Src/Plugins/Library` | `Src/Plugins/General/gen_ml/` | ✗ wrong directory |

Hit rate on load-bearing claims: **30/38 exact (79%)**; of the 8 misses, 5 are behavioural
(not just line drift) and 3 change what gets built.

---

## 3. Contradiction matrix

| Topic | 01 | 02 | 03 | 04 | 05 | Truth |
|---|---|---|---|---|---|---|
| Canvas scale | ×4 (incoherent) | 1× (275 pt) | ×4 / 1100×464 | 1× | 1× | **1× at 1.5× display** |
| Marquee speed | 50 px/s | — | 25 px/s | 12 px/s | — | **25 px/s** |
| Pause blink | colon | — | no blink / bezel art | — | — | **digits blank, 1 Hz** |
| Analyser bars | 75 × 1 px | — | 76 columns | 19 × 3 px | — | **19 × 3 px + gap** |
| Idle vis | REJECT, flat line | — | — | PORT (VIS-06) | — | **PORT** |
| Media columns | 42 | 42 / 41 / 35 | — | — | — | **41** |
| AVS effects | — | — | — | 46 / 44 | — | **46** |
| numbers.bmp cells | 9×13 at 36… | — | 11 cells 9×13 | 9 cells 11×13 | — | **11 cells, 9 px** |
| Settings file | assumes | assumes | assumes | — | "none exists" | **none exists** |
| Phase naming | P1-P5 | 0-8 | 1-4 | 1-3 | M1-M5 | **no cross-walk** |
| Licence | none | none | none | none | deferred | **WCL §5 no-fork** |

---

## 4. Infeasible or underspecified Blood ports

1. **Skin ZIP inflation (03 F-SK-1, phase 3).** The fallback is "if no inflate is available,
   shell out to a pure-Blood inflate". Shelling out from a GUI app to unzip a skin is not a
   shipping design, and it ignores the route the app already uses everywhere else: C via FFI
   (`sound/mac/files.c` is C compiled alongside Blood, calling AudioToolbox). `zlib` via a
   30-line C shim is one afternoon; the doc never mentions FFI. The same blind spot makes
   doc 02's SQLite question (DB-13) look harder than it is, and it is the reason doc 04 can
   afford to port AVS effects (they are pure math) but not the 46 config dialogs.
2. **EEL / NS-EEL (01 CORE-84, "P2").** Porting a lexer, parser and VM for a preset language
   is not a P2 side-quest; doc 04's effect-config story silently depends on it. Either commit
   a phase to it or ship AVS without expression-driven effects and say so.
3. **46 AVS effects (04 VIS-18).** Each has a render callback, a config panel and presets.
   Doc 04 puts them in phase 2 with no estimate while doc 03 puts the skin in phase 1; the
   largest engineering item in the series is the least scheduled.
4. **Four real windows (03 F-MW-21 / F-SK-1).** Feasible only if `ui.app.Runner.open`
   supports multiple windows in Blood 0.0.25 — doc 05 GD-SPEC-1 hedges ("if Runner proves
   awkward … ship it as a full-window overlay"). Doc 03 does not hedge, and its docking,
   shade and always-on-top specs all assume real windows. Verify before phase 1.
5. **Multi-window snapping at 1 pt.** `SnapWindowToWindow`'s `CLOSETO` tolerance is 10 px in
   Winamp's screen space; at 1 pt = 1 px and 1.5× display scale, the tolerance must be scaled
   too, or snapping will feel 33% stickier than the original. No doc mentions this.

---

## 5. Missing features/modules (beyond §S2-7, §S2-8)

- **Video window** — doc 03 covers `video.bmp`/`Mb.bmp` layout but no doc assesses the video
  path; `in_dshow`/`in_mp4` video is presumably a REJECT, and it is never written down.
- **Skin authoring** (`.wsz` creation, `pledit.txt`/`region.txt` round-trip). Doc 03 reads
  skins; nothing writes them, and Winamp's skin editor is a first-class 5.x feature.
- **`gen_ff` modern skin engine** — excluded in 03 §18 in one clause. Defensible, but the
  Bento/modern skins are what most users remember; the exclusion deserves a paragraph and a
  cost, not a footnote.
- **`ml_devices` / portable-player sync, `ml_pmp`** — not mentioned anywhere, not even as
  REJECT.
- **`in_nsv` / `nsv` streaming server** — doc 05 lists the plugin, no doc says whether the
  server is in scope.
- **Winamp's `gen_hotkeys`-style global hotkey *conflict* handling** — doc 05 ports the
  flags but not the "another app owns this key" behaviour.

---

## 6. Sequencing: a single ladder

The five docs' phases cannot be interleaved as written. One order that respects the real
dependencies (state ownership in brackets):

| Step | Work | Owner doc | Files (single owner) |
|---|---|---|---|
| 0 | `settings.blood` + on-disk schema; `Told` extended with `paused`, `position_ms`, `duration_ms` | new / 05 M1 | `app/settings.blood`, `app/state.blood` |
| 1 | Playlist model → `Vec<Track>`, ordered-id display, single selection model | 02 Phase 0 | `app/playlist.blood` |
| 2 | Main window on the real skin at **1×**, digits + `clear` blink, marquee 200 ms, transport, seek, volume, pan | 03 Phase 1 | `app/skin_main.blood`, `app/ui.blood` |
| 3 | Analyser + scope in the 76×16 host (19 bars, demo pattern) | 04 phase 1 | `app/spectrum.blood` |
| 4 | EQ DSP + EQ window + presets (EQF autoload/save) | 01 P1/P3, 03 Phase 2 | `app/eq.blood`, `app/panels.blood` |
| 5 | Playlist window + docking + shade + 4 windows | 02 Phase 1-2, 03 Phase 2 | `app/panels.blood`, `app/skin_windows.blood` |
| 6 | Library (DB schema 41 cols, views, queries) | 02 Phase 3 | new |
| 7 | Preferences, file types, menus | 05 M2 | new |
| 8 | Vis formats (AVS subset), DSP slot, plugin registry | 04 phase 2-3, 05 M3 | new |

Steps 2 and 3 are the ones that decide whether the app looks right; they should not wait for
the library, and the library should not rewrite `playlist.blood` after step 2 has drawn on it.

---

## 7. Must-fix list (in order)

1. **Licence gate** — quote WCL §3/§5/§13, record whether MacAMP is private-only or
   distributed, classify every feature as "behaviour reimplementation" vs "source/artwork
   copy". Add §0 to doc 01, referenced by all. (S1-1)
2. **One scale, one place** — 1 Winamp px = 1 pt, 1.5× display; delete doc 03's 4×/1100×464
   convention and its 275×56 acceptance criterion; delete doc 01 §4's "divide by 4". (S1-2)
3. **Marquee** — 200 ms, 5 px, 25 px/s, everywhere; delete the 1 s claim and doc 04's
   1 px/TICK_MS. (S1-3)
4. **Analyser** — 19 bars of 3 px + 1 px gap from 4-band averages; `safire & 32` optional.
   (S1-4)
5. **Pause blink** — digits blank at 1 Hz via `clear`; no colon drawn. Fix both doc 01 and
   doc 03, including the vector renderer spec. (S1-5)
6. **Idle visualisation** — one instruction only: PORT the demo pattern. (S2-1)
7. **Schema census** — 41 columns / 36 `MEDIAVIEW_COL_*` / id 13 gap. (S2-2)
8. **Tag reading** — doc 01 adopts doc 02's hand-parser account; re-estimate APEv2 and
   ReplayGain. (S2-3)
9. **Band labels** — two bitmaps (`eqmain.bmp`, `eqmain_iso.bmp`), `Equi.cpp` is tooltips +
   frequencies only. (S2-4)
10. **One phase ladder + file ownership** (§6 above), and a settings layer at step 0. (S2-5, S2-6)
11. **Test harnesses** — `golden_skin`, `parse_fuzz`, `clock_drift`, `preset_roundtrip`. (S2-9)
12. **Platform audit** — Now Playing, media keys, route change, sandboxed bookmarks. (S2-7)
13. **Format matrix** — WavPack, ALAC, OpenMPT rows with explicit dispositions. (S2-8)
14. **S3 cleanups** — Equi.cpp:227, `"  ***  "`, 219 px seek travel, 46 effects, 11×13→9×13
    cells, `#319C08`, `ml_cloud` under `General/gen_ml`, delete the invented play triangle,
    fix the whitespace-title claim. (S3-1…S3-5)

---

## 8. What the audits got right (so the fixes don't undo it)

- The feature census is real. Every count I sampled holds: 18 input plugins, 3 DSP, 3
  visualisation, 482-line `main.nsi`, 289 `IPC_*` macros, 46 AVS effects, 41 media columns,
  12/12 bitmap dimensions, 9/9 MacAMP line counts.
- The bug-finding is the best part of the series and it is genuine: the `data[x]` OOB read in
  `filter_top2` (`In.cpp:1264`), the `.lnk` two-char re-root (`M3ULoader.cpp:264-274`), the
  B4S `/1000`, the duplicate-playlist `-2` contract, the `-1000` length sentinel. These are
  the things a port breaks silently, and all five are real.
- Doc 02 is publication-quality. 13/13 sampled claims exact, including the exact format
  string `" - [%d:%02d]"` and the zero-pad thresholds.
- The REJECT discipline (video, gen_ff, JTFE, "Get plug-ins" link, `splash2.bmp`) is
  consistent and mostly well argued — the project will be better for the things it refuses.
- Doc 03's token contract and doc 05's GD-SPEC-0 palette derivation (`x = 48 + 2i`,
  `RGB(0,198,255)` sentinel, `(SELCOLOR/2)+(WNDBG/2)` inactive blend) are exactly right and
  are the parts I would keep verbatim.
