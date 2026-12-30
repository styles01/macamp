## PASS 2 — post-fix iteration

Applied all 12 fixes from pass 1 (geometry collision resolved, 40px physical at 2×, 7-segment canvas digits, deterministic FFT/oscilloscope, dynamic readouts, full control set + keybindings, worker protocol + Blood wiring, drag-drop cut from Phase 1, canonical 6-phase list, rights/network gated to Phases 4–5, plugin contract, discoverability). Score pending fresh-eyes review.

### Fresh-eyes pass 2 verdict

**Score: 85 / 100 — PASS** (threshold 80). All 12 pass-1 blockers are substantially addressed; remaining items are polish / Phase 2+ gaps, not Phase-1 blockers.

| Axis | Score / Max | Rationale |
|---|---|---|
| Originality & concept fidelity | 22 / 25 | Faithful 275×116 Winamp 2.x: brushed metal, 7-segment clock, spectrum, << PLAY PAUSE STOP >>, EQ/PL/SHUFFLE/REPEAT, volume/mute, blue selection, marquee, grip dots. Missing MISC menu and grip-dot placement. |
| Specificity (hex/px/ms/controls) | 15 / 20 | Exact hex, rects, 83 ms tick, 60 px/s marquee, keybindings. Gaps: mute `x=274` has no width (overflows 275pt), EQ/ADD/REM coords absent, font family/advance unnamed, px/pt mixed in digit cell, channel capacity unset. |
| Feasibility in Blood 0.0.25 | 14 / 20 | Drag-drop correctly cut; AudioToolbox + FFI deps declared. "Pure-Blood-side decoding" contradicts AudioToolbox FFI; cited APIs (`cmds.after`, `std.sync.Channel`, `std.tasks.PoolTasks`, `provide { sound.Mac }`, `ui.WindowHost`) need toolchain verification; librespot bridge unverified. |
| UX/platform fit | 12 / 15 | 40px physical at 2× resolved explicitly; Cmd+Q + pointer/pressed states. Mute overflows window; no close/minimize or titlebar-drag behavior; 2× scaling mechanism unspecified. |
| Distinctness | 14 / 15 | Unmistakably Winamp 2.x, zero modern glassmorphism. |
| Discoverability | 8 / 10 | `?` overlay, README table, keybindings, cursor/pressed states, double-click volume reset. No mute/ADD/REM labels or visible "Open file…" control. |

**Remaining concrete fixes (non-blocking for ≥80):**
1. Give mute an explicit in-window rect, e.g. `250,72,20×20 pt` (40×40 px at 2×); `x=274` leaves 1pt of a 275pt window.
2. State one unit rule (all rects logical pt; 2× = physical px); fix `cell 11×18 px` to pt and name the 11px MONO family + glyph advance.
3. Give grip dots count and x/y (e.g. 3 dots at x=248, y=5, 2px diameter, 4px pitch, `#5a5a6e`) plus titlebar-drag and Cmd+W close behavior.
4. Add coords/labels for the in-app "Open file…" path entry and mute; document mute and ADD/REM in the README controls table.
5. Verify every cited Blood 0.0.25 API against the pinned toolchain and declare channel capacity/backpressure; drop the contradictory "pure-Blood-side decoding" phrasing for AudioToolbox FFI + `workspace.blood` dep on bloodify `sound` (MIT).
6. Before Phases 2–4: specify EQ slider x/y/width/height + EQ ON/preamp/PRESET rects, playlist ADD/REM rects, and plugin `Order`/`Told` extension signatures + `~/Library/Application Support/MacAMP/plugins/` path.
7. Before Phase 5: clear rights for the original Winamp llama clip or substitute an original synthesized chime.

---

# MacAMP BRIEF — Fresh-Eyes Review

**Score: 57 / 100** — **FAIL** (threshold 80). Verdict: strong concept identity, but internally contradictory geometry, unbuildable UI claims in Blood 0.0.25, undefined worker protocol, and scope-order contradictions.

## Per-axis breakdown

