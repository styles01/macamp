# MacAMP — BRIEF (v4.2, beauty + fidelity)

TITLE: MacAMP — two separate visual tracks: Classic Fidelity and Concept Skin.

STATUS: James authorized the swarm build in the latest message. This brief records that authorization. Track A production edits may proceed after the visual gates; Track B remains non-production mockups until James selects a concept. The proposed canvas is approved for this build; the EQ mapping remains pending and is not part of the visual build.

## Linear workflow and gates

1. **Reference/canvas approval:** James approves the reference captures and canvas.
2. **Non-production prototype:** all mockups, including concept files, stay in `sketches/` or scratch space. No production `app/` or `assets/` edits.
3. **Non-production audit build:** build only a scratch/prototype executable for the later native audit; this is not production authorization.
4. **Track A fidelity + beauty:** review and fix every region in `references/visual-manifest.md`; pass both rubrics with no High defects. All fixes remain prototype-only.
5. **Track B provisional selection:** compare 2–3 non-production concepts head-to-head against Track A; James selects one for review only.
6. **Beauty review:** both Track A and the selected Track B must pass the beauty rubric.
7. **Native interaction audit:** rebuild the non-production audit executable immediately before the audit and audit that exact candidate. Audit both tracks with unlocked-screen mouse, keyboard, state, window-control, and picker checks. Headless probes are not native audits.
8. **Final James gate:** written approval is required before any production `app/` or `assets/` file is created/edited and before production build.

Any failed gate returns to step 2 for prototype rework. No pre-approval fix becomes a production edit.

## Track A — Classic Fidelity (primary)

GOAL: Recreate the original Winamp 2.x visual language as closely as possible, uniformly upscaled to MacAMP's chosen canvas. This is not a pixel-by-pixel bitmap copy and not a generic modern player.

CANVAS: All geometry is **logical px, not pt**. The canonical reference and MacAMP logical canvas are 275×116 px; MacAMP renders the vector skin at 1100×464 physical px (4× the reference). If James chooses another canvas, scale every shape, stroke, spacing, and glyph uniformly. The old README/v3 pt-based coordinate table is superseded.

VISUAL SYSTEM:
- Original control order and proportions: titlebar tapes/grip, window controls, LCD, time, readouts, analyzer/oscilloscope, volume/balance, EQ/PL, transport, shuffle/repeat, seek, playlist/EQ.
- Materials: brushed metal, fine bevel highlights and shadows, black LCD, green phosphor, blue playlist selection.
- Shapes/shading/techniques: reproduce the original forms, glyph construction, lighting, depth, and state changes using vector shapes/canvas, not original bitmap pixels.
- Upscaling: scale shapes, strokes, spacing, and typography coherently; do not simply enlarge pixels or invent a new layout.

ANTI-GENERIC-UX CHECKLIST: control inventory and topology must match the manifest; any rearranged or missing control is High severity. Proportions, palette, glyph construction, bevel/lighting, and state changes must be documented against reference crops. Objective rejection rules: clutter = overlapping hit rects or unreadable text; modern chrome = materials not present in the reference; arbitrary gradients = gradients outside the reference palette.

REGION REVIEW: review **every region** in `references/visual-manifest.md`: titlebar, menu, window controls, LCD bay, clutter, time, analyzer/oscilloscope (Bars, Scope, and Wave states), ticker, readouts, volume, balance, EQ, PL, seek, transport, add, shuffle, repeat, bolt, EQ panel (ON, AUTO, PRESETS, curve, preamp slider/label, all ten sliders and frequency labels), and playlist panel (list, scrollbar, ADD, REM, SEL, MISC, transport, time, list options). `mute_extension` is interaction-only, not a Winamp fidelity region. Plasma is deferred and excluded from the current fidelity gate. Pair the reference crop with the render crop, explain shapes, shading, glyph construction, lighting, and techniques, list deviations, and score fidelity.

FIDELITY RUBRIC /100: topology/control inventory 25; proportions 20; palette/material 20; glyph/bevel/shading 20; state/legibility 15. Anchors: 100 = no deviations; 90 = minor deviations with no High defect; 97 = target overall; 0 = wrong topology or missing signature controls. Region score is the weighted sum. Aggregate units are the full-panel crops: `main_panel`, `eq_panel`, and `playlist_panel`. Each full-panel score uses the same weighted rubric over the entire panel; subregions are diagnostic only and do not enter the aggregate. Overall fidelity is the arithmetic mean of the three full-panel scores because each panel is 275×116. This covers 100% of each panel, so there is no uncovered-area denominator and no double counting. Any High defect caps overall fidelity at 89. Every region must score at least 90 and overall fidelity must be at least 97. Severity: High = wrong topology, missing signature element, unreadable/misleading state, or broken interaction; Medium = noticeable glyph/shading deviation; Low = minor polish.

