# MacAMP

Original Winamp 2.x interface, native macOS, written in Blood (toolchain `0.0.25`). Brushed-metal chrome, black LCD with green phosphor readout, animated green spectrum bars, beveled transport buttons, blue-selected playlist.

## Build & test

```sh
cd /Users/clawdio/workspace/macamp
source env.sh                     # PATH=$HOME/.blood/bin, DEVELOPER_DIR, SDKROOT
blood guide                       # syntax/laws; blood guide std; blood guide list
blood check app                   # typecheck & ownership
blood test app                    # app tests
blood lint app                    # lint
blood build macamp.main -o ./bin/macamp
./bin/macamp                      # run the bare executable
```

Current packaging: `packaging/MacAMP.app` is a verified wrapped macOS app with a custom icon. Rebuild it with `packaging/build_app.sh`. The bundled executable is arm64-only; an Intel laptop needs a universal or Intel build.

`workspace.blood` pins toolchain `0.0.25` with members `app`, `sound`. `env.sh` exports `PATH`, `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, and `SDKROOT=$(xcrun --sdk macosx --show-sdk-path)`. `app/package.blood` declares `ui` (`allow_ffi: true`, `allow_callbacks: ["blood_ui_live_relayout_cb"]`), `ui.app` and `ui.desktop` (`allow_ffi: true`), and `sound` (`allow_ffi: true`).

## Coordinate table (all source geometry logical pt; 2× Retina conversion)

**Unit rule:** every rect, coordinate, dimension, speed, stroke width, dot size/pitch, bar width/gap, row height, and scrollbar width below is **logical pt**. At 2× Retina, **physical px = 2 × logical pt** (and physical px/s = 2 × logical pt/s); for example, `20 pt = 40 physical px`. Rects use half-open bounds, so touching edges do not overlap. Window `275 × 116 pt` (`550 × 232 physical px` at 2×), fixed, non-resizable. Chrome `#2b2b3c`, bevel highlight `#5a5a6e`, shadow `#14141f`.

| Element | Rect (`x, y, w×h` pt) | 2× physical px rect | Details |
|---|---|---|---|
| Titlebar | `0,0,275×14` | `0,0,550×28` | 12 grip dots with centers starting at `8,7`, `2 pt` diameter, `4 pt` pitch, `#5a5a6e`; drag moves window; Cmd+W closes, Cmd+Q quits |
| LCD | `14,22,152×58` | `28,44,304×116` | `#000000`, `1 pt` inner bevel; intentionally contains time/readouts, marquee, and spectrum/oscilloscope |
| Time | `20,26,64×22` | `40,52,128×44` | 7-segment digits drawn as `ui.canvas.Ctx` polygons, cell `11×18 pt`, segment thickness `2 pt`, off-segments `#003300` at 12% alpha, colon blink 1 Hz, `#00ff00` |
| Bitrate | `90,26,76×10` | `180,52,152×20` | right-aligned to `x=166`; decoded from `Told.Bitrate`; fallback `--- kbps` |
| Sample rate | `90,38,76×10` | `180,76,152×20` | right-aligned to `x=166`; decoded from `Told.SampleRate`; fallback `--- kHz` |
| Marquee | `20,48,140×12` | `40,96,280×24` | Blood `FACE_MONO` 11 pt, monospace advance `6.6 pt/glyph`, `#00ff66`; behavior below |
| Spectrum / oscilloscope hit | `14,60,78×20` | `28,120,156×40` | intentionally nested inside LCD; 20 log-spaced bands 40 Hz–16 kHz from 1024-point Hann FFT over decoded PCM; bars `2 pt` wide / `2 pt` gap; peak-hold `500 ms`, decay `60 pt/s`; gradient `#00ff00` → `#ffff00` at peak; tick `83 ms` (12 fps) via `cmds.after(std.time.Duration { ns: 83_000_000 }, msg)`; click toggles oscilloscope (`#00ff00` `1 pt` stroke, zero-crossing trigger) |
| Volume visible track | `190,68,76×12` | `380,136,152×24` | range 0.0–1.0, default 0.7; double-click resets to 0.7 |
| Volume hit rect | `190,64,76×20` | `380,128,152×40` | click/drag sets volume; intentionally contains the visible track and is disjoint from mute and ADD |
| Mute | `250,40,20×20` | `500,80,40×40` | visible label `MUTE`; toggles mute; disjoint from volume hit rect and ADD |
| `<<` / `PLAY` / `PAUSE` / `STOP` / `>>` | `16,88,23×24`; `39,88,23×24`; `62,88,23×24`; `85,88,23×24`; `108,88,23×24` | `32,176,46×48`; `78,176,46×48`; `124,176,46×48`; `170,176,46×48`; `216,176,46×48` | transport buttons; each `46×48 physical px` at 2×, meeting the 40 physical px minimum hit height |
| `EQ` / `PL` / `SHUFFLE` / `REPEAT` | `145,88,23×24`; `170,88,23×24`; `195,88,23×24`; `220,88,23×24` | `290,176,46×48`; `340,176,46×48`; `390,176,46×48`; `440,176,46×48` | panel and mode buttons |
| `ADD` | `250,88,20×20` | `500,176,40×40` | visible label `ADD`; opens the native multi-select file picker |
| Playlist panel (alternate view) | `0,0,275×116` | `0,0,550×232` | `#000000` background, focused selection `#0000bc`, unfocused `#5a5a6e`, text `#ffffff` |
| Playlist list | `14,22,225×76` | `28,44,450×152` | row height `14 pt`; wheel scroll, double-click plays, Delete removes |
| Playlist scrollbar | `239,22,8×76` | `478,44,16×152` | width `8 pt` |
| Playlist `ADD` | `14,100,40×12` | `28,200,80×24` | visible label `ADD`; opens the native multi-select file picker |
| Playlist `REM` | `58,100,40×12` | `116,200,80×24` | visible label `REM`; removes the selected entry |
| Path-entry overlay (CMD+P fallback) | `40,32,195×52` | `80,64,390×104` | modal; underlying controls are disabled while open |
| Path input | `48,40,179×20` | `96,80,358×40` | type an absolute path; Enter loads |
| Path Open | `48,64,80×12` | `96,128,160×24` | loads the entered path |
| Path Cancel | `147,64,80×12` | `294,128,160×24` | dismisses the overlay; Escape does the same |