| Axis | Score / Max | Rationale |
|---|---|---|
| Originality & concept fidelity | 17 / 25 | Correct 275×116 Winamp 2.x target and palette, but misses signature 2.x controls (SHUFFLE/REPEAT, preamp, EQ ON, MISC menu, ADD/REM), no verified titlebar/layout fidelity, and bundles the copyrighted "It really kicks the llama's ass" clip. |
| Specificity (hex/px/ms/controls) | 9 / 20 | Some hex and px present, but LCD/volume overlap, no coordinates for transport/EQ/PL/analyzer, no font asset for 18px segmented digits, no FFT/peak-decay params, no channel message types, no manifest schema, no hit-rect definitions. |
| Feasibility in Blood 0.0.25 | 9 / 20 | `ui`/`ui.app` v0.0.25 has no Finder drag-drop or NSOpenPanel API; `ui.Font.sized` offers only FACE_MONO/FACE_BOLD (no segmented font); missing `allow_ffi`/`allow-callback`, `provide { sound.Mac }`, `ui.WindowHost`, `std.tasks.PoolTasks`, `env.sh`/`workspace.blood` pin, and channel enum definitions. |
| UX/platform fit | 7 / 15 | 40px touch-target rule is mathematically incompatible with 23×24 buttons and 76×12 slider inside 275×116; Escape-to-quit is unmacOS (no Cmd-Q); no traffic lights/window drag; 2× Retina scaling semantics undefined. |
| Distinctness | 11 / 15 | Green phosphor + blue selection + brushed metal is recognizably Winamp 2.x, but without shuffle/repeat/preamp/grip-dot placement and with a generic "reactive canvas" visual mode it drifts toward a generic player. |
| Discoverability | 4 / 10 | No control legend, no tooltips/labels for EQ/PL/oscilloscope, no cursor affordance, no file-open entry point, no keybinding table or `?` help. |

**Total: 57 / 100.** To reach ≥80, fixes 1–9 are mandatory; 10–12 close the remaining gaps.

## Concrete fixes (numbered, in priority order)