BEAUTY RUBRIC /100 (applies to Track A and Track B): composition 20; material/lighting 20; color 15; typography 15; hierarchy/spacing 15; motion/state 10; originality/delight 5. Anchors: 100 = no deviations; 90 = minor issues; 97 = target. Beauty score is the weighted sum; pass threshold is 97, and any High defect caps it at 89. Track A must be tactile, crisp, coherent, legible, and hierarchical, with clear enabled, disabled, active, hover, and pressed states.

INTERACTION RUBRIC /100: hit targets 25; feedback 20; keyboard 15; native window behavior 20; audio/state 20. Anchors: 100 = all pass; 90 = minor issues with no High defect; 0 = broken core interaction. Interaction score is the weighted sum; pass threshold is 97, and any High defect caps it at 89. **Track A Overall UX = 0.4×fidelity + 0.3×beauty + 0.3×interaction. Track B Overall UX = 0.5×beauty + 0.5×interaction**, because Winamp fidelity does not apply to a different concept. Each track must be at least 97 and no High defect may remain.

## Track B — Concept Skin (secondary, separate)

GOAL: A separate, stunning skin with a genuinely different concept, inspired by classic Winamp skin libraries or an original direction. It must not replace or merge with Track A.

DELIVERABLE: 2–3 distinct interactive mockups, each with a concept statement, distinct visual grammar, non-goals, actual-size and enlarged presentation views. Present them head-to-head against Track A and wait for James's selection before production UI edits. A recolor-only Winamp or generic modern player is not a valid concept.

BEAUTY RUBRIC /100: composition 20; material/lighting 20; color 15; typography 15; hierarchy/spacing 15; motion/state 10; originality/delight 5. Use the shared weighted rubric above; target at least 97/100 beauty. Review each region with the same vision method where a reference exists, and explain shapes, shading, and techniques.

SEPARATION: separate files/view. Track A-owned files remain byte-identical when Track B is added; a toggle swaps the whole view. Shared integration files may be edited only by the integration owner. Before integration, record the Track A SHA-256 baseline; after integration, record `sha256sum -c`, `git status --short`, `blood check app`, `blood test app`, `blood lint app`, and build results. Never refactor Track A to make room for Track B.

## Subagent brief and ownership (mandatory)

OWNERSHIP:
- Classic visual owner: `app/skin.blood`, `app/skin_main.blood`, `app/skin_controls.blood`, `app/skin_vector.blood`, `assets/skin/vector/main.svg`.
- Concept visual owner: pre-selection mockups in `sketches/`, plus proposed `app/concept_main.blood`, `app/concept_controls.blood`, `assets/skin/concept/main.svg`, created only after James selects Track B.
- Integration owner: `app/main.blood`, `app/on.blood`, `app/ui.blood`, `app/panels.blood`, `app/state.blood`, `package.blood`, `app/package.blood`, `BRIEF.md`, `README.md`, `references/visual-manifest.md`.
- Approver: James. No concurrent edits to the same files.

Before Track B integration, the integration owner verifies or regenerates `references/track-a-baseline.sha256` for every Track A file, including untracked and staged files. After integration, run `sha256sum -c references/track-a-baseline.sha256` and `git status --short`; record both results. A plain `git diff` alone is insufficient because it misses untracked and staged files.

1. Read this brief and `references/visual-manifest.md` before editing.
2. Use fresh-eyes adversarial reviewers; do not inflate scores.
3. Review by region with vision: reference crop + render crop + written explanation of shapes, shading, and techniques.
4. Separate fidelity, beauty, and interaction scores. Headless renders are not native interaction audits.
5. Report concrete defects and exact evidence; never claim a visual or native audit without real screenshots/checks.

## Engineering requirements (target contract)

`references/visual-manifest.md` is the authoritative visual geometry source. The earlier v3 coordinate table and conflicting README geometry are superseded and must be reconciled before implementation. Audio, EQ, playlist, plugin, packaging, and milestone requirements below remain engineering constraints, not visual authority. Phase 1 includes the Classic skin but no animated visuals until Phase 3.

EQ DISTINCTION AND MAPPING: the reference's visual labels are 60, 170, 310, 600, 1K, 3K, 6K, 12K, 14K, 16K. The DSP bands are 31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 Hz. Proposed index-based mapping for James approval: `Band(0)` visual 60 → DSP 31.25; `Band(1)` visual 170 → DSP 62.5; `Band(2)` visual 310 → DSP 125; `Band(3)` visual 600 → DSP 250; `Band(4)` visual 1K → DSP 500; `Band(5)` visual 3K → DSP 1000; `Band(6)` visual 6K → DSP 2000; `Band(7)` visual 12K → DSP 4000; `Band(8)` visual 14K → DSP 8000; `Band(9)` visual 16K → DSP 16000. This is an index mapping, not a claim of frequency equivalence; James must approve it before implementation.

## Controls & keybindings