Marquee behavior: if the title overflows the `140 pt` marquee rect (measured width > `140 pt`), scroll leftward at `60 pt/s` (`120 physical px/s` at 2×), pause `2 s` at the start (offset 0) and `2 s` at the end, then restart from offset 0. If the title width is at most `140 pt`, keep it static and centered. On every track `Load`, reset the offset to 0 and restart the initial `2 s` pause.

Every clickable control shows a pointer cursor and a pressed/active state. Mute, ADD, and playlist REM have visible labels; the path overlay has Open and Cancel buttons.

## Panels

- **EQ** (toggled by `EQ`): `275 × 116 pt`; EQ ON/bypass + preamp slider (−12..+12 dB); 10 vertical `ui.kit.slider` controls with `SliderSpec { min: -12.0, max: 12.0, step: 1.0 }` at 31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 Hz; thumb `#00ff00`, track `#14141f`; PRESET dropdown: Flat, Bass, Less Bass, Vocal, Treble, Loud, Rock, Electronic, Acoustic, Classical, Podcast, Night.
- **Playlist** (toggled by `PL`): alternate `0,0,275×116 pt` panel; list, scrollbar, and playlist ADD/REM rects are specified above. Wheel scroll, double-click plays, Delete removes.
- **Path entry** (opened by `CMD+P` as the path-entry fallback): modal overlay `40,32,195×52 pt`; input `48,40,179×20 pt`; Open `48,64,80×12 pt`; Cancel `147,64,80×12 pt`. Enter or Open loads an absolute path; Escape or Cancel dismisses.

## Controls & keybindings

| Control / input | Action |
|---|---|
| `<<` (`16,88,23×24`) / `>>` (`108,88,23×24`) | previous / next track |
| `PLAY` (`39,88,23×24`), `PAUSE` (`62,88,23×24`), `STOP` (`85,88,23×24`) | play / pause / stop |
| `EQ` (`145,88,23×24`) / `PL` (`170,88,23×24`) | toggle EQ / playlist panel |
| `SHUFFLE` (`195,88,23×24`) / `REPEAT` (`220,88,23×24`) | shuffle / repeat |
| `ADD` (`250,88,20×20`) | open the native multi-select file picker |
| Playlist `ADD` (`14,100,40×12`) / `REM` (`58,100,40×12`) | open the native multi-select picker / remove selected playlist entry |
| `CMD+P` | open the path-entry fallback (absolute path, Enter to load) |
| Path input (`48,40,179×20`) | type an absolute path in the fallback |
| Path Open (`48,64,80×12`) / Cancel (`147,64,80×12`) | load / dismiss path entry |
| Mute (`250,40,20×20`) | toggle mute |
| Volume (`190,64,76×20` hit, visible `190,68,76×12`) | drag to set 0.0–1.0; double-click resets 0.7 |
| Spectrum (`14,60,78×20`) | click toggles oscilloscope |
| Titlebar (`0,0,275×14`) | drag moves window |
| Space | play/pause |
| Left / Right | seek ±5 s |
| Up / Down | volume ±5% |
| E / L | EQ / PL toggle |
| `?` | help overlay |
| `1` / `2` / `3` / `4` | Bars / Scope / Wave / Plasma visual mode |
| Escape | dismiss overlay only |
| Cmd+W / Cmd+Q | close / quit |
| Wheel | seek / row scroll |
| Delete | remove selected playlist entry |
| Double-click playlist row | play |

