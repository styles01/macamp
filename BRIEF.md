# MacAMP — BRIEF (v3, pass-3 fixes)

TITLE: MacAMP — original Winamp 2.x interface, native macOS, written in Blood.

CONCEPT: A faithful clone of the classic Winamp 2.x player as a native Blood desktop app, before any reskin. Dark brushed-metal chrome, black LCD with green phosphor readout, animated green spectrum bars, beveled transport buttons, and blue-selected playlist. The 1997–2000 Winamp object itself, rebuilt in Blood.

## Canonical coordinate table (logical pt; 2× Retina conversion)
- **Unit rule:** all source rects, coordinates, dimensions, speeds, stroke widths, dot sizes/pitches, bar widths/gaps, row heights, and scrollbar widths are **logical pt**. At 2× Retina, **physical px = 2 × logical pt** (and physical px/s = 2 × logical pt/s); for example, `20 pt = 40 physical px`. Rects use half-open bounds, so touching edges do not overlap. Window `275 × 116 pt` (`550 × 232 physical px` at 2×), fixed, non-resizable; chrome `#2b2b3c`, bevel highlight `#5a5a6e`, shadow `#14141f`.
- Titlebar: `0,0,275×14 pt`; 12 grip dots with centers starting at `8,7`, `2 pt` diameter, `4 pt` pitch, `#5a5a6e`; titlebar drag moves the window; Cmd+W closes, Cmd+Q quits.
- LCD: `14,22,152×58 pt`, `#000000`, `1 pt` inner bevel. It intentionally contains the time/readouts, marquee, and spectrum/oscilloscope.
- Time: `20,26,64×22 pt`: 7-segment digits drawn as `ui.canvas.Ctx` polygons, cell `11×18 pt`, segment thickness `2 pt`, off-segments `#003300` at 12% alpha, colon blink 1 Hz, `#00ff00`.
- Bitrate / sample rate: bitrate `90,26,76×10 pt` and sample rate `90,38,76×10 pt`, both right-aligned to `x=166`; decoded from `Told.Bitrate`/`Told.SampleRate`, fallback `--- kbps` / `--- kHz`.
- Marquee: `20,48,140×12 pt`; Blood `FACE_MONO` 11 pt (monospace advance `6.6 pt/glyph`), `#00ff66`. If the title overflows the `140 pt` marquee rect (measured width > `140 pt`), scroll leftward at `60 pt/s` (`120 physical px/s` at 2×), pause `2 s` at the start (offset 0) and `2 s` at the end, then restart from offset 0; otherwise keep the title static and centered. On every track `Load`, reset the offset to 0 and restart the initial `2 s` pause.
- Spectrum / oscilloscope: `14,60,78×20 pt`, intentionally nested inside the LCD; 20 log-spaced bands 40 Hz–16 kHz from 1024-point Hann FFT over decoded PCM; bars `2 pt` wide / `2 pt` gap; peak-hold `500 ms`, decay `60 pt/s`; gradient `#00ff00` → `#ffff00` at peak; tick `83 ms` (12 fps) via `cmds.after(std.time.Duration { ns: 83_000_000 }, msg)`. Click toggles oscilloscope: `#00ff00` `1 pt` stroke, zero-crossing trigger; hit rect is the same `14,60,78×20 pt` (`156×40 physical px` at 2×).
- Transport buttons (`23 × 24 pt` → `46 × 48 physical px` at 2×, meeting the 40 physical px minimum hit height): `<<` x=16, `PLAY` x=39, `PAUSE` x=62, `STOP` x=85, `>>` x=108, all y=88; `EQ` x=145, `PL` x=170, `SHUFFLE` x=195, `REPEAT` x=220, y=88. Pointer cursor + pressed/active state on every clickable control.
- Volume: visible track `190,68,76×12 pt`; hit rect `190,64,76×20 pt` (`152×40 physical px` at 2×), intentionally containing the visible track; range 0.0–1.0, default 0.7; double-click resets to 0.7. Mute button `250,40,20×20 pt`, visible label `MUTE`; its rect is disjoint from the volume hit rect and `ADD`.
- In-app "Open file…" entry: `ADD` button `250,88,20×20 pt`, visible label `ADD`, opens a modal path-entry overlay `40,32,195×52 pt`; path input `48,40,179×20 pt`; Open `48,64,80×12 pt`; Cancel `147,64,80×12 pt`. Type an absolute path; Enter or Open loads, Escape or Cancel dismisses; underlying controls are disabled while the overlay is open.
- Equalizer panel (toggled by `EQ`): 275 × 116 pt; EQ ON/bypass + preamp slider (−12..+12 dB); 10 vertical sliders `ui.kit.slider` `SliderSpec { min: -12.0, max: 12.0, step: 1.0 }` at 60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000 Hz; thumb `#00ff00`, track `#14141f`; PRESET dropdown: Flat, Bass Boost, Treble Boost, Rock, Pop.
- Playlist panel (toggled by `PL`): `0,0,275×116 pt`; `#000000` background, focused selection `#0000bc`, unfocused `#5a5a6e`, text `#ffffff`; list `14,22,225×76 pt`, row height `14 pt`, scrollbar `239,22,8×76 pt` (width `8 pt`); playlist `ADD` `14,100,40×12 pt` and `REM` `58,100,40×12 pt`, with visible labels; wheel scroll, double-click plays, Delete removes.