Space play/pause · Left/Right seek ±5 s · Up/Down volume ±5% · E EQ toggle · L PL toggle · `?` help overlay · Cmd+W close · Cmd+Q quit · Cmd+P absolute-path fallback · Escape dismisses overlay only · wheel seek/row scroll · ADD opens native file picker · playlist ADD/REM add/remove · mute toggles mute. Mute and playlist operations are UI-owned; the audio worker receives only the target messages below. README geometry must point to the manifest rather than duplicate a conflicting table.

## Worker protocol & Blood wiring (target contract)

`Order`: `Load(path)`, `Play`, `Pause`, `Stop`, `Seek(ms)`, `Volume(v)`, `Band(ix, db)`, `Preamp(db)`, `Preset(ix)`, `EqEnabled(on)`, `Quit`. `Told`: `Position {ms, rate, kbps}`, `Channels {channels}`, `Duration {ms}`, `State {playing}`, `Levels {levels}`, `Wave {wave}`, `Ended`, `Error {msg}`, `Track {uri, title}`, `Volume {v}`. The current implementation uses unbounded channels; the target contract is bounded channels with capacity 64 orders and 256 told messages, backpressure when full, and shutdown closes and drains both channels. That target must be implemented and documented before production coding; do not claim the current channels are bounded. `fork { macamp.play_on(...) }` runs inside `scope { ... }`; `std.tasks.PoolTasks` is provided in root `main` alongside `sound.Mac` and `ui.WindowHost`. `app/package.blood` declares `ui` (`allow_ffi: true`, `allow_callbacks: ["blood_ui_live_relayout_cb"]`), `ui.app`, `ui.desktop`, `sound`, and `svg`; `workspace.blood` pins toolchain `0.0.25`; `env.sh` exports `PATH`, `DEVELOPER_DIR`, and `SDKROOT=$(xcrun --sdk macosx --show-sdk-path)`.

## Channel and plugin contract

Channel ownership: `Order` may have multiple producers (integration owner and plugin registry); the audio worker is the sole producer of `Told`; `app/on.blood` is the sole consumer/drain. A full channel applies blocking backpressure and never silently drops audio state. Shutdown ordering: stop new `Order` sends, close the order channel, drain pending `Told`, close the told channel, then join the worker.

Plugin contract: use the exact `macamp.plugins.Order` and `macamp.plugins.Told` variants in `plugins/protocol.blood`: `Order` = `Load`, `Play`, `Pause`, `Stop`, `Seek`, `Volume`, `Band`, `Quit`; `Told` = `Position`, `State`, `Levels`, `Error`, `Track`, `Volume`. `Position`, `State`, `Levels`, and `Error` map directly to the same `macamp.Told` payloads. `Track {uri, title}` maps to `macamp.Told.Track {uri, title}`; `Volume {v}` maps to `macamp.Told.Volume {v}`. Plugin `Order` variants map directly to `macamp.Order` where present; unsupported variants return `Error`. `plugins/registry.blood` performs these mappings; no other extension signatures are authorized.

## Audio & plugins

Audio: Blood-side decoding borrowed from `awesamarth/bloodify` `sound` package (MIT), which uses macOS AudioToolbox FFI for local MP3/AAC/FLAC/WAV; `sound.Eq` DSP in the same worker; `sound.Speaker` output. No `afplay` subprocess.

Input: CLI file args + M3U/PLS parsing (`#EXTINF`, relative paths, UTF-8, CRLF) + native file picker, with Cmd+P absolute-path entry as fallback. Finder drag-drop is NOT in Phase 1 (no `ui.app` drop API in Blood 0.0.25); revisit via an explicit FFI drop host in a later phase.

Plugin registry: `plugins/` is a workspace member with a JSON manifest (`name`, `version`, `entry`, `permissions`), load/unload lifecycle, and the exact message signatures defined above. Spotify (Premium + Developer credentials supplied by James) is the first plugin, built on Bloodify's `librespot`.

## Canonical milestone list (one at a time)

1. **Phase 1** — Classic Fidelity skin + MP3 playback + transport + volume + playlist (offline, bare executable; no animated visuals until Phase 3, no startup sound, no Spotify, no `.app`).
2. **Phase 2** — 10-band EQ + presets.
3. **Phase 3** — MilkDrop-style visuals in Blood (`.milk` preset parsing as plugin later).
4. **Phase 4** — Spotify plugin via librespot.
5. **Phase 5** — startup sound: James explicitly chose the original Winamp llama clip for now, with MacAMP voice redo via stem separation (Meta extraction / RoFormer / Demucs) later. Rights clearance is James's call.
6. **Phase 6** — wrapped macOS `.app` with custom MacAMP icon (James's MVP decision).

MOOD: Track A is nostalgic, tactile, brushed-metal 1997 desktop appliance: green phosphor, blue selection, zero modern glassmorphism. Track B is a separate beauty-first concept and must be evaluated on its own merits.

REFERENCE: `references/visual-manifest.md`; `/Volumes/1TBSSDClawd/workspaces/loca/winamp-ref/winamp-screenshots/`; `/Volumes/1TBSSDClawd/workspaces/loca/bloodify-ref` (awesamarth/bloodify, MIT).
