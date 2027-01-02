<div align="center">

<img src="assets/icon/macamp-icon-1024.png" width="96" alt="MacAMP icon">

# MacAMP

[![Release](https://img.shields.io/badge/release-v0.1.1%20preview-0078D7?style=for-the-badge&logo=github&logoColor=white)](https://github.com/styles01/macamp/releases/tag/v0.1.1)
[![macOS](https://img.shields.io/badge/macOS-15.0%2B%20Sequoia-000000?style=for-the-badge&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Universal](https://img.shields.io/badge/universal-arm64%20%2B%20x86__64-555555?style=for-the-badge&logo=apple&logoColor=white)](#requirements)
[![Blood](https://img.shields.io/badge/Blood-0.0.25-9B1B30?style=for-the-badge)](https://blood-lang.org)
[![Tests](https://img.shields.io/badge/tests-201%20passing-2EA043?style=for-the-badge)](#tests-and-development)
[![Audio](https://img.shields.io/badge/audio-macOS%20AudioToolbox-FF9500?style=for-the-badge&logo=apple&logoColor=black)](#features)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue?style=for-the-badge)](LICENSE)

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-support-yellow?style=for-the-badge&logo=buy-me-a-coffee&logoColor=white)](https://buymeacoffee.com/aitamedia)
[![Follow on X](https://img.shields.io/badge/Follow%20%40jaita%20on%20X-000000?style=for-the-badge&logo=x&logoColor=white)](https://x.com/jaita)

</div>

> Winamp 2.x for macOS: classic brushed-metal vector chrome, 10-band EQ and playlist — plus a native Metal MilkDrop GPU visualizer in its own window, written in [Blood](https://blood-lang.org).

MacAMP is the familiar Winamp desktop player rebuilt natively for macOS: the main player with its black LCD
and green 7-segment clock, the 10-band equalizer and the compact playlist, with the same bevelled buttons,
lamp indicators, spectrum bars, oscilloscope, hotkeys and dark metallic feel. Vector geometry and procedural
canvases replace bitmap skin sprites, so the chrome and glyphs stay crisp when scaled.

**Download (base player):** [MacAMP v0.1.1 pre-release](https://github.com/styles01/macamp/releases/tag/v0.1.1)
(universal `.app` zip for Apple Silicon and Intel, **macOS 15.0 Sequoia** or later, with SHA-256 checksum).
**For the MilkDrop GPU visualizer and batch preset converter:** build from `main` (see [Build and run](#build-and-run)) — `v0.1` and `v0.1.1` prebuilt zips predate the MilkDrop engine.

<div align="center">

[Release status](#release-status) · [Installation](#installation) · [Features](#features) · [Screenshots](#screenshots) · [Visualization](#visualization) · [Porting MilkDrop presets](#porting-your-milkdrop-library-550-presets-at-once) · [Controls](#controls) · [Build and run](#build-and-run) · [Known limitations](#known-limitations)

</div>

> [!IMPORTANT]
> **`v0.1.1` is a pre-release** for macOS **15.0 (Sequoia) or later** (`MacAMP.app` is ad-hoc signed, not Apple-notarized — follow [Installation](#installation) on first launch). `Cmd+Q` quits; `Cmd+W` closes the focused panel (quits from Main). **`main` is public and open for everyone**, and includes the new native Metal MilkDrop visualizer (`Alt+V`) that post-dates the `v0.1.1` zip.

<p align="center"><img src="docs/screenshots/hero.png" width="820" alt="MacAMP main window with spectrum bars, 10-band equalizer and playlist docked together"></p>

---

## Release status

- **Repository visibility:** **public** — clone, download releases and open issues without special repository access.
- **Latest tagged release:** `v0.1.1` pre-release on [GitHub Releases](https://github.com/styles01/macamp/releases) — universal `arm64` + `x86_64` `.app` zip and SHA-256 checksum file (`v0.1` remains available as the initial preview). Both `v0.1` and `v0.1.1` predate the separate MilkDrop GPU window.
- **`main` (current development):** adds the native Metal MilkDrop visualizer (`visgpu`), local MilkDrop preset converter + batch CLI/double-click wrapper, in-window preset browser, crossfades, stereo audio analysis, and Main-window clutterbar/visual fixes. See [`CHANGELOG.md`](CHANGELOG.md) and [What's new](#whats-new).
- **Platform:** macOS 15.0 (Sequoia) or later on Apple Silicon and Intel; ad-hoc signed (`codesign --verify --deep --strict` passes on local builds).
- **Tested on `main`:** **201/201** workspace `blood test` tests pass (`app` 150, `sound` 43, `visgpu` native Metal GPU tests 3, `plugins` 5 — see [Tests and development](#tests-and-development)). The earlier `v0.1.1` suite was also verified uncached under AddressSanitizer (180 tests, 0 sanitizer errors).
- **MilkDrop converter verification:** tested on a local **558-preset** MilkDrop library — **558/558** presets convert to GLSL and **1116/1116 shader passes (558/558 custom warp + composite pairs) compile directly on Apple's Metal compiler**. Only MacAMP's 6 original presets are bundled; third-party `.milk` presets are never redistributed.
- **Default LCD visualizer:** classic Spectrum analyzer (`vismode=0`); press `O` or `2` (or click the LCD visualizer) for Oscilloscope. MilkDrop presets render in the separate Visualization window.
- **Reviews:** independent feature and code review at [`docs/reviews/full-review-2027-01-01.md`](docs/reviews/full-review-2027-01-01.md); `v0.1.1` hardening notes at [`docs/reviews/hardening-0.1.1.md`](docs/reviews/hardening-0.1.1.md).

## Installation

MacAMP is a **public** repository. Prebuilt downloads are ad-hoc signed (no Apple Developer ID / notarization yet), so macOS needs a one-time approval on first launch.

> [!NOTE]
> The `v0.1` and `v0.1.1` release zips below contain the classic player (Main, EQ, Playlist and classic LCD Spectrum/Oscilloscope). The **separate MilkDrop GPU Visualization window (`Alt+V`), preset browser and `.milk`/`.frag` batch converter** currently ship on **`main`** — build locally in ~a minute with [Build and run](#build-and-run) to get them.

1. **Download and unzip** [`MacAMP-0.1.1-universal-macos15.zip`](https://github.com/styles01/macamp/releases/download/v0.1.1/MacAMP-0.1.1-universal-macos15.zip)
   from the [`v0.1.1` release](https://github.com/styles01/macamp/releases/tag/v0.1.1).
2. **Verify the checksum (optional but recommended):** download
   [`MacAMP-0.1.1-universal-macos15.zip.sha256`](https://github.com/styles01/macamp/releases/download/v0.1.1/MacAMP-0.1.1-universal-macos15.zip.sha256)
   into the same folder and run:

   ```sh
   shasum -a 256 -c MacAMP-0.1.1-universal-macos15.zip.sha256
   ```

3. **Move to Applications:** unzip (`ditto -x -k` or Archive Utility) and move **MacAMP.app** into
   `/Applications` (or `~/Applications`). Running from `/Applications` avoids macOS translocating the app.
4. **Approve in macOS Privacy & Security on first launch:**
   - Open MacAMP; when macOS says it cannot verify the developer, open **System Settings ▸ Privacy & Security** and click **Open Anyway**, **or** use **Right-click → Open**.
   - Or remove the quarantine flag in Terminal after verifying the checksum:

     ```sh
     xattr -dr com.apple.quarantine /Applications/MacAMP.app
     ```

There is **no DMG, Homebrew cask/tap or Apple-notarized installer** yet — distribution is the `.zip` release asset above, or a local build from source (locally built copies have no download quarantine) via [Build and run](#build-and-run).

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
- **Classic LCD visual modes:** triggered PCM oscilloscope across 75 samples using Winamp's `VISCOLOR` phosphor palette (`|v/2 - 4| + 18` over entries 18–22, Line/Solid/Dots via `Shift+O`), plus keys `1`–`4` for Spectrum, Oscilloscope, `Wave` and `Plasma` on Main, EQ and Playlist. `MISC → LOAD MILK` loads classic `.milk` INI color/dots/thickness settings onto the LCD (for full MilkDrop shaders, use the separate MilkDrop Metal window below).
- **Separate native Metal MilkDrop visualizer (`Alt+V`):** its own titled, resizable, native-fullscreenable macOS window powered by the `visgpu` Metal engine — ping-pong feedback framebuffers, official 6-pass separable Gaussian blur pyramid, custom Metal `warp` and `comp` shaders translated from MilkDrop HLSL, CPU EEL per-frame and per-vertex scripting, custom shape polygons and custom spectrum/waveform overlays. Includes a preset browser (`Tab`/`M` or `PRESETS (M)`), 0.85s crossfades between presets, transient preset-name HUD, high-rate stereo audio analysis (128 L/R log spectrum bands + 256 L/R waveform samples per channel), `.milk`/`.frag` import via `OPEN` button / `O` dialog or drag-and-drop, and `L` library rescan without restarting.
- **Local MilkDrop batch converter (no `pip` packages):** `tools/import_milkdrop.py` + double-clickable `tools/import-milkdrop.command` (both also bundled inside `MacAMP.app/Contents/Resources/tools/milkdrop/`) recursively convert entire `.milk` libraries (including ~550–600+ preset collections) and standalone `.frag` shaders into native `.metal` + `.json` pairs in `~/Library/Application Support/MacAMP/Presets/Metal`. Pure Python 3 standard library; optional `--verify` runs `xcrun metal -c` across every generated shader pass in parallel. See [Porting your MilkDrop library](#porting-your-milkdrop-library-550-presets-at-once).
- **Playlist:** multi-select file picker (`ADD`), remove selected (`Delete`, `Backspace` or `REM`), click / Shift-range /
  `Cmd+A` select all / `Cmd+I` invert selection (`SEL` button selects all), `LIST OPTS` menu (`SORT` / `RANDOMIZE` / `REVERSE` / `CLEAR`) and separate `MISC` menu (`SAVE LIST` and `LOAD MILK`), classic `PLEDIT` row colors (`#00FF00` normal, `#FFFFFF` current track, `#0000C6` blue selection bars), double-click a row to play, mini transport row, selected/total time box, and proportional scrollbar thumb + wheel scrolling. Sorting, reversing and randomizing keep tracks, durations, labels and selections aligned.
- **Playlist files:** import `.m3u`, `.m3u8` and `.pls` (using `#EXTINF` titles and PLS `Title`/`Length` fields, with chunked MP3/M4A/FLAC tag label reading); export `.m3u` or `.pls` (choose extension in the native Save dialog or `SAVE LIST`). Track durations read from decoded frame counts. Non-local stream URLs in playlists are skipped (no internet radio).
- **Finder, “Open With” and `open -a`:** `CFBundleDocumentTypes` registers supported audio formats and playlists. Files opened via `open -a`, Finder double-click or Open With reach the app both on a cold start and when already running, using a modal-alert-free document-open bridge and bookmark resolution.
- **Command-line launching:** pass audio files, playlists, `--eq` and `--pl` flags directly to
  `MacAMP.app/Contents/MacOS/MacAMP` (see [Build and run](#build-and-run)).
- **Still not included (on `main` or v0.1.x):** internet radio streaming, audio CD playback/ripping, `.wsz` classic bitmap skins, AirPlay routing controls, Ogg Vorbis/Opus/MIDI decoding (only what AudioToolbox opens natively), AVS engine or Winamp plug-in ABI (`visgpu` is MacAMP's own native Metal MilkDrop-style engine — it does not link projectM). See [Roadmap](#roadmap) and [Known limitations](#known-limitations).

---

## Screenshots

Skins and bevels are only the outer shell — MacAMP also measures alignment and state indicators against the
canonical Winamp 2.91 reference and runs spectrum bars and oscilloscope traces from live decoded PCM and FFT data.

### Visualizer: spectrum and oscilloscope

| Classic spectrum analyzer (default) | Oscilloscope (`O` or `2`) |
| --- | --- |
| ![MacAMP main window with 19-bar classic spectrum analyzer and grey peaks](docs/screenshots/main-spectrum.png) | ![MacAMP main window with phosphor oscilloscope waveform](docs/screenshots/main-oscilloscope.png) |

The LCD keeps the 7-segment phosphor clock, blue axes and dot grid, `kbps` and `kHz` readouts, `MONO`/`STEREO`
indicators and the 5-button clutterbar down its left edge (`(10,22)`). Clicking the visualizer area cycles **Spectrum → Oscilloscope → Off**.

### Separate Metal MilkDrop visualizer (`Alt+V`)

<p align="center"><img src="docs/screenshots/milkdrop-presets.png" width="860" alt="Four MilkDrop presets rendered by MacAMP's native Metal visgpu engine"></p>

Rendered directly by MacAMP's `visgpu` Metal engine and Blood Metal compositor. The four presets above were converted locally from a user-owned MilkDrop library for demonstration; **third-party `.milk` presets are not bundled or redistributed**. MacAMP bundles **6 original, MIT-clean presets** (Aurora Mandala, Crystal Feedback Lattice, Liquid Plasma Chorus, Neon Spectrum Tunnel, Prismatic Fractal Bloom, Starlight Vortex) so the window works out of the box.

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
  from centre) and Dots (`oscstyle=0`, crisp 1×1 pixel squares). Cycle styles with **`Shift+O`** (`VisOscStyleCycle`,
  fixed and bound on Main, EQ and Playlist) or set `oscstyle` in `config.txt`.

### Separate Metal visualization window (`Alt+V` or titlebar menu → `VISUALIZER`)

- **Own native window:** standard titled macOS window (default 640×480 pt, minimum 320×240 pt) you can resize by corners or take native fullscreen (`F`, `Enter` or double-click; `Esc` exits fullscreen without closing).
- **Engine (`visgpu`):** native Metal ping-pong feedback framebuffers, official MilkDrop 6-pass separable Gaussian blur pyramid with `blur_min`/`blur_max` scaling and `edge_darken`, custom HLSL `warp_shader` and `comp_shader` translated to Metal MSL, runtime C EEL virtual machine for `init` / `per_frame` / `per_pixel` and custom wave/shape scripts, official MilkDrop custom shape polygon geometry and waveform/spectrum overlays. Pipeline cache keeps preset switching fast.
- **Audio reactivity:** dedicated high-rate stereo PCM telemetry (~45 Hz, 128 L/R log-spaced spectrum bins 35 Hz–16 kHz + 256 L/R waveform samples per channel) feeds the `audio` texture (R = wave L, G = spectrum, B = wave R) and EEL `value1` (left) / `value2` (right) in custom waves/shapes, honoring `bspectrum`.
- **Controls (inside the Visualization window when focused):**

| Input | Action |
| --- | --- |
| `Tab` or `M` or `PRESETS (M)` button | Open/close the scrollable preset browser overlay |
| `↑` / `↓` (and `PageUp` / `PageDown` when browser open) | Move preset highlight in browser |
| `Enter` or click a browser row | Load selected preset (browser `Enter` when closed also fullscreen) |
| `Esc` when browser open | Close browser unchanged; otherwise exit fullscreen |
| `OPEN` button or `O` | Native multi-select file dialog for `.milk` or `.frag` files (converts locally and selects immediately) |
| Drag-and-drop `.milk` / `.frag` files onto window | Converts dropped presets locally, rescans and selects the imported preset |
| `Space` / `N` / `→` | Next preset (0.85 s crossfade + ~2.5 s name HUD banner) |
| `P` / `←` | Previous preset |
| `R` | Random preset |
| `L` | Rescan preset library folders without restarting |
| `F` / `Enter` (browser closed) / double-click | Toggle native fullscreen |
| `Alt+V` | Close the Visualization window only |

- **Preset folders merged automatically** (duplicates by name skipped): `~/Library/Application Support/MacAMP/Presets/Metal` first (your imports), then `~/Library/Application Support/MacAMP/Presets/FactoryFragMetal` if present, then MacAMP's 6 bundled original presets. Open state (`viswin`) and preset index (`vis_idx`) persist in `config.txt`.

## Porting your MilkDrop library (550+ presets at once)

Yes — there is a batch converter, and it handles entire recursive preset folders (tested on a local **558-preset** MilkDrop library: **558/558 convert** and **1116/1116 custom Metal passes compile directly**). It also accepts standalone `.frag` GLSL shaders. **Everything stays on your Mac** — MacAMP does not commit or ship third-party `.milk` presets because their authors' copyrights and Winamp's license restrict redistribution.

### Quickest way for ~600 presets (no Terminal)

1. Open Finder on **`MacAMP.app`** → right-click → **Show Package Contents** → `Contents/Resources/tools/milkdrop/` (or use `tools/import-milkdrop.command` in a source checkout).
2. Double-click **`import-milkdrop.command`** (first time: right-click → **Open**).
3. Pick the **top-level folder of your MilkDrop preset collection** in the macOS folder picker. The script **recursively** finds every `.milk` (case-insensitive `.MILK`) and `.frag` in all subfolders and converts them all into `~/Library/Application Support/MacAMP/Presets/Metal`.
4. Open the Visualization window in MacAMP (`Alt+V`) — or press **`L`** inside it if already open — to rescan. Your imported presets are scanned **first**, before the 6 bundled originals.

### One-command batch conversion (Terminal)

From the repo root (`source env.sh` not required for conversion — just standard `python3`):

```bash
# Convert an entire MilkDrop library (~600 presets across subfolders) into MacAMP's user Metal preset folder:
python3 tools/import_milkdrop.py "/path/to/your/Milkdrop2/presets"

# Multiple folders + standalone .frag files in one pass, with full Metal compile verification:
python3 tools/import_milkdrop.py "/path/to/Milkdrop2/presets" "/path/to/Extra Pack" --verify --jobs 8

# Quick 20-preset smoke test with Metal verification:
python3 tools/import_milkdrop.py "/path/to/presets" --limit 20 --verify
```

**What the batch tool does and how to run it from an app-only install:**

| Option / flag | Meaning |
| --- | --- |
| Recursive `.milk` + `.frag` scan | Every folder argument is walked recursively (sorted deterministically); uppercase `.MILK` works. |
| `--out DIR` | Output folder (default `~/Library/Application Support/MacAMP/Presets/Metal`, which MacAMP scans first). |
| Collision-safe names | Duplicate basenames from different subfolders become `Preset (Subfolder)` / `Preset (Subfolder 2)` — and existing `.metal` presets already in `--out` are **not overwritten** by default. |
| `--overwrite` | Allow overwriting existing `.metal` files with the same base name in `--out`. |
| `--limit N` | Convert only the first `N` presets (useful for a quick smoke test). |
| `--keep-frag` | Keep intermediate GLSL `.frag` files in `<out>/_frag/` for inspection or editing. |
| `--verify` / `--jobs N` | After translating, compile every generated pass with `xcrun metal -c` in parallel (`N` workers, default 8) and print the exact pass rate (requires Xcode/CLT). |

For **app-only** users (no repo clone), the exact same scripts are bundled inside `MacAMP.app`:

```bash
python3 "/Applications/MacAMP.app/Contents/Resources/tools/milkdrop/import_milkdrop.py" "/path/to/your/Milkdrop2/presets"
```

**Batch vs in-app import — which to use:**
- **Whole library (dozens to 600+ presets):** use `import-milkdrop.command` or `import_milkdrop.py`. It batch-translates everything in one Python process into the user Metal folder.
- **A few presets on the fly:** use the Vis window's **`OPEN` button / `O` dialog** or **drag-and-drop individual `.milk` / `.frag` files** onto the Visualization window. Those convert immediately in-app and select the newly imported preset. (Drop accepts individual preset files; to import an entire folder tree, use the batch converter so it can walk subfolders.)

Full details, troubleshooting and licensing notes: **[docs/milkdrop-import.md](docs/milkdrop-import.md)**.

### Experimental / prototype LCD modes

Keys `3` (Wave) and `4` (Plasma) are LCD canvas modes; prefer Spectrum (`1`) or Oscilloscope (`2`) for the classic
in-window analyzer. For full MilkDrop shader visuals (custom HLSL warp/composite, EEL scripts, blur pyramid, shapes),
open the separate Metal Visualization window with `Alt+V`.

---

## What's new

### Unreleased on `main` — MilkDrop GPU visualizer, batch converter, and Main window fixes (2027-01-02)

- **New native Metal MilkDrop window (`visgpu`):** separate titled, resizable, native-fullscreenable `MacAMP Visualization` window (`Alt+V` / titlebar menu `VISUALIZER` / `--vis` CLI flag). Native Metal ping-pong feedback, official separable Gaussian blur pyramid, HLSL→MSL custom warp/composite shaders, C EEL scripting engine, custom shapes and custom waves, plus 6 original redistributable presets bundled out of the box.
- **Local `.milk` and `.frag` conversion pipeline:** `milk_to_frag.py` (MilkDrop INI + EEL + HLSL parser/extractor), `hlsl_expr.py` and `glsl_to_msl.py` (GLSL-to-MSL translator including non-square matrices and HLSL `static` globals), `prebuild_msl.py` and `import_milkdrop.py` batch CLI + double-click `import-milkdrop.command` folder picker — all pure Python 3 standard library and **bundled inside `MacAMP.app`**. Converted factory presets are never committed (license-clean).
- **Preset experience:** in-window preset browser (`Tab`/`M`/`PRESETS (M)` button), 0.85 s crossfades, preset-name HUD banner, high-rate stereo L/R spectrum + waveform audio feed, `L` live library rescan, `OPEN` button/`O` native `.milk`/`.frag` multi-select dialog, drag-and-drop `.milk`/`.frag` onto the Vis window with immediate import-and-select, plus `import_milkdrop.py` collision-safe naming against existing output presets.
- **Fidelity & compiler coverage:** fixed 36-vs-48-byte C/MSL vertex struct ABI mismatch that caused bow-tie slivers; ported MilkDrop's per-frame EEL variable reset (`LoadPerFrameEvallibVars`); fixed HLSL non-square matrices and `static` local/global initializer handling. Local 558-preset test library now compiles **558/558 presets (1116/1116 Metal passes) directly** (up from partial coverage).
- **Main window fixes:** fixed LCD bars/osc collapsing to black ~once a second (`tick_step` fake 83ms decay on loop pumps + `sa_target` zeroing replaced with monotonic real-`dt` updates and smooth falloff); ported the 5-button Winamp **clutterbar** at `(10,22)` and redesigned its look after adversarial UX review into **borderless icons etched on the LCD dot matrix**; made volume slider thumb a native quad overlay (never dropped at 100%); fixed ticker text stopping at 21 characters (`~60%` of box) instead of filling the width; made Windowshade mini-panel easy to leave (both non-close gold buttons unshade, double-click unshades, `Enter` unshades).
- **Tests:** workspace suite expanded to **201/201 passing** on `main` (including native Metal GPU and crossfade tests, `.milk`/`.frag` end-to-end import+render test, and Scene click/input routing tests). Full notes in [`CHANGELOG.md`](CHANGELOG.md).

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

Already completed in `0.1.1` and on `main` (moved out of planned roadmap — see [`CHANGELOG.md`](CHANGELOG.md)): seek storm coalescing, EQ DSP bypass/preamp/band persistence, real stereo balance pan and mute lamp, `Cmd+W`/`Shift+O` host shortcut decoding, bounded/coalesced telemetry, EOF speaker-ring drain, chunked tag label loading, native MilkDrop Metal engine and local batch converter.

Remaining candidate areas (driven by review follow-ups and maintainer priorities):

- **MilkDrop coverage & polish:** live unlocked-desktop QA of fullscreen, resize, drag-and-drop and live FPS on every UI state; continue tuning edge-case preset visuals (presets with unusual per-pixel `wrap`/`blur` interplay or dynamic mesh-heavy shaders) while keeping the 558/558 Metal compile rate.
- **Packaging and distribution:** tag a new prebuilt release containing the MilkDrop visualizer and converter; Apple Developer ID signing + notarization if a certificate is available (ad-hoc signing is the current default).
- **Classic chrome parity:** `.wsz` bitmap skin support remains a non-goal; remaining base-2.91 vector polish items live in `docs/winamp-audit/`.

Not currently planned: Winamp 3/5 "Modern" skins, a Linux or Windows port, AVS emulation, linking projectM, or redistributing converted Winamp factory `.milk` presets (use the local batch converter).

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
| `Alt+V` or titlebar menu → `VISUALIZER` | Open / close the separate native Metal Visualization window |
| Inside Visualization window (when focused) | `Tab`/`M` or `PRESETS (M)` browser (`↑`/`↓` navigate, `Enter`/click select, `Esc` close unchanged); `OPEN` or `O` import `.milk`/`.frag` dialog; drop `.milk`/`.frag` files onto window to import; `Space`/`N`/`→` next, `P`/`←` prev, `R` random, `L` rescan library, `F`/`Enter` (browser closed)/double-click fullscreen, `Esc` exit fullscreen, `Alt+V` close Vis only |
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
| Click clutterbar (5 small icons left of LCD at `x=10..19`) | Top→bottom: Options menu, Always-on-top (AOT) toggle, Track Info modal, Double Size, cycle LCD visual mode |
| `Esc` | Dismiss open menu/modal overlay (and Track Info modal) |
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
| `vismode` | Classic LCD visualizer mode | `0` Spectrum, `1` Oscilloscope, `2` Off, `3` Wave, `4` Plasma |
| `viswin` | Separate Metal Visualization window open at launch | `0` or `1` (or pass `--vis`) |
| `vis_idx` | Last selected preset index in the merged library | integer preset index |
| `aot` | Clutterbar Always-on-top (AOT) state | `0` or `1` |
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
- **Python 3** (`/usr/bin/python3`, standard library only) **only for converting `.milk` / `.frag` presets** — MacAMP itself and its 6 bundled Metal presets run without Python or Xcode. Xcode's `xcrun metal` is only needed if you pass `--verify` to the converter.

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
- `--vis` — open the separate native Metal Visualization window (`MacAMP Visualization`) at startup.
- Audio file paths (`mp3`, `m4a`, `m4b`, `aac`, `flac`, `wav`, `wave`, `aif`, `aiff`, `aifc`, `caf`) and `.m3u` / `.m3u8` / `.pls` playlists.
- `.milk` paths passed as launch arguments merge classic LCD INI settings only. To convert `.milk` into full MilkDrop GPU shaders for the Visualization window, use `tools/import-milkdrop.command` or `python3 tools/import_milkdrop.py <folder>` (see [Porting your MilkDrop library](#porting-your-milkdrop-library-550-presets-at-once)).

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

Current status on `main`:

- `blood test` runs **201 workspace tests** (`app` 150, `sound` 43, `visgpu` 3 native Metal GPU tests, `plugins` 5) and all **201 pass** normally. `blood check app` passes. (The tagged `v0.1.1` build's 180 tests also passed uncached under `blood test --asan`.)
- Native tests in `visgpu/mac/gpu_tests.blood` exercise the real Metal GPU device (crossfade pixel assertions, and end-to-end `.milk` + standalone `.frag` import → `.metal`/`.json` translation → scan → Metal pipeline compile → non-black GPU render).
- `blood lint app` reports non-fatal style advisories (intentional audio-thread sleeps in tests, multi-boolean helpers and package-internal exports).
- Manual C/ObjC audio-callback stress checks live in `sound/mac/check.sh`.

Project layout:

- `app/` — MacAMP application state, reducer (`on.blood`), audio worker bridge (`state.blood`), playlist logic, panel/skin views (`panels.blood`, `skin_controls.blood`, `skin_vector.blood`, `skin_main.blood`), Visualization window UI (`vis_window.blood`), classic spectrum/oscilloscope (`classic_vis.blood`, `spectrum.blood`).
- `visgpu/` — native Metal MilkDrop-style engine (`visgpu/mac/vis_gpu.m`, shaders/pipelines, blur pyramid, preset scanner/importer bridge, custom EEL VM in `visgpu/mac/eel_vm.c`, Blood wrapper `mac.blood`, native GPU tests).
- `tools/` — MilkDrop conversion pipeline (`milk_to_frag.py`, `hlsl_expr.py`, `glsl_to_msl.py`, `prebuild_msl.py`, `import_milkdrop.py` batch CLI and `import-milkdrop.command` double-click wrapper) plus helper build scripts.
- `sound/` — AudioToolbox decoding (`files/`), tag readers, lock-free speaker output (`speaker/`), pure 10-band biquad EQ and limiter (`eq/`), and macOS C/Objective-C FFI (`mac/`, including file drag-and-drop routing in `hostkeys.m`).
- `assets/` — vector SVG chrome, app icon and 6 original `.metal` + `.json` presets bundled into `Contents/Resources/assets/presets`.
- `packaging/` — `build_app.sh` (also bundles the MilkDrop converter scripts and recipe into `Contents/Resources/tools/milkdrop/`), `Info.plist`, icon sources and bundle metadata.
- `plugins/` — standalone plugin manifest/protocol/lifecycle types and a credential-gated Spotify scaffold (not yet wired into the app runtime).

The initial review is archived at [`docs/reviews/full-review-2027-01-01.md`](docs/reviews/full-review-2027-01-01.md), with `v0.1.1` hardening verification in [`docs/reviews/hardening-0.1.1.md`](docs/reviews/hardening-0.1.1.md).

## Known limitations

Honest list of what still does **not** work or has not been physically verified yet:

**Verification pending on an unlocked screen**
- **Live physical keyboard / pointer re-test on this Mac:** during the `v0.1.1` hardening pass the host Mac's console was **locked** (`IOConsoleLocked=true`), which makes macOS freeze Metal drawable presentation after first reveal and blocks CuaDriver pointer and physical-keyboard delivery. All bindings and click routes are covered by headless `ui.Scene` pick/input tests and 172 automated tests (ASan-clean), and live cold/warm `open -a` plus native window geometry/docking were verified on the real Mac. Physical `Cmd+W` delivery and post-fix window dragging on an unlocked desktop are still queued for a quick interactive check.

**Distribution and platform scope (non-goals / separate scope)**
- **No `.wsz` raster skin support:** chrome is vector SVG/native geometry by design; classic bitmap skins are not loaded.
- **Two separate `.milk` paths — know the difference:** `MISC → LOAD MILK` (and `.milk` launch arguments) merges classic LCD INI settings only (color/dots/thickness/gamma/blur scalars on the 19-bar LCD). Full MilkDrop `per_frame`/`per_vertex`/`per_pixel` EEL and HLSL `warp_shader`/`comp_shader` execution runs in the **separate Metal Visualization window (`Alt+V`)** using presets converted to `.metal` + `.json` via `import_milkdrop.py`, drag-and-drop or `OPEN`. Third-party `.milk` files themselves are **not bundled** (license-copyright limits — convert your own locally).
- **MilkDrop visual fidelity:** 558/558 local test presets compile both custom Metal passes directly (1116/1116 passes) and core features (blur pyramid, custom shapes/waves, EEL, stereo audio, crossfade) work — but MacAMP's Metal engine is an independent re-implementation of MilkDrop 2, not a bit-exact DirectX 9 renderer, so individual complex presets can differ subtly in motion/colors from Winamp. Pure pixel-level verification on a **locked** macOS console is limited because macOS freezes live Metal presentation until first unlock.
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