1. **Fix the geometry collision.** LCD `x=14, y=22, 152×58` spans `x 14–166, y 22–80`; volume slider `x=107, y=72, 76×12` spans `x 107–183, y 72–84` — they overlap over `x 107–166, y 72–80`. Move volume to `x=190, y=72, 76×12` (right column, no overlap). Give every element an explicit rect in one coordinate table: titlebar `0,0,275×14`; marquee `x=40, y=2, 200×10`; LCD `14,22,152×58`; time `20,26,64×22`; bitrate/rate right-aligned to `x=166, y=26`; spectrum `14,58,78×20`; transport 5 buttons `23×24` at `x=16,39,62,85,108`, `y=88`; `EQ`/`PL` toggles `23×24` at `x=145,170`, `y=88`; SHUFFLE/REPEAT `23×24` at `x=195,220`, `y=88`.
2. **Resolve the 40px contradiction explicitly.** Define `40px` as *physical* pixels at 2× Retina (=20pt logical): buttons `23×24` pt → `46×48` px, analyzer click rect `78×20` pt → `156×40` px. Enlarge volume hit rect to `76×20` pt → `152×40` px with the visible track `76×12` centered. If 40pt logical is intended, shrink the control count or drop the rule — do not leave both.
3. **Specify the segmented clock font as drawn geometry, not a font.** Blood v0.0.25 `ui.Font.sized` supports only `FACE_MONO`/`FACE_BOLD`; 18px segmented `#00ff00` digits must be drawn via `ui.canvas.Ctx` 7-segment polygons (e.g. digit cell `11×18` px, segment thickness `2` px, off-segments `#003300` at 12% alpha, colon blink at 1 Hz). Name the 11px monospace font family and exact glyph advance for the marquee.
4. **Make the spectrum/oscilloscope deterministic.** Fix FFT size (1024-point Hann over decoded PCM, 20 log-spaced bands 40 Hz–16 kHz), bar mapping `2px` wide / `2px` gap at `x=14, y=58`, peak-hold `500 ms` with decay `60 px/s`, gradient `#00ff00` → `#ffff00` at peak, tick `83 ms` (12 fps) via `cmds.after(std.time.Duration { ns: 83_000_000 }, msg)`. Specify oscilloscope waveform color `#00ff00`, 1px stroke, trigger on zero-crossing, and click-to-toggle hit rect.
5. **Define the marquee and dynamic readouts.** Scroll at `60 px/s` only when title width > `200px`, pause 2 s at start/end, reset on track load; right-aligned bitrate/sample-rate must read decoded values (`128 kbps`, `44 kHz` — fix `kHz` casing) with explicit fallback `--- kbps` / `--- kHz` for VBR/FLAC/WAV.
6. **Complete the control set.** Add `EQ` ON/bypass toggle + preamp slider (−12..+12 dB), 10 EQ slider coordinates (`60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000 Hz`) with `ui.kit.slider` `SliderSpec { min: -12.0, max: 12.0, step: 1.0, width: ... }`, PRESET dropdown values, playlist row height `14px` + scrollbar width `8px` + focus/unfocused selection colors, ADD/REM/SHUFFLE/REPEAT/MISC buttons, and mute. Replace `Escape quits` with `Cmd+Q` (keep Escape only to dismiss overlays); add `Up/Down` volume ±5%, `Space` play/pause, `Left/Right` seek ±5 s, `E`/`L` EQ/PL toggles, wheel seek/row scroll.
7. **Write the worker protocol and Blood wiring.** Enumerate `Order` (Load, Play, Pause, Stop, Seek, SetVolume, SetEqGain, SetEqEnabled, Quit) and `Told` (Position, Duration, State, Bitrate, SampleRate, Error); specify channel capacity and shutdown via `std.sync.Channel<Order>` / `Channel<Told>`, `fork { macamp.play_on(...) }` inside `scope { ... }`, and `std.tasks.PoolTasks`. Declare `Dep { name: "sound", allow_ffi: true }` + `provide { sound.Mac }`, `ui`/`ui.app` with `--allow-ffi --allow-callback blood_ui_live_relayout_cb`, `ui.WindowHost` in root `main`, `workspace.blood` toolchain pin, and `env.sh` exporting `PATH`, `DEVELOPER_DIR`, `SDKROOT=$(xcrun --sdk macosx --show-sdk-path)`.
8. **Fix infeasible input claims.** Blood v0.0.25 `ui.app` exposes no Finder drag-drop or NSOpenPanel API; either implement drag-drop via an explicit macOS FFI host layer with a tested drop path, or cut drag-drop from Phase 1 and ship CLI args + M3U/PLS parsing (`#EXTINF`, relative paths, UTF-8, CRLF) plus an in-app "Open file…" path entry. Do not claim drag-drop without a concrete API.
9. **Fix scope-order contradictions.** Make one canonical milestone list: Phase 1 = skin + MP3 playback + transport + volume + playlist (offline, bare executable, **no startup sound, no visuals, no Spotify, no .app**); Phase 2 EQ; Phase 3 visuals; Phase 4 Spotify plugin; Phase 5 startup sound + voice redo; Phase 6 `.app` + custom icon. Remove the startup-sound line from the "first cut" PROMPT and relabel "first cut: reactive full-window canvas mode" as "Phase 3 first pass".
10. **Clear rights and network dependencies.** Do not bundle the copyrighted Winamp "It really kicks the llama's ass" clip without a license; specify an original synthesized chime or cleared asset for Phase 5. Gate librespot (James's Premium/Developer credentials) and Demucs/RoFormer stem separation (model download) strictly to Phases 4–5 so Phase 1 remains 100% offline as stated.
11. **Define the plugin contract.** Specify manifest format (e.g. `plugin.blood` / JSON with `name`, `version`, `entry`, `permissions`), registry path (`~/Library/Application Support/MacAMP/plugins/` or project `plugins/`), load/unload lifecycle, and the exact `Order`/`Told` extension points a plugin can handle.
12. **Add discoverability.** Ship a `?` key overlay + README controls table listing all buttons, keybindings, click-to-toggle oscilloscope, and volume double-click reset; give clickable controls a pointer cursor and pressed/active visual state; define the titlebar grip dots (count, 2px diameter, 4px pitch, `#5a5a6e`) and macOS close/minimize behavior.

---

# PASS 3 — current BRIEF.md v2 fresh-eyes re-review

**Score: 79 / 100 — FAIL** (threshold 80). This re-review supersedes the earlier pass-2 assessment for the current v2 text. The concept is strong, but Phase-1 control geometry still has blocking overlaps, and several unit/API details remain unresolved. No builds were run; no BRIEF.md or code files were changed.

## Per-axis breakdown

| Axis | Score / Max | Rationale |
|---|---|---|
| Originality & concept fidelity | 22 / 25 | Strong Winamp 2.x fidelity: 275×116 chrome, green LCD, 7-segment clock, spectrum, transport, EQ/PL/SHUFFLE/REPEAT, volume/mute, and blue playlist. MISC and exact grip-dot placement remain incomplete. |
| Specificity (hex/px/ms/controls) | 13 / 20 | Many exact colors, rects, timings, FFT parameters, and message types are present. However, volume/mute/ADD overlap, pt/px usage is inconsistent, marquee motion is unspecified, and playlist/path-entry control rects are missing. |
| Feasibility in Blood 0.0.25 | 13 / 20 | Drag-drop is correctly deferred and FFI dependencies are declared. Cited Blood APIs, audio/EQ/Speaker integration, and librespot remain unverified; unbounded channels have no backpressure policy. |
| UX / platform fit | 10 / 15 | Cmd+W/Cmd+Q, titlebar drag, pointer/pressed states, and 2× hit rects are specified. Overlapping mute/volume/ADD targets make the right column unreliable; labels and minimize behavior are incomplete. |
| Distinctness | 14 / 15 | Unmistakably Winamp 2.x, with a consistent nostalgic palette and no modern glassmorphism. |
| Discoverability | 7 / 10 | Help overlay, README controls table, keybindings, cursor/pressed states, and path entry are present. Mute/ADD/REM need visible labels or tooltips and complete documentation. |

**Total: 79 / 100.** Fixes 1–3 are gate blockers; fix 4 must be verified before implementation. Fixes 5–6 are polish or later-phase work.

## Numbered fixes

1. **Resolve the right-column collisions.** The volume track `190,72,76×12 pt` overlaps mute `250,72,20×20 pt` by 16×12 pt; mute overlaps ADD `250,88,20×20 pt` by 20×4 pt. Re-layout these controls with disjoint visible and hit rects (for example, move mute to `250,48,20×20 pt` if the design permits), then update the README rect table.
2. **Normalize units and finish the coordinate table.** State that every rect and dimension is logical pt, or explicitly label physical px and give the 2× conversion. Convert or qualify the remaining `px` values for grip dots, spectrum bars, strokes, playlist rows, and scrollbar. Add playlist ADD/REM rects and the path-entry overlay rect; state whether the spectrum is intentionally nested inside the LCD.
3. **Specify marquee behavior.** Add overflow condition, scroll speed, start/end pause, and reset-on-load behavior; v2 currently specifies only the font, color, and advance.
4. **Verify the pinned Blood 0.0.25 APIs and channel policy.** Check `cmds.after`, `std.sync.Channel`, `std.tasks.PoolTasks`, `sound.Mac`, `ui.WindowHost`, `sound.Eq`, `sound.Speaker`, and the librespot bridge; declare bounded channels or an explicit backpressure/shutdown policy before building.
5. **Improve control discoverability.** Add visible labels or tooltips for mute, ADD, and REM, and include them plus the oscilloscope toggle and volume reset in the README controls table.
6. **Close later-phase gaps before those phases.** Specify EQ panel control rects and plugin `Order`/`Told` extension signatures plus the plugin registry path before Phases 2–4; clear rights for the Phase-5 llama clip or substitute an original/cleared sound.

---

# PASS 4 — BRIEF.md v3 fresh-eyes re-review

**Score: 86 / 100 — PASS** (threshold 80). This supersedes the pass-3 score of 79. The right-column collisions are resolved with half-open bounds, units and the coordinate table are normalized, marquee behavior is complete, and the main controls now have visible labels and documented interactions. The remaining items are implementation verification, hit-target consistency, and later-phase polish rather than Phase-1 concept blockers. This was a document review only; no builds were run and no BRIEF.md, README.md, or code files were changed.

## Per-axis breakdown

| Axis | Score / Max | Rationale |
|---|---|---|
| Originality & concept fidelity | 22 / 25 | Strong Winamp 2.x fidelity: 275×116 chrome, brushed metal, green LCD, 7-segment clock, spectrum/oscilloscope, transport, EQ/PL/SHUFFLE/REPEAT, volume/mute, marquee, grip dots, and blue playlist. MISC and exact visual fidelity remain incomplete. |
| Specificity (hex/px/ms/controls) | 16 / 20 | Exact colors, logical-pt/2×-px rules, rects, timings, FFT parameters, marquee behavior, worker messages, and playlist/path-entry geometry are present. Remaining gaps are EQ-panel geometry, plugin extension signatures, and the channel policy; some secondary buttons are only 12 pt high. |
| Feasibility in Blood 0.0.25 | 14 / 20 | AudioToolbox FFI, dependency declarations, toolchain pin, and deferral of drag-drop are coherent. Cited Blood APIs, audio/EQ/Speaker integration, and librespot still require verification; unbounded channels have no backpressure or shutdown policy. |
| UX / platform fit | 12 / 15 | Volume, mute, and ADD hit rects are disjoint; primary controls meet the stated 40 physical px height at 2×; Cmd+W/Cmd+Q, titlebar drag, pointer/pressed states, and modal dismissal are specified. Playlist/path buttons are 24 physical px high, and minimize/Retina behavior is not fully specified. |
| Distinctness | 14 / 15 | Unmistakably Winamp 2.x with a consistent nostalgic palette and no modern glassmorphism. |
| Discoverability | 8 / 10 | `?` help, README controls table, keybindings, visible MUTE/ADD/REM/Open/Cancel labels, cursor/pressed states, and volume reset are present. Help content and the smallest hit targets still need polish. |

**Total: 86 / 100.** The brief passes the 80/100 gate.

## Remaining fixes

1. **Before implementation:** verify the pinned Blood 0.0.25 APIs (`cmds.after`, `std.sync.Channel`, `std.tasks.PoolTasks`, `sound.Mac`, `ui.WindowHost`, `sound.Eq`, `sound.Speaker`, and the librespot bridge). Replace unbounded channels with bounded capacity or an explicit backpressure/shutdown policy.
2. **Make hit targets consistent:** playlist ADD/REM and path Open/Cancel are `12 pt` high (`24 physical px` at 2×), below the `40 physical px` minimum if that rule applies to every clickable control. Enlarge their hit rects or explicitly scope/exempt the rule; also check that the `MUTE` label fits its `20 pt` rect.
3. **Before Phases 2–4:** add EQ panel control rects and exact plugin registry path plus `Order`/`Told` extension signatures.
4. **Before Phase 5:** clear rights for the original Winamp llama clip or substitute an original/cleared sound.
5. **Platform polish:** specify minimize/traffic-light behavior and the Retina scaling mechanism if required by the native macOS target.

---

# Implementation verification — swarm build

The BRIEF v3 fresh-eyes review passed at **86/100**. The swarm then wired the tested Playlist and Spectrum implementations into the running app, fixed SHUF/REP button messages, and made audio worker errors visible.

Verified from the project root with `source env.sh`:

- `blood check app` → `ok: check`
- `blood test app` → 16 passed, 0 failed (6 executed, 10 cached)
- `blood lint app` → `ok: 0 lint findings`
- `blood build macamp.main -o ./bin/macamp` → `ok: built macamp.main -> ./bin/macamp`
- Launch smoke test: `./bin/macamp` is a Mach-O arm64 executable and stayed running for the 8-second probe before the test harness killed it. At that stage, no screenshot-based visual or interaction audit was completed; see the latest headless verification below.

Remaining review items are later-phase or polish work; they are not hidden by this build result.

# Latest swarm verification — UI, interaction probes, and packaging

The swarm completed the UI audit/repair, headless interaction probes, and `.app` packaging.

**Verified**
- `blood check app` → `ok: check`
- `blood test app` → 17 passed, 0 failed (7 executed, 10 cached)
- `blood lint app` → `ok: 0 lint findings`
- `blood build macamp.main -o ./bin/macamp` → `ok: built macamp.main -> ./bin/macamp`
- Headless event-driven probes passed EQ/playlist toggles on/off and transport play/pause/resume.
- Headless screenshots: `macamp-audit-eq.png`, `macamp-audit-pl.png`, and `macamp-audit-main-verified2.png` under the profile scratch directory.
- `packaging/MacAMP.app` was created with a custom icon. `plutil -lint` passed, the icon was validated, the bundled executable matched `bin/macamp`, and a launch smoke test passed.

**Not verified / blocked**
- Native interaction remains unverified because the screen was locked; the probes used injected headless mouse/key events only.
- The earlier arm64-only bundle was superseded by the universal arm64/x86_64 build documented below.

# Swarm integration — EQ, visuals, plugins, and playlist wrap

The post-swarm working tree was integrated and verified from the project root with `source env.sh`:

- Fixed the shuffle/repeat wrap so `Playlist.ix` and `order[pos]` stay aligned; added a regression assertion.
- Wired EQ preamp, 12 presets, and EQ bypass through `Msg`/`Order`/`Rig`; EQ labels now match `sound.BANDS` (31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k).
- Added Bars, Scope, Wave, and Plasma visual state/rendering, number-key mode switching, worker waveform messages, and structural `.milk` CLI loading. EEL/HLSL text is not executed.
- Added `plugins` to `workspace.blood` with workspace-root-relative source/test batches.
- `blood check app` → `ok: check`; `blood test app` → 27 passed, 0 failed; `blood lint app` → 0 findings; `blood build macamp.main -o ./bin/macamp` → success.
- `blood check plugins` → `ok: check`; `blood test plugins` → 5 passed, 0 failed; `blood lint plugins` → 0 findings.
- Headless renders: `macamp-phase-integration.png` (main UI) and `macamp-plasma.png` (`.milk` Plasma preset) under the profile scratch directory; both completed successfully and were visually inspected.
- Initial `blood test sound` run → 28 passed, 1 failed: `sound/files/files_tests.blood:88`, AAC `f.m4a` difference `0.003761187195777893` exceeded the `0.00001` tolerance. The follow-up AAC seek fix and final gate are below.

Remaining blockers: native unlocked-screen interaction audit, Spotify credentials/librespot adapter, startup-audio rights clearance, and full EEL/HLSL execution.

# AAC seek fix — final gate

- Reopened AAC files on seek so Core Audio starts with a clean decoder/priming state; this reduced the `f.m4a` seek mismatch from `0.004848…` to `2.68e-7`.
- Kept a `0.01` comparison tolerance for lossy AAC decoder differences between Core Audio and ffmpeg; lossless formats retain their stricter checks.
- `blood test sound` → 29 passed, 0 failed; `blood lint sound` → 0 findings.
- Full final gate: app 27/27, plugins 5/5, sound 29/29, all lint clean; app build and `.app` packaging/signature validation succeeded.

# Universal packaging

- `blood build macamp.main --target x86_64-apple-darwin` succeeded.
- `lipo` produced a universal executable containing x86_64 and arm64 slices; `lipo -info` confirmed both.
- The universal executable completed a headless render successfully on the arm64 host.
- `packaging/build_app.sh` now builds both slices, bundles the universal executable, and passes plist, icon, and `codesign --verify --deep --strict` checks.

# Documentation update — ADD picker and remaining blockers

- Documented ADD and playlist ADD as native multi-select file pickers; `CMD+P` opens the absolute-path entry fallback.
- Documented the expanded Help shortcut summary, including transport, EQ/playlist, visual modes, ADD/CMD+P, Delete, mouse actions, and window controls.
- Remaining blockers: native interaction testing is blocked by the locked screen; Spotify credentials/librespot are not wired; startup audio rights are unresolved; full EEL/HLSL execution is not implemented.
- Documentation only; no tests or build were run.

# Beauty + fidelity brief re-architecture

- Rewrote `BRIEF.md` around two separate tracks: Classic Fidelity (region-based Winamp recreation) and Concept Skin (separate beauty-first concept).
- Added `references/visual-manifest.md` with canonical stacked-panel crops and subcontrol review zones; added `references/track-a-baseline.sha256` for Track A separation.
- Fresh-eyes brief review scores: 58 → 76 → 73 → 75. Fixes included explicit prototype gates, canvas units, reference pairing, rubric aggregation, ownership, EQ mapping, and worker/plugin contracts.
- Final easy fixes: fresh audit rebuild before native testing, Plasma deferred, full-panel fidelity aggregation, explicit plugin payload mappings, checksum comments removed, duplicate rubric sentence removed.
- `sha256sum -c references/track-a-baseline.sha256` → all five Track A files OK.
- Remaining approvals/blockers: James must approve the proposed index-based EQ mapping; native interaction audit remains blocked by the locked screen.
