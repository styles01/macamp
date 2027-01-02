<div align="center">

<img src="assets/icon/macamp-icon-1024.png" width="96" alt="MacAMP icon">

# MacAMP

[![Release](https://img.shields.io/badge/release-v0.1%20preview-0078D7?style=for-the-badge&logo=github&logoColor=white)](https://github.com/styles01/macamp/releases/tag/v0.1)
[![macOS](https://img.shields.io/badge/macOS-15.0%2B%20Sequoia-000000?style=for-the-badge&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Universal](https://img.shields.io/badge/universal-arm64%20%2B%20x86__64-555555?style=for-the-badge&logo=apple&logoColor=white)](#requirements)
[![Blood](https://img.shields.io/badge/Blood-0.0.25-9B1B30?style=for-the-badge)](https://blood-lang.org)
[![Tests](https://img.shields.io/badge/tests-109%20passing-2EA043?style=for-the-badge)](#tests-and-development)
[![Audio](https://img.shields.io/badge/audio-macOS%20AudioToolbox-FF9500?style=for-the-badge&logo=apple&logoColor=black)](#features)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue?style=for-the-badge)](LICENSE)

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-support-yellow?style=for-the-badge&logo=buy-me-a-coffee&logoColor=white)](https://buymeacoffee.com/aitamedia)
[![Follow on X](https://img.shields.io/badge/Follow%20%40jaita%20on%20X-000000?style=for-the-badge&logo=x&logoColor=white)](https://x.com/jaita)

</div>

> Winamp 2.x for macOS: the classic brushed-metal player in vector chrome, written in [Blood](https://blood-lang.org).

MacAMP is the familiar Winamp desktop player rebuilt natively for macOS: the main player with its black LCD
and green 7-segment clock, the 10-band equalizer and the compact playlist, with the same bevelled buttons,
lamp indicators, spectrum bars, oscilloscope, hotkeys and dark metallic feel. Vector geometry and procedural
canvases replace bitmap skin sprites, so the chrome and glyphs stay crisp when scaled.

**Download:** [MacAMP v0.1 pre-release](https://github.com/styles01/macamp/releases/tag/v0.1)
(universal `.app` zip for Apple Silicon and Intel, **macOS 15.0 Sequoia** or later, with SHA-256 checksum).

<div align="center">

[Release status](#release-status) · [Installation](#installation) · [Features](#features) · [Screenshots](#screenshots) · [Visualization](#visualization) · [Controls](#controls) · [Building](#build-and-run) · [Roadmap](#roadmap) · [Known limitations](#known-limitations)

</div>

> [!IMPORTANT]
> **`v0.1.1` is a pre-release** for macOS **15.0 (Sequoia) or later**. The `.app` is ad-hoc signed and not Apple-notarized, so follow the [Installation](#installation) steps for first launch. `Cmd+Q` quits; `Cmd+W` closes the focused panel (quits from Main). See [Known limitations](#known-limitations) before reporting issues.

<p align="center"><img src="docs/screenshots/hero.png" width="820" alt="MacAMP main window with spectrum bars, 10-band equalizer and playlist docked together"></p>

---

## Release status

- **Published:** `v0.1.1` pre-release on [GitHub Releases](https://github.com/styles01/macamp/releases) — universal `.app` zip (`arm64` + `x86_64`) and SHA-256 checksum file (`v0.1` remains available as the initial preview).
- **Platform:** macOS 15.0 (Sequoia) or later on Apple Silicon and Intel; ad-hoc signed (`codesign --verify --deep --strict` passes).
- **Tested:** **180/180** `blood test` tests passing, also **180/180 executed under AddressSanitizer** (`--asan`, 0 sanitizer errors). Real macOS LaunchServices `open -a` cold-start and warm file-open verified on the live app (see [`docs/reviews/hardening-0.1.1.md`](docs/reviews/hardening-0.1.1.md)).
- **Default visualizer:** classic Spectrum analyzer (`vismode=0`); press `O` or `2` (or click the LCD visualizer) for Oscilloscope.
- **Full audit:** independent feature and code review checked in at [`docs/reviews/full-review-2027-01-01.md`](docs/reviews/full-review-2027-01-01.md).

---

## Installation

MacAMP is not signed with an Apple Developer ID yet, so macOS cannot verify the developer on first launch.

1. **Download and unzip** [MacAMP-0.1-macOS-universal.zip](https://github.com/styles01/macamp/releases/download/v0.1/MacAMP-0.1-macOS-universal.zip)
   from the [v0.1 release](https://github.com/styles01/macamp/releases/tag/v0.1) (or download via your browser).
2. **Verify the checksum (optional but recommended):** download
   [MacAMP-0.1-macOS-universal.zip.sha256](https://github.com/styles01/macamp/releases/download/v0.1/MacAMP-0.1-macOS-universal.zip.sha256)
   into the same folder and run:

   ```sh
   shasum -a 256 -c MacAMP-0.1-macOS-universal.zip.sha256
   ```

3. **Move to Applications:** unzip (`ditto -x -k` or Archive Utility) and move **MacAMP.app** into
   `/Applications` (or `~/Applications`). Running from `/Applications` avoids macOS translocating the app
   from a read-only location.
4. **Open the app and approve it in macOS Security settings:**
   - Launch MacAMP. When macOS reports it cannot verify the developer, open
     **System Settings ▸ Privacy & Security** and click **Open Anyway** under the Security section
     (you may need to confirm with Touch ID or your password), **or** use **Right-click → Open**.
   - Alternatively, remove the quarantine flag in Terminal after verifying the checksum:

     ```sh
     xattr -dr com.apple.quarantine /Applications/MacAMP.app
     ```

There is **no DMG, Homebrew cask/tap or code-signed installer** in v0.1 — distribution is the `.zip` bundle
above, or a local build from source (locally built copies have no download quarantine) via [Build and run](#build-and-run).

If `github.com/styles01/macamp` is still private when you read this, release downloads require access to the
repository; anyone without access can build locally from source.

---

## Features

- **Main player, Equalizer and Playlist windows** as native macOS borderless panels: custom frameless titlebars,
  drag to move (`Option + Arrow keys` nudges by 10 px and applies to real native windows), a titlebar menu on Main
  (Windowshade, Double Size, Dock, Add/Open/Save, Load `.milk`, Path Entry, Help), Finder drag-and-drop, Windowshade (`Ctrl+W` or titlebar shade button), Double Size
  (`Cmd+D` / `Ctrl+D`) and scale from 100% to 250% (`Cmd+=` / `Cmd+-`).
- **Pixel-measured Winamp chrome, vector-drawn:** flat `#BDCED6` button faces with exact 1 px highlight/shadow/border
  bands, recessed lamp wells, crisp three-point transport triangles, bold labels centred to reference ink positions,
  and green on-state LEDs in neon `#00FF00` (unlit lamps in olive `#105A00`).
- **Playback formats through macOS AudioToolbox:** MP3, AAC, M4A/M4B (ALAC and AAC), FLAC, WAV, AIFF (`aif`, `aiff`,
  `aifc`) and CAF, mixed down to 44.1 kHz stereo `f32` in a dedicated background audio thread. No `afplay` subprocess.
- **Transport and playback controls:** Play, Pause, Stop, Previous / Next with wrap, seek bar (`←`/`→` jumps ±5 s),
  volume (`↑`/`↓`), mute (`M`), elapsed/remaining time toggle (`T`) and Eject (opens the native Open audio files
  dialog, as Winamp's Eject did on disk players).
- **10-band graphic equalizer:** biquad bell filters tuned to the printed classic band centers (`60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000 Hz`) with click-free gain glides and a limiter behind them, real summed-biquad response curve drawn through slider travel, preamp control, 12 presets (`Flat` … `Night`), DSP bypass (`ON`) and Auto lamp behavior. Preamp, all 10 band gains, active preset and EQ DSP on/off persist across launches and are pushed to the audio worker on boot.
- **Classic spectrum analyzer:** 19 bars (3 px wide on a 4 px pitch) coloured from base-2.91 `VISCOLOR` palette
  entries 16 down to 2, grey `#969696` peak caps that hang and gravity-fall, instant attack with smooth falloff, and
  1024-point Hann-windowed FFT with narrow-band bin bridging so low bands never leave a dead gap.
- **Oscilloscope and visual modes:** triggered PCM waveform across 75 samples using Winamp's `VISCOLOR` phosphor palette curve (`|v/2 - 4| + 18` over entries 18–22). Line, Solid and Dots styles (`Shift+O`). Keys `1`–`4` select Spectrum (`Bars`), Oscilloscope (`Scope`), audio-reactive `Wave` and audio-reactive `Plasma` from Main, EQ or Playlist. `.milk` presets can be loaded from `MISC` (`LOAD MILK`) and parsed for INI-style settings (wave color, dots/thickness; EEL/HLSL scripts are not executed — see Known limitations).
- **Playlist:** multi-select file picker (`ADD`), remove selected (`Delete`, `Backspace` or `REM`), click / Shift-range /
  `Cmd+A` select all / `Cmd+I` invert selection (`SEL` button selects all), `LIST OPTS` menu (`SORT` / `RANDOMIZE` / `REVERSE` / `CLEAR`) and separate `MISC` menu (`SAVE LIST` and `LOAD MILK`), classic `PLEDIT` row colors (`#00FF00` normal, `#FFFFFF` current track, `#0000C6` blue selection bars), double-click a row to play, mini transport row, selected/total time box, and proportional scrollbar thumb + wheel scrolling. Sorting, reversing and randomizing keep tracks, durations, labels and selections aligned.
- **Playlist files:** import `.m3u`, `.m3u8` and `.pls` (using `#EXTINF` titles and PLS `Title`/`Length` fields, with chunked MP3/M4A/FLAC tag label reading); export `.m3u` or `.pls` (choose extension in the native Save dialog or `SAVE LIST`). Track durations read from decoded frame counts. Non-local stream URLs in playlists are skipped (no internet radio).
- **Finder, “Open With” and `open -a`:** `CFBundleDocumentTypes` registers supported audio formats and playlists. Files opened via `open -a`, Finder double-click or Open With reach the app both on a cold start and when already running, using a modal-alert-free document-open bridge and bookmark resolution.
- **Command-line launching:** pass audio files, playlists, `--eq` and `--pl` flags directly to
  `MacAMP.app/Contents/MacOS/MacAMP` (see [Build and run](#build-and-run)).
- **Not included in v0.1:** internet radio streaming, audio CD playback/ripping, `.wsz` classic bitmap skins, AirPlay
  routing controls, Ogg Vorbis/Opus/MIDI decoding (only what AudioToolbox opens natively), MilkDrop/projectM/AVS engines,
  and wired plug-in playback. See [Roadmap](#roadmap) and [Known limitations](#known-limitations).

---

## Screenshots

Skins and bevels are only the outer shell — MacAMP also measures alignment and state indicators against the
canonical Winamp 2.91 reference and runs spectrum bars and oscilloscope traces from live decoded PCM and FFT data.

### Visualizer: spectrum and oscilloscope

| Classic spectrum analyzer (default) | Oscilloscope (`O` or `2`) |
| --- | --- |
| ![MacAMP main window with 19-bar classic spectrum analyzer and grey peaks](docs/screenshots/main-spectrum.png) | ![MacAMP main window with phosphor oscilloscope waveform](docs/screenshots/main-oscilloscope.png) |

The LCD keeps the 7-segment phosphor clock, blue axes and dot grid, `kbps` and `kHz` readouts and `MONO`/`STEREO`
indicators. Clicking the visualizer area cycles **Spectrum → Oscilloscope → Off**.

### Equalizer and playlist

| 10-band Equalizer with response preview and presets | Playlist with selection, durations and mini transport |
| --- | --- |
| ![MacAMP 10-band equalizer window with sliders and curve](docs/screenshots/equalizer.png) | ![MacAMP playlist window with tracks and mini transport](docs/screenshots/playlist.png) |

EQ and PL toggle from the main window (`E` / `L` or their main-window lamp buttons). Closing either window with its
titlebar `X` button or toggling it off keeps the main window running; `Cmd+Q` saves settings and quits.

---

## Visualization

MacAMP has two visualization layers: the classic in-window Blood spectrum/oscilloscope analyzer below, and a **native Metal MilkDrop-style GPU visualizer** in its own separate, resizable, fullscreenable window (`VISUALIZER` menu item or `Alt+V`).

### Spectrum analyzer (`1` or `O`)

- **Geometry:** 19 bars of 3 px width on a 4 px pitch across a 76×16 logical field (`x = 0, 4, …, 72` local), bottom
  row sitting 2 px above the blue horizontal axis, up to 15 rows tall.
- **Colours:** exact base-2.91 `VISCOLOR.TXT` palette entries — bottom dark green `(41, 148, 0)` up through lime
  `(148, 222, 33)` to orange-red `(239, 49, 16)` at full height, grey `(150, 150, 150)` peak caps, and dot-grid
  background colour `(24, 33, 41)`.
- **Motion and DSP:** instant attack on rising FFT magnitudes, smooth falloff (~22–30 px/s), peak hang (~110 ms)
  followed by accelerating gravity drop. A 1024-point Hann-windowed radix-2 FFT computes 20 log-spaced bands
  (40 Hz–16 kHz) mapped onto the 19 bars. Narrow low-frequency bands narrower than the FFT bin spacing bridge their
  two bracketing FFT bins so the second bar from the left never sits dead.
- **Controls:** BOLT toggles Spectrum ↔ Oscilloscope; clicking the LCD cycles Spectrum → Oscilloscope → Off; `1` forces
  Spectrum; `2` forces Oscilloscope. The chosen mode is saved as `vismode` in `config.txt` and restored on launch.

### Oscilloscope (`2` or `O`)

- **Waveform:** rising zero-crossing-triggered stereo-averaged PCM (`scope_waveform`) sampled to 75 points across
  the analyzer field; display gain ×30 fills the field on normal music, and traces settle smoothly to the centre line
  when paused or stopped.
- **Phosphor palette:** per-sample colour index `|v/2 - 4| + 18` across palette entries 18–22 (`#FFFFFF`, `#D6D6DE`,
  `#B5BDBD`, `#A0AAAF`, `#949CA5`) — white glow around zero crossings and soft silver near waveform peaks, matching
  Winamp's original oscilloscope curve.
- **Three styles:** Line (`oscstyle=1`, connected waveform polyline — default), Solid (`oscstyle=2`, vertical stems
  from centre) and Dots (`oscstyle=0`, crisp 1×1 pixel squares). Because `Shift+O` is affected by a macOS keybinding
  issue in v0.1, select Dots or Solid by setting `oscstyle=0` or `oscstyle=2` with `vismode=1` in `config.txt` before
  launching.

### Separate Metal visualization window (`Alt+V` or menu → `VISUALIZER`)

- **Own native window:** opens as a standard titled macOS window (default 640×480 pt, minimum 320×240 pt) that you can
  resize by its corners or take fullscreen. It renders native Metal shaders from `visgpu` with ping-pong feedback
  buffers, blur passes, wave overlays, CPU EEL per-frame scripting and audio-driven attack ratios.
- **Controls (when the Visualization window is focused):** `Space` / `N` / `→` next preset, `P` / `←` previous,
  `R` random, `L` rescan preset library, `F` / `Enter` / **double-click** fullscreen, `Esc` exit fullscreen without
  closing the window, `Alt+V` close the visualization window. Open/closed state and preset index persist in `config.txt`.
- **Converted MilkDrop presets stay local — convert your own:** MacAMP does **not** distribute Winamp factory `.milk`
  presets or converted copies. If you have a MilkDrop preset library locally, run the bundled converter on it and
  import hundreds of presets locally:
  ```bash
  python3 tools/import_milkdrop.py "/path/to/your/milk/presets"
  ```
  Or double-click `tools/import-milkdrop.command` (also inside `MacAMP.app/Contents/Resources/tools/milkdrop/` for app-only users).
  Full recipe, flags and licensing notes: **[docs/milkdrop-import.md](docs/milkdrop-import.md)**.
- Six original, redistributable presets written for MacAMP ship in `assets/presets/` inside the `.app` bundle so the
  visualization window works out of the box without any external files.

### Experimental / prototype LCD modes

Keys `3` (Wave) and `4` (Plasma) are LCD canvas modes; prefer Spectrum (`1`) or Oscilloscope (`2`) for the classic
in-window analyzer. For full MilkDrop shader visuals, open the separate Visualization window with `Alt+V` and use
`import_milkdrop.py` to convert your local `.milk` presets into native Metal presets.

---

## What's new

### 0.1.1 (reliability hardening and vector polish)

- **Playback worker and audio hardening:** fast AAC seeking via `ExtAudioFileSeek` (no start-of-file redecode storms on scrub), coalesced worker order queue (Quit/Stop never starve behind seeks), graceful EOF speaker-ring drain with generation-tagged `Ended`, bounded telemetry channel that drops non-critical updates instead of growing without limit, real smoothed balance pan DSP, `Eq.settle` on load/seek/stop and output-unplug detection.
- **Playlist and reducer correctness:** generation-guarded state/EOF/error handling, finite error auto-skip on bad files, Pause resumes on second press, `Play`/`Enter` on an already-playing track does not restart it, selection survives advance, five parallel playlist arrays permute together, separate `MISC` vs `LIST OPTS` menus, native-only playlist save (`MISC → SAVE LIST`) with `.m3u`/`.pls` output, atomic config saves with exponential-backoff autosave and full EQ persistence.
- **Vector chrome and controls:** symmetric pure-fill beveled transport glyphs (true triangles, equal pause bars, centered stop square and eject icon), 2×2 square clock colon dots, REPEAT solid loop arrows, true biquad EQ response curve aligned to band centers and ticks, classic `PLEDIT` playlist colors, proportional metallic scrollbar thumb, bevel mini transport buttons, clean gold titlebar lightning icon (non-reference starburst bolt removed), real bevel chrome on Main and EQ Windowshade, 6 pt bold labels.
- **Hotkeys, scaling and menus:** host `Cmd+W`/`Cmd+O`/`Cmd+S` menu shortcut interception fixed after menu creation without deleting menu bar items; hotkeys suppressed behind open popup menus; `Shift+O`, backtick `` ` ``, `` `Shift+?` `` and `Ctrl+W` bindings active across windows; modal `Cmd+W` dismisses modals; opening modals unshades Main; EQ slider drag math scales with view scale and wheel on volume adjusts volume.
- **Finder / `open -a` cold and warm open:** custom `NSApplicationDelegate` `application:openFiles:`/`openFile:`/`openURLs:` bridge installed before launch, Carbon bookmark (`'bmrk'`) decoding, modal-alert-free `NSDocumentController` interceptors and post-`Boot` FIFO draining — cold-start 2-file `open -a`, warm +1 file and plain no-`--args` cold-start open all verified on macOS.
- **Packaging:** clean bundle rebuild, `CFBundleDocumentTypes`, `LSMinimumSystemVersion` `15.0`, version `0.1.1` (`2`), clean temporary `iconutil` build. Test suite expanded from 109 to **173** tests (ASan-clean).

### 0.1 (initial public-preview build)

- **First packaged `.app` release:** universal `arm64` + `x86_64` bundle with custom app icon, ad-hoc signature and clean
  contents (only runtime vector SVGs, icon and launcher).
- **Classic spectrum and oscilloscope remaster:** `draw_sa.cpp`-style 19 bars with `VISCOLOR` ramp and gravity peaks;
  triggered phosphor oscilloscope (Line, Solid, Dots); fixed visualizer pipeline that previously read an unfed level
  array; fixed the permanently zero second bar from the left caused by an empty FFT bin interval.
- **WAV readout and duration accuracy:** native-rate WAV durations computed on the 44.1 kHz frame base instead of the
  source sample rate (no longer doubled on 22.05 kHz WAVs), and PCM WAV kbps derived from `rate × channels × bit depth`
  so uncompressed WAVs show real bitrate (e.g. `1411 kbps` stereo 44.1 kHz) instead of `---` or stale MP3 values.
- **Pixel-calibrated button chrome:** exact flat Winamp bevel bands and recessed lamp sockets on SHUFFLE, REPEAT, EQ, PL
  and EQ `ON`/`AUTO`; thin original loop icon; bold labels aligned within ≤0.19 px of canonical ink centres.
- **LED green audit:** unified neon `#00FF00` on-state LEDs across all buttons and toggles, olive-green `#105A00` off-state
  (replacing a teal-tinted LCD lamp off colour), original `#00E200`-style phosphor displays and `(0, 226, 0)` playlist clock.
- **Safety and layout fixes since review:** Jump-to-Time `u64` overflow crash fixed and regression-tested (input bounded
  to 99:59:59); `LSMinimumSystemVersion` set to `15.0` to match the Blood `0.0.25` deployment target.

Full changelog: [CHANGELOG.md](CHANGELOG.md). Review history: [`docs/reviews/full-review-2027-01-01.md`](docs/reviews/full-review-2027-01-01.md).

---

## Roadmap

Planned for upcoming `0.x` releases, in no fixed order (driven by the open items in the independent review):

- Fix the remaining P0 seek storm: coalesce seek orders during drag, service orders between decode blocks, and replace
  AAC full-prefix re-decode with bounded packet-boundary seeking.
- Apply EQ DSP bypass and persist preamp/band positions on launch; clarify EQ `AUTO` behaviour and DSP lamp semantics;
  reconcile printed EQ labels with DSP filter centre frequencies.
- Real stereo balance panning and a visible mute indicator on the volume slider.
- Fix macOS host keybinding decoding (`Cmd+W`, `Shift+O`) and normalize shortcuts across all three windows; fix EQ
  slider and thumb mapping at Double Size / >100% scale and docking offsets on non-2× displays.
- Bound and coalesce telemetry channels (`told`) so native file dialogs or a locked screen never grow memory or freeze
  the UI on resume; drain the speaker ring properly at end-of-track and skip unreadable files automatically.
- Use the existing chunked `sound` tag reader for playlist labels off the main thread instead of reading whole MP3s;
  add reducer/config/worker integration tests and clean up legacy dead UI code.

Not currently planned: Winamp 3/5 "Modern" skins, a Linux or Windows port, or redistributing converted Winamp factory presets (use the local converter recipe above).
Other features depend on maintainer priorities and explicit opt-in.

---

## Controls

Transport and window shortcuts are bound on **Main, EQ and Playlist** unless noted (open popup menus suppress panel hotkeys until closed with `Esc`). Clicking/dragging buttons and sliders always works on whichever window you are using.

| Input (Main window focused unless noted) | Action |
| --- | --- |
| `Space` | Play / Pause toggle |
| `Z` / `X` / `C` / `V` / `B` | Previous / Play / Pause / Stop / Next |
| `←` / `→` | Seek −5 s / +5 s |
| `↑` / `↓` | Volume up / down |
| `R` | Cycle repeat (repeat all / repeat one / off) |
| `S` | Toggle shuffle |
| `M` | Mute toggle |
| `T` | Toggle elapsed / remaining time on LCD |
| `E` | Toggle Equalizer window |
| `Alt+V` or menu → `VISUALIZER` | Open / close the separate native Metal Visualization window (when focused inside it: `Space`/`N` next preset, `P` prev, `R` random, `L` rescan, `F`/`Enter`/double-click fullscreen, `Esc` exit fullscreen) |
| `L` | Toggle Playlist window |
| `D` | Open (if needed) and dock EQ and Playlist flush against the main window |
| `Cmd+D` (or `Ctrl+D`) | Toggle Double Size |
| `Cmd+=` / `Cmd+-` | Increase / decrease window scale (100%–250%) |
| `` ` `` or `Ctrl+W` or titlebar shade button | Windowshade this window (compact titlebar-only view) |
| `Cmd+W` | Close focused EQ/Playlist window (from Main: save settings and quit) |
| `O` or clicking the LCD visualizer area | Cycle Spectrum → Oscilloscope → Off |
| `Shift+O` | Cycle Oscilloscope style (Dots / Line / Solid) |
| `1` / `2` / `3` / `4` | Select Spectrum (`Bars`) / Oscilloscope (`Scope`) / `Wave` / `Plasma` directly |
| `Shift+?` | Toggle Help overlay |
| `J` | Jump-to-File modal (Main, EQ or Playlist focused) |
| `Ctrl+J` or `Cmd+J` | Jump-to-Time modal (Main, EQ or Playlist focused) |
| `Cmd+O` or `Ctrl+O` | Open audio files (`.mp3`, `.m4a`, `.flac`, `.wav`…) and/or `.m3u`/`.pls` playlists (multi-select) |
| `Cmd+S` or `Ctrl+S` (or `MISC → SAVE LIST`) | Save playlist as `.m3u` or `.pls` (choose extension in Save dialog) |
| `Cmd+P` | Path-entry modal (absolute path; replaces playlist) |
| `Cmd+A` | Select all playlist entries |
| `Cmd+I` (on Main) | Invert playlist selection |
| `Delete` / `Backspace` / `Cmd+Delete` | Remove selected playlist entries |
| `Cmd+Q` | Quit (saves settings) |
| `Option + Arrow keys` | Nudge main window position by 10 px |
| `Option + Up` / `Option + Down` (Playlist) | Move selected tracks up / down one position |
| `Esc` | Dismiss open menu/modal overlay |
| Double-click playlist row | Play that track |
| Scroll wheel over playlist / scrollbar arrow click | Scroll playlist rows (arrows scroll 1 row, wheel 1 row, PageUp/Down page) |
| Scroll wheel over volume slider | Volume up / down (double-click slider resets volume) |

Native dialogs (opened from Playlist `ADD`, `MISC` menu save, Eject, or playlist open shortcuts) support standard macOS Cancel. Multi-select is enabled in the Add audio files picker.

---

## Configuration

Settings (plus `.milk` visual parameters such as `gamma`, `decay`, `wave_*` and `bars_*` fields under `vis_*` keys) are stored as `key=value` lines in `~/Library/Application Support/MacAMP/config.txt` and saved atomically (temporary file + rename) on normal Quit, window Close and debounced autosave after state changes.

| Key | Meaning | Values |
| --- | --- | --- |
| `volume` | Playback volume | `0`–`100` |
| `balance` | Balance slider position (real stereo pan DSP, smoothed) | `0`–`100` |
| `eq` | EQ window visible | `0` or `1` |
| `eqdsp` | EQ DSP enabled flag (applied to audio worker on boot) | `0` or `1` |
| `eqauto` | EQ Auto lamp state | `0` or `1` (default `1`) |
| `plwin` | Playlist window visible | `0` or `1` |
| `shuffle` | Shuffle enabled | `0` or `1` |
| `repeat` | Repeat enabled | `0` or `1` |
| `repeat_one` | Repeat one enabled | `0` or `1` |
| `double` | Double Size window mode | `0` or `1` |
| `scale` | Window scale percentage | `100`–`250` |
| `vismode` | Visualizer mode | `0` Spectrum, `1` Oscilloscope, `2` Off, `3` Wave, `4` Plasma |
| `oscstyle` | Oscilloscope style | `0` Dots, `1` Line, `2` Solid |
| `preamp` | EQ preamp in hundredths of dB | `-1200`–`1200` (−12.00 to +12.00 dB) |
| `eq0` … `eq9` | Ten band gains in hundredths of dB | `-1200`–`1200` |
| `preset` | Selected EQ preset index | `0`–`11`, `255` for custom |

---

## Requirements

- **macOS 15.0 (Sequoia) or later** on Apple Silicon or Intel. The bundle build produces a universal `arm64` + `x86_64` executable (Blood `0.0.25` binaries carry a macOS 15.0 deployment target).
- **Xcode** installed at `/Applications/Xcode.app` (for the C/Objective-C compiler and `AudioToolbox`, `CoreAudio`, `CoreFoundation` and `Foundation` frameworks). If you use Command Line Tools only, adjust `DEVELOPER_DIR` and `SDKROOT` in `env.sh`.
- **Blood toolchain `0.0.25`** installed in `~/.blood` (so `~/.blood/bin/blood` exists). See [blood-lang.org](https://blood-lang.org) or the [anomalyco/blood](https://github.com/anomalyco/blood) repository for the installer:
  ```sh
  curl -fsSL https://blood-lang.org/install.sh | sh
  ```
  All `ui`, `ui.app`, `ui.desktop` and `svg` dependencies ship with the Blood toolchain; `sound` and `plugins` are workspace members inside this repository.
- **`ffmpeg`** on your `PATH` if you want to run `blood test` (the `sound` tests use `ffmpeg` to synthesize audio fixtures — e.g. `brew install ffmpeg`).

---

## Build and run

```sh
git clone https://github.com/styles01/macamp.git
cd macamp

# Exports ~/.blood/bin on PATH, DEVELOPER_DIR and SDKROOT
source env.sh

# Builds universal arm64/x86_64 binary, bundles vector assets and icon,
# ad-hoc signs and verifies packaging/MacAMP.app
./packaging/build_app.sh

open packaging/MacAMP.app
```

Launch the app binary directly to pass flags or files on the command line (the wrapper script `Contents/MacOS/MacAMP` forwards arguments and sets the working directory to `Contents/Resources` so bundled assets are found):

```sh
# Open specific audio files
./packaging/MacAMP.app/Contents/MacOS/MacAMP ~/Music/track1.mp3 ~/Music/track2.flac

# Open a playlist and also open EQ and playlist windows
./packaging/MacAMP.app/Contents/MacOS/MacAMP --eq --pl ~/Music/mix.m3u

# Load an .m3u, .m3u8 or .pls playlist passed as an argument
./packaging/MacAMP.app/Contents/MacOS/MacAMP ~/Music/mix.m3u
```

Flags and arguments accepted at startup:
- `--eq` — show the Equalizer window at startup.
- `--pl` — show the Playlist window at startup.
- Audio file paths (`mp3`, `m4a`, `m4b`, `aac`, `flac`, `wav`, `wave`, `aif`, `aiff`, `aifc`, `caf`) and `.m3u` / `.m3u8` / `.pls` playlists.
- `.milk` paths — parsed for structural INI-style settings only (no EEL/HLSL execution; see Known limitations).

### Code signing and Gatekeeper note

`packaging/build_app.sh` signs the bundle **ad-hoc** (`codesign --sign -`) with no Apple Developer ID certificate and no notarization. An app you build locally runs directly. If you download or copy a prebuilt bundle to another Mac, Gatekeeper will warn or block it — after verifying where it came from, use **Right-click → Open** the first time, or clear the quarantine attribute on that copy:

```sh
xattr -dr com.apple.quarantine MacAMP.app
```

---

## Tests and development

```sh
source env.sh

blood check app        # Typecheck, ownership and linear-resource check
blood test             # All workspace tests (app + sound + plugins)
blood test --asan      # Optional: same suite under AddressSanitizer
blood lint app         # Lint (currently reports warnings; see below)
```

Current status on `main` (`v0.1.1`):
- `blood test` runs **180 tests** across `app`, `sound` and `plugins` and all pass — both normally and uncached under `blood test --asan` (172 executed, 0 sanitizer errors). `blood check app` and workspace checks pass.
- `blood lint` still reports non-fatal style advisories (intentional audio-thread sleeps in tests, multi-boolean helpers and package-internal exports); silent-catch and unused-local lint categories are clean.
- Manual C/ObjC audio-callback stress checks (device-disconnect simulation and tap lifecycle checks that do not open real audio devices) live in `sound/mac/check.sh`.
- The test suite is strongest on DSP, file decoding/tags, spectrum math, playlist algorithms, headless click routing and linear ownership; reducer (`on`), config round-trip and worker-loop integration tests are still limited (tracked in the review doc below).

Project layout:

- `app/` — MacAMP application state, reducer (`on.blood`), audio worker bridge (`state.blood`), playlist logic (`playlist.blood`), panel views (`panels.blood`, `skin_controls.blood`, `skin_vector.blood`, `skin_main.blood`), classic spectrum/oscilloscope (`classic_vis.blood`, `spectrum.blood`).
- `sound/` — AudioToolbox decoding (`files/`), tag readers, lock-free speaker output (`speaker/`), pure 10-band biquad EQ and limiter (`eq/`), and macOS C/Objective-C FFI (`mac/`).
- `assets/` — vector SVG chrome, app icon and skin assets bundled into `Contents/Resources`.
- `packaging/` — `build_app.sh`, `Info.plist`, icon sources and bundle metadata.
- `plugins/` — standalone plugin manifest/protocol/lifecycle types and a credential-gated Spotify scaffold (not yet wired into the app runtime).
- `references/visual-manifest.md` and `BRIEF.md` — historical design/reference documents; some sections describe earlier milestone targets rather than current shipped behavior.

The initial review is archived at [`docs/reviews/full-review-2027-01-01.md`](docs/reviews/full-review-2027-01-01.md) — its P0/P1 findings (seek storms, unbounded queues, EOF race, balance/mute/EQ persistence, hotkeys, menu split, tag loading, scaling and packaging) are addressed in `v0.1.1`; see **[`docs/reviews/hardening-0.1.1.md`](docs/reviews/hardening-0.1.1.md)** for resolution status and live verification evidence.

---

## Known limitations

Honest list of what still does **not** work or has not been physically verified yet:

**Verification pending on an unlocked screen**
- **Live physical keyboard / pointer re-test on this Mac:** during the `v0.1.1` hardening pass the host Mac's console was **locked** (`IOConsoleLocked=true`), which makes macOS freeze Metal drawable presentation after first reveal and blocks CuaDriver pointer and physical-keyboard delivery. All bindings and click routes are covered by headless `ui.Scene` pick/input tests and 172 automated tests (ASan-clean), and live cold/warm `open -a` plus native window geometry/docking were verified on the real Mac. Physical `Cmd+W` delivery and post-fix window dragging on an unlocked desktop are still queued for a quick interactive check.

**Distribution and platform scope (non-goals / separate scope)**
- **No `.wsz` raster skin support:** chrome is vector SVG/native geometry by design; classic bitmap skins are not loaded.
- **`.milk` presets are INI-settings only:** parsed parameters merge onto current visual settings (partial presets no longer reset unspecified fields) and persist in `config.txt`, but MilkDrop `per_frame` / `warp` / `comp` EEL scripts and HLSL shaders are not executed and classic Spectrum keeps its 19-bar VISCOLOR layout.
- **No internet radio or CD audio:** HTTP/HTTPS URLs in playlists are skipped rather than streamed; no CD audio playback/ripping.
- **No Winamp plugin ABI and plugins not wired into runtime:** `plugins/` has manifest/protocol types and a Spotify credential-gated scaffold, not linked into playback.
- **AudioToolbox formats only:** MP3, AAC/M4A/M4B (AAC & ALAC), FLAC, WAV, AIFF and CAF. Ogg Vorbis/Opus, tracker modules and MIDI are not decoded.
- **Ad-hoc signature, no notarization:** Gatekeeper needs Right-click → Open or `xattr` on quarantined downloads (see Installation).
- **Borderless panels, no native Dock minimize:** use Windowshade to collapse panels. Finder drag-and-drop onto Main/EQ/PL is wired through native AppKit drop handlers (`dnd=3` window registration and pasteboard URL extraction verified); physical Finder drag-drop still needs an unlocked screen to confirm.
- **No Winamp startup sound** (omitted intentionally pending audio-rights clearance).

---

## Credits and acknowledgements

- Inspired by the classic **Winamp 2.x** interface originally created by Nullsoft. This is an unofficial, independent
  tribute project and is not affiliated with or endorsed by Winamp, Nullsoft or Llama Group. Visual geometry and colour
  details were measured against base-2.91 reference sprites and screen captures, plus Nullsoft's published `draw_sa.cpp`
  / `draw.cpp` spectrum and palette code (see [NOTICE](NOTICE)).
- The local audio decoder, speaker output, tag reader and equalizer package (`sound/`) was adapted from the `sound`
  package in **[awesamarth/bloodify](https://github.com/awesamarth/bloodify)** (**MIT** licence), and extended for MacAMP's
  worker protocol and visualizer data path.
- Built with the **[Blood](https://blood-lang.org)** programming language and its native `ui` toolkit.

## License

MacAMP's original code is released under the **[MIT License](LICENSE)**.

**Credit to Winamp and Nullsoft:** Winamp and the original Winamp 2.x interface,
visual design, `VISCOLOR` colour palette and spectrum/oscilloscope algorithms
(`draw_sa.cpp` / `draw.cpp`) are the work of **Nullsoft and Winamp's creators**.
MacAMP is an unofficial, independent tribute and is not affiliated with or endorsed
by Winamp, Nullsoft or Llama Group. “Winamp” remains a trademark of its respective owners.

Scope and third-party notices (see **[NOTICE](NOTICE)** for full text):

- MIT applies to original MacAMP code. It does **not** relicense Winamp/Nullsoft
  trademarks or the original skin archives and `.BMP` reference sprites under
  `references/`, which remain under their original owners' rights and are included
  for measurement/reference only.
- The `sound/` package (decoding, speaker output, EQ and tags) was adapted from
  [awesamarth/bloodify](https://github.com/awesamarth/bloodify) under MIT
  (`Copyright (c) 2026 Awesamarth`); its licence notice is preserved in [NOTICE](NOTICE).

---

<div align="center">

**MacAMP** · [License](LICENSE) · [Releases](https://github.com/styles01/macamp/releases) · [Changelog](CHANGELOG.md) · [Report an issue](https://github.com/styles01/macamp/issues) · [Full review](docs/reviews/full-review-2027-01-01.md) · [Build instructions](#build-and-run)

Unofficial tribute to classic Winamp 2.x. Built with [Blood](https://blood-lang.org).

</div>
