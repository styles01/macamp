# MacAMP

Original Winamp 2.x interface, native macOS, written in Blood (toolchain `0.0.25`). Brushed-metal chrome, black LCD with green phosphor readout, animated green spectrum bars, beveled transport buttons, blue-selected playlist.

## Visual authority

`BRIEF.md` v4.2 and `references/visual-manifest.md` are the authoritative visual brief and geometry source. All visual geometry is **logical px, not pt**. The previous coordinate table is superseded; do not use it for implementation. Track A is Classic Fidelity; Track B is a separate Concept Skin and must remain separate.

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

Current packaging: `packaging/MacAMP.app` is a verified wrapped macOS app with a custom icon. Rebuild it with `packaging/build_app.sh`. The bundled executable is universal arm64/x86_64 with ad-hoc signing.

`workspace.blood` pins toolchain `0.0.25`. `env.sh` exports `PATH`, `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, and `SDKROOT=$(xcrun --sdk macosx --show-sdk-path)`. `app/package.blood` declares `ui` (`allow_ffi: true`, `allow_callbacks: ["blood_ui_live_relayout_cb"]`), `ui.app`, `ui.desktop`, `sound`, and `svg`.

## Controls & keybindings

Visual rects and reference crops are in `references/visual-manifest.md`; do not duplicate a conflicting geometry table here.

- Space: play/pause
- Left / Right: seek ±5 s
- Up / Down: volume ±5%
- E / L: EQ / playlist toggle
- `?`: help overlay
- `1` / `2` / `3`: Bars / Scope / Wave visual mode (Plasma deferred)
- ADD: native multi-select file picker
- Playlist ADD / REM: add files / remove selected entry
- Cmd+P: absolute-path entry fallback
- Mute: toggle mute
- Volume: drag to set 0.0–1.0; double-click resets 0.7
- Spectrum: click toggles oscilloscope
- Titlebar: drag moves window
- Escape: dismiss overlay only
- Cmd+W / Cmd+Q: close / quit
- Wheel: seek / row scroll
- Delete: remove selected playlist entry
- Double-click playlist row: play

Mute and playlist operations are UI-owned. The `?` Help overlay summarizes these controls.

## Panels

- **EQ** (toggled by `EQ`): EQ ON/bypass + preamp slider (−12..+12 dB); 10 vertical sliders. Reference visual labels are 60, 170, 310, 600, 1K, 3K, 6K, 12K, 14K, 16K; DSP bands are 31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 Hz, with an explicit mapping required before implementation. PRESET dropdown with Flat, Bass, Less Bass, Vocal, Treble, Loud, Rock, Electronic, Acoustic, Classical, Podcast, Night.
- **Playlist** (toggled by `PL`): alternate panel with list, scrollbar, and playlist ADD/REM. Wheel scroll, double-click plays, Delete removes.
- **Path entry** (Cmd+P fallback): modal absolute-path input with Open and Cancel; Enter or Open loads, Escape or Cancel dismisses.

EQ mapping (proposed for James approval): `Band(0)` visual 60 → DSP 31.25; `Band(1)` visual 170 → DSP 62.5; `Band(2)` visual 310 → DSP 125; `Band(3)` visual 600 → DSP 250; `Band(4)` visual 1K → DSP 500; `Band(5)` visual 3K → DSP 1000; `Band(6)` visual 6K → DSP 2000; `Band(7)` visual 12K → DSP 4000; `Band(8)` visual 14K → DSP 8000; `Band(9)` visual 16K → DSP 16000. This is index-based, not frequency-equivalent.

## Worker protocol & Blood wiring (target contract)

`Order`: `Load(path)`, `Play`, `Pause`, `Stop`, `Seek(ms)`, `Volume(v)`, `Band(ix, db)`, `Preamp(db)`, `Preset(ix)`, `EqEnabled(on)`, `Quit`.

`Told`: `Position {ms, rate, kbps}`, `Channels {channels}`, `Duration {ms}`, `State {playing}`, `Levels {levels}`, `Wave {wave}`, `Ended`, `Error {msg}`, `Track {uri, title}`, `Volume {v}`.

The current implementation uses unbounded channels; the target contract is bounded channels with capacity 64 orders and 256 told messages, backpressure when full, and shutdown closes and drains both channels. That target must be implemented and documented before production coding; do not claim the current channels are bounded. `fork { macamp.play_on(...) }` runs inside `scope { ... }`; `std.tasks.PoolTasks` is provided in root `main` alongside `sound.Mac` and `ui.WindowHost`.

Channel ownership: `Order` may have multiple producers (integration owner and plugin registry); the audio worker is the sole producer of `Told`; `app/on.blood` is the sole consumer/drain. A full channel applies blocking backpressure and never silently drops audio state. Shutdown ordering: stop new `Order` sends, close the order channel, drain pending `Told`, close the told channel, then join the worker.

## Audio & plugins

Blood-side decoding borrowed from `awesamarth/bloodify` `sound` package (MIT), using macOS AudioToolbox FFI for local MP3/AAC/FLAC/WAV; `sound.Eq` DSP in the same worker; `sound.Speaker` output. No `afplay` subprocess.

Input: CLI file args + M3U/PLS parsing (`#EXTINF`, relative paths, UTF-8, CRLF) + native multi-select file picker (ADD) + Cmd+P in-app path-entry fallback. A CLI `.milk` path loads the structural preset parser and visual settings; EEL/HLSL text is retained but not executed. Finder drag-drop is **not** in Phase 1 (no `ui.app` drop API in Blood 0.0.25); revisit via an explicit FFI drop host in a later phase.