## Controls & keybindings
Space play/pause · Left/Right seek ±5 s · Up/Down volume ±5% · E EQ toggle · L PL toggle · `?` help overlay · Cmd+W close · Cmd+Q quit · Escape dismisses overlay only · wheel seek/row scroll · ADD opens path entry · playlist ADD/REM add/remove · mute toggles mute. README ships full controls table with rects.

## Worker protocol & Blood wiring
`Order`: Load(path), Play, Pause, Stop, Seek(ms), SetVolume(f64), SetEqGain(ix, db), SetEqEnabled(bool), Quit. `Told`: Position(ms), Duration(ms), State(playing), Bitrate(kbps), SampleRate(kHz), Error(msg). Unbounded `std.sync.Channel<Order>` / `Channel<Told>`; `fork { macamp.play_on(...) }` inside `scope { ... }`; `std.tasks.PoolTasks` provided in root `main` alongside `sound.Mac` and `ui.WindowHost`. `app/package.blood`: `Dep { name: "ui", allow_ffi: true, allow_callbacks: ["blood_ui_live_relayout_cb"] }`, `Dep { name: "ui.app", allow_ffi: true }`, `Dep { name: "sound", allow_ffi: true }`; `workspace.blood` pins toolchain `0.0.25`; `env.sh` exports `PATH`, `DEVELOPER_DIR`, `SDKROOT=$(xcrun --sdk macosx --show-sdk-path)`.

## Audio & plugins
Audio: Blood-side decoding borrowed from `awesamarth/bloodify` `sound` package (MIT), which uses macOS AudioToolbox FFI for local MP3/AAC/FLAC/WAV; `sound.Eq` DSP in the same worker; `sound.Speaker` output. No `afplay` subprocess.
Input: CLI file args + M3U/PLS parsing (`#EXTINF`, relative paths, UTF-8, CRLF) + in-app path entry. Finder drag-drop is NOT in Phase 1 (no `ui.app` drop API in Blood 0.0.25); revisit via an explicit FFI drop host in a later phase.
Plugin contract: `plugins/` registry with `plugin.blood` manifest (`name`, `version`, `entry`, `permissions`), load/unload lifecycle, `Order`/`Told` extension points. Spotify (Premium + Developer credentials supplied by James) is the first plugin, built on Bloodify's `librespot`.

## Canonical milestone list (one at a time)
1. **Phase 1** — original 2.x skin + MP3 playback + transport + volume + playlist (offline, bare executable; no startup sound, no visuals, no Spotify, no `.app`).
2. **Phase 2** — 10-band EQ + presets.
3. **Phase 3** — MilkDrop-style visuals in Blood (`.milk` preset parsing as plugin later).
4. **Phase 4** — Spotify plugin via librespot.
5. **Phase 5** — startup sound: James explicitly chose the original Winamp llama clip for now, with MacAMP voice redo via stem separation (Meta extraction / RoFormer / Demucs) later. Rights clearance is James's call.
6. **Phase 6** — wrapped macOS `.app` with custom MacAMP icon (James's MVP decision).

MOOD: Nostalgic, tactile, brushed-metal 1997 desktop appliance. Green phosphor, blue selection, zero modern glassmorphism.

REFERENCE: `/Volumes/1TBSSDClawd/workspaces/loca/winamp-ref/winamp-screenshots/` (znation/nostalgia); `/Volumes/1TBSSDClawd/workspaces/loca/bloodify-ref` (awesamarth/bloodify, MIT).