The `?` Help overlay summarizes Space play/pause, Left/Right seek, Up/Down volume, E/L EQ/playlist, 1–4 visual modes, ADD native picker, CMD+P path entry, Delete remove, double-click playlist play, spectrum/mute clicks, SHUF/REP toggles, CMD+W/CMD+Q close/quit, and Escape dismissal.

## Worker protocol & Blood wiring

`Order`: `Load(path)`, `Play`, `Pause`, `Stop`, `Seek(ms)`, `Volume(v)`, `Band(ix, db)`, `Preamp(db)`, `Preset(ix)`, `EqEnabled(on)`, `Quit`.
`Told`: `Position(ms)`, `Duration(ms)`, `State(playing)`, `Bitrate(kbps)`, `SampleRate(kHz)`, `Levels([f64;20])`, `Wave([f64;78])`, `Error(msg)`.

Unbounded `std.sync.Channel<Order>` / `Channel<Told>`; `fork { macamp.play_on(...) }` inside `scope { ... }`; `std.tasks.PoolTasks` provided in root `main` alongside `sound.Mac` and `ui.WindowHost`.

## Audio & plugins

Blood-side decoding borrowed from `awesamarth/bloodify` `sound` package (MIT), using macOS AudioToolbox FFI for local MP3/AAC/FLAC/WAV; `sound.Eq` DSP in the same worker; `sound.Speaker` output. No `afplay` subprocess.

Input: CLI file args + M3U/PLS parsing (`#EXTINF`, relative paths, UTF-8, CRLF) + the native multi-select file picker (ADD) + the `CMD+P` in-app path-entry fallback. A CLI `.milk` path loads the structural preset parser and visual settings; EEL/HLSL text is retained but not executed. Finder drag-drop is **not** in Phase 1 (no `ui.app` drop API in Blood 0.0.25); revisit via an explicit FFI drop host in a later phase.

Plugin contract: `plugins/` is a workspace member with a JSON manifest (`name`, `version`, `entry`, `permissions`), load/unload lifecycle, and `Order`/`Told` extension points. The Spotify adapter is an offline, credential-gated scaffold; no librespot connection or playback is claimed until James supplies credentials and the adapter is wired.

## Remaining blockers

- Native interaction testing is blocked by the locked screen; native picker interaction remains unverified.
- Spotify credentials and the librespot adapter are not wired.
- Startup audio rights are unresolved; the original Winamp clip or a cleared substitute is still required.
- Full EEL/HLSL execution is not implemented; `.milk` text is retained but not executed.

## Phase roadmap (one at a time)

1. **Phase 1** — original 2.x skin, MP3 playback, transport, volume, and playlist are implemented; native unlocked-screen interaction audit remains.
2. **Phase 2** — 10-band EQ, preamp, 12 presets, and EQ bypass are wired through the worker protocol.
3. **Phase 3** — Bars, Scope, Wave, and Plasma renderers plus structural `.milk` CLI loading are implemented; full EEL/HLSL execution is not implemented.
4. **Phase 4** — plugin registry and credential-gated Spotify scaffold are implemented; librespot adapter and credentials remain.
5. **Phase 5** — startup sound remains blocked pending rights clearance for the original Winamp clip or a cleared substitute.
6. **Phase 6** — wrapped macOS `.app` packaging and custom icon are implemented; the bundled executable is universal arm64/x86_64 with ad-hoc signing.

Mood: nostalgic, tactile, brushed-metal 1997 desktop appliance — green phosphor, blue selection, zero modern glassmorphism.
References: `/Volumes/1TBSSDClawd/workspaces/loca/winamp-ref/winamp-screenshots/` and `/Volumes/1TBSSDClawd/workspaces/loca/bloodify-ref`.