Plugin contract: use the exact `macamp.plugins.Order` and `macamp.plugins.Told` variants in `plugins/protocol.blood`: `Order` = `Load`, `Play`, `Pause`, `Stop`, `Seek`, `Volume`, `Band`, `Quit`; `Told` = `Position`, `State`, `Levels`, `Error`, `Track`, `Volume`. `Position`, `State`, `Levels`, and `Error` map directly to the same `macamp.Told` payloads. `Track {uri, title}` maps to `macamp.Told.Track {uri, title}`; `Volume {v}` maps to `macamp.Told.Volume {v}`. Plugin `Order` variants map directly to `macamp.Order` where present; unsupported variants return `Error`. `plugins/registry.blood` performs these mappings. The Spotify adapter is an offline, credential-gated scaffold; no librespot connection or playback is claimed until James supplies credentials and the adapter is wired.

## Remaining blockers

- Native interaction testing is blocked by the locked screen; native picker interaction remains unverified.
- Spotify credentials and the librespot adapter are not wired.
- Startup audio rights are unresolved; the original Winamp clip or a cleared substitute is still required.
- Full EEL/HLSL execution is not implemented; `.milk` text is retained but not executed.

## Phase roadmap (target, one at a time)

1. **Phase 1** — Classic Fidelity skin + MP3 playback + transport + volume + playlist; no animated visuals until Phase 3, no startup sound, no Spotify, no `.app`.
2. **Phase 2** — 10-band EQ, preamp, presets, and EQ bypass.
3. **Phase 3** — Bars, Scope, and Wave renderers plus structural `.milk` CLI loading; Plasma is deferred and full EEL/HLSL execution remains separate.
4. **Phase 4** — plugin registry and credential-gated Spotify adapter.
5. **Phase 5** — startup sound after rights clearance.
6. **Phase 6** — wrapped macOS `.app` packaging and custom icon.

Existing implementation status is historical and does not authorize new production edits; BRIEF.md v4.2 gates govern any new work.

Mood: nostalgic, tactile, brushed-metal 1997 desktop appliance — green phosphor, blue selection, zero modern glassmorphism.

References: `references/visual-manifest.md`; `/Volumes/1TBSSDClawd/workspaces/loca/winamp-ref/winamp-screenshots/`; `/Volumes/1TBSSDClawd/workspaces/loca/bloodify-ref`.
