<div align="center">

<img src="assets/icon/macamp-icon-1024.png" width="96" alt="MacAMP icon">

# MacAMP

**The 1997 Winamp 2.x desktop player, rebuilt natively for macOS.** Brushed-metal chrome, a phosphor spectrum analyzer and oscilloscope, a 10-band equalizer and a compact playlist — written in [Blood](https://blood-lang.org).

[![Release](https://img.shields.io/badge/release-v0.1%20preview-0078D7?style=for-the-badge&logo=github&logoColor=white)](https://github.com/styles01/macamp/releases/tag/v0.1)
[![macOS](https://img.shields.io/badge/macOS-15.0%2B%20Sequoia-000000?style=for-the-badge&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Universal](https://img.shields.io/badge/universal-arm64%20%2B%20x86__64-555555?style=for-the-badge&logo=apple&logoColor=white)](#requirements)
[![Blood](https://img.shields.io/badge/Blood-0.0.25-9B1B30?style=for-the-badge)](https://blood-lang.org)
[![Tests](https://img.shields.io/badge/tests-109%20passing-2EA043?style=for-the-badge)](#tests-and-development)
[![Audio](https://img.shields.io/badge/audio-macOS%20AudioToolbox-FF9500?style=for-the-badge&logo=apple&logoColor=black)](#features)

[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-support-yellow?style=for-the-badge&logo=buy-me-a-coffee&logoColor=white)](https://buymeacoffee.com/aitamedia)
[![Follow on X](https://img.shields.io/badge/Follow%20%40jaita%20on%20X-000000?style=for-the-badge&logo=x&logoColor=white)](https://x.com/jaita)

[Release](#release-status) · [Download](#download) · [Screenshots](#screenshots) · [Features](#features) · [Requirements](#requirements) · [Build and run](#build-and-run) · [Controls](#controls) · [Configuration](#configuration) · [Known limitations](#known-limitations)

</div>

> [!IMPORTANT]
> **`v0.1` is an early pre-release** for macOS **15.0 (Sequoia) or later** on Apple Silicon and Intel. The `.app` bundle is ad-hoc signed and not Apple-notarized, so on first launch use **Right-click → Open** (or `xattr -dr com.apple.quarantine MacAMP.app`). Shortcuts `Cmd+W` and `Shift+O` are known-broken on macOS in v0.1 — use `O`/`1`/`2` for visualizers, `Ctrl+W` for Windowshade and **`Cmd+Q` to quit**. Read [Known limitations](#known-limitations) before reporting issues.


---

## Release status

- **Published:** `v0.1` pre-release on [GitHub Releases](https://github.com/styles01/macamp/releases/tag/v0.1) — universal `.app` zip (`arm64` + `x86_64`) and SHA-256 checksum file.
- **Platform:** macOS 15.0 (Sequoia) or later on Apple Silicon and Intel; ad-hoc signed (`codesign --verify --deep --strict` passes).
- **Tested:** 109/109 `blood test` tests passing; pre-release suite also verified uncached and under AddressSanitizer (`--asan`); clean release `.app` smoke-launched with all three windows.
- **Default visualizer:** classic Spectrum analyzer (`vismode=0`); press `O` or `2` (or click the LCD visualizer) for Oscilloscope.
- **Release fixes over the review baseline:** Jump-to-Time `u64` overflow crash guarded with regression test; clean bundle shipping only runtime assets (`main.svg`, `eq.svg`, icon, binary); `LSMinimumSystemVersion` set to `15.0`.

---

## Download

Grab the latest build from **[MacAMP v0.1 — Initial macOS Preview](https://github.com/styles01/macamp/releases/tag/v0.1)** (tagged `v0.1`):

- **[MacAMP-0.1-macOS-universal.zip](https://github.com/styles01/macamp/releases/download/v0.1/MacAMP-0.1-macOS-universal.zip)** — the `.app` bundle (`arm64` + `x86_64`)
- **[MacAMP-0.1-macOS-universal.zip.sha256](https://github.com/styles01/macamp/releases/download/v0.1/MacAMP-0.1-macOS-universal.zip.sha256)** — SHA-256 checksum

```sh
# 1. Verify download integrity (run in the folder with both files)
shasum -a 256 -c MacAMP-0.1-macOS-universal.zip.sha256

# 2. Unzip and clear Gatekeeper quarantine for this ad-hoc-signed build
ditto -x -k MacAMP-0.1-macOS-universal.zip .
xattr -dr com.apple.quarantine MacAMP.app
open MacAMP.app
```

If the repository is still private when you read this, the release links require access to `styles01/macamp`; anyone without access can build locally from source using [Build and run](#build-and-run) below.


---

## Screenshots

![MacAMP main window, equalizer and playlist](docs/screenshots/hero.png)

| Main player — Spectrum analyzer | Main player — Oscilloscope |
| --- | --- |
| ![MacAMP main window with classic spectrum bars](docs/screenshots/main-spectrum.png) | ![MacAMP main window with oscilloscope trace](docs/screenshots/main-oscilloscope.png) |

| 10-band Graphic Equalizer | Playlist window |
| --- | --- |
| ![MacAMP 10-band equalizer window](docs/screenshots/equalizer.png) | ![MacAMP playlist window](docs/screenshots/playlist.png) |


---

## Features

- **Three native macOS windows:** Main player, Equalizer and Playlist — frameless custom titlebars, independent window dragging, Windowshade, Double Size, and vector-drawn chrome and controls with bold button labels and neon green (`#00FF00`) on-state LEDs.
- **Local audio playback through macOS AudioToolbox** (no `afplay` subprocess): MP3, M4A / M4B (ALAC/AAC), AAC, FLAC, WAV, AIFF and CAF, decoded and mixed to 44.1 kHz stereo `f32` in a background audio thread.
- **Transport and controls:** Play, Pause, Stop, Previous / Next (with wrap), seek bar, volume, mute (`M`), and Eject (opens the native Open audio files dialog).
- **Graphic equalizer:** 10 biquad bell bands with smooth gain glides and limiter, preamp control, 12 presets (`Flat`, `Bass`, `Less Bass`, `Vocal`, `Treble`, `Loud`, `Rock`, `Electronic`, `Acoustic`, `Classical`, `Podcast`, `Night`), and DSP bypass (`ON` button on the EQ window).
- **Classic spectrum analyzer:** 19 bars on a 3 px / 4 px pitch, exact base-2.91 `VISCOLOR` 16-level colour ramp, grey peak caps, instant attack and smooth falloff, 1024-point Hann-windowed FFT. Narrow low-frequency bands bridge adjacent FFT bins so every bar responds to bass.
- **Oscilloscope:** zero-crossing-triggered waveform from live PCM with Winamp’s phosphor palette curve (`|v/2 - 4| + 18` across palette entries 18–22). Line, Solid and Dots styles are implemented (Line default; Solid/Dots selectable via `oscstyle` in config).
- **Playlist:** multi-file add, remove, selection (click, Shift-range, Select All, Invert), Sort, Reverse, Randomize, `LIST OPTS` menu, `.m3u` save and `.m3u` / `.m3u8` / `.pls` import, mini transport buttons and time readout.
- **Settings persistence:** volume, window toggles, visualizer mode and oscilloscope style saved to `~/Library/Application Support/MacAMP/config.txt` on normal quit/close.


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

## Controls

Most hotkeys below are bound on the **Main window** (click the main window first to give it focus). Clicking/dragging buttons and sliders always works on whichever window you are using.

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
| `L` | Toggle Playlist window |
| `D` | Dock EQ/Playlist layout relative to main window |
| `Cmd+D` (or `Ctrl+D`) | Toggle Double Size |
| `Cmd+=` / `Cmd+-` | Increase / decrease window scale (100%–250%) |
| `Ctrl+W` or titlebar shade button | Windowshade (compact titlebar-only view) |
| `O` or clicking the LCD visualizer area | Cycle Spectrum → Oscilloscope → Off |
| BOLT button on main window | Toggle Spectrum ↔ Oscilloscope |
| `1` / `2` | Select Spectrum (`Bars`) / Oscilloscope (`Scope`) directly |
| `Shift+?` (on Main) | Toggle Help overlay |
| `J` | Jump-to-File modal |
| `Ctrl+J` | Jump-to-Time modal |
| `Cmd+O` or `Ctrl+O` | Open playlist file (`.m3u`, `.m3u8`, `.pls`) — replaces playlist |
| `Cmd+S` or `Ctrl+S` | Save playlist as `.m3u` |
| `Cmd+P` | Path-entry modal (absolute path; replaces playlist) |
| `Cmd+A` | Select all playlist entries |
| `Cmd+I` (on Main) | Invert playlist selection |
| `Delete` / `Backspace` / `Cmd+Delete` | Remove selected playlist entries |
| `Cmd+Q` | Quit (saves settings) |
| `Option + Arrow keys` | Nudge window position by 10 px |
| `Esc` | Dismiss open menu/modal overlay |
| Double-click playlist row | Play that track |
| Scroll wheel over playlist | Scroll playlist rows |

Native dialogs (opened from Playlist `ADD`, `MISC` menu save, Eject, or playlist open shortcuts) support standard macOS Cancel. Multi-select is enabled in the Add audio files picker.


---

## Configuration

Settings are stored as `key=value` lines in `~/Library/Application Support/MacAMP/config.txt` and written on normal Quit or window Close.

| Key | Meaning | Values |
| --- | --- | --- |
| `volume` | Playback volume | `0`–`100` |
| `balance` | Balance slider position | `0`–`100` (saved, audio pan not wired yet) |
| `eq` | EQ window visible | `0` or `1` |
| `eqdsp` | EQ DSP enabled flag | `0` or `1` (see persistence limitation below) |
| `eqauto` | EQ Auto lamp state | `0` or `1` (default `1`) |
| `plwin` | Playlist window visible | `0` or `1` |
| `shuffle` | Shuffle enabled | `0` or `1` |
| `repeat` | Repeat enabled | `0` or `1` |
| `repeat_one` | Repeat one enabled | `0` or `1` |
| `double` | Double Size window mode | `0` or `1` |
| `scale` | Window scale percentage | `100`–`250` |
| `vismode` | Visualizer mode | `0` Spectrum, `1` Oscilloscope, `2` Off |
| `oscstyle` | Oscilloscope style | `0` Dots, `1` Line, `2` Solid |

To select Oscilloscope Solid or Dots while the `Shift+O` shortcut is affected by a known keybinding issue, set `vismode=1` and `oscstyle=0` (Dots) or `2` (Solid) in `config.txt` before launching.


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
- `blood test` runs **109 tests** (75 app, 29 `sound`, 5 `plugins`) and all pass — including a full uncached run and a `--asan` run. `blood check app`, `blood check sound` and `blood check plugins` pass.
- `blood lint app` currently reports 34 non-fatal findings (mostly legacy unused helpers and silent `catch` blocks). `blood lint sound` and `blood lint plugins` report 0 findings.
- Manual C/ObjC audio-callback stress checks (device-disconnect simulation and tap lifecycle checks that do not open real audio devices) live in `sound/mac/check.sh`.
- The test suite is strongest on DSP, file decoding/tags, spectrum math, playlist algorithms, headless click routing and linear ownership; reducer (`on`), config round-trip and worker-loop integration tests are still limited (tracked in the review doc below).

Project layout:

- `app/` — MacAMP application state, reducer (`on.blood`), audio worker bridge (`state.blood`), playlist logic (`playlist.blood`), panel views (`panels.blood`, `skin_controls.blood`, `skin_vector.blood`, `skin_main.blood`), classic spectrum/oscilloscope (`classic_vis.blood`, `spectrum.blood`).
- `sound/` — AudioToolbox decoding (`files/`), tag readers, lock-free speaker output (`speaker/`), pure 10-band biquad EQ and limiter (`eq/`), and macOS C/Objective-C FFI (`mac/`).
- `assets/` — vector SVG chrome, app icon and skin assets bundled into `Contents/Resources`.
- `packaging/` — `build_app.sh`, `Info.plist`, icon sources and bundle metadata.
- `plugins/` — standalone plugin manifest/protocol/lifecycle types and a credential-gated Spotify scaffold (not yet wired into the app runtime).
- `references/visual-manifest.md` and `BRIEF.md` — historical design/reference documents; some sections describe earlier milestone targets rather than current shipped behavior.

A full independent feature/code review with prioritized findings and file/line citations is checked in at **[`docs/reviews/full-review-2027-01-01.md`](docs/reviews/full-review-2027-01-01.md)**.


---

## Known limitations

Honest list of what does **not** work fully yet (details and line numbers in the review document):

**Crashes and audio/playback edge cases**
- **Seek storms on scrubbing (P0):** dragging the seek bar queues a seek order on every drag movement. AAC/M4A seeks re-decode from the start of the file, and the worker processes only one queued order per 20 ms loop, so scrubbing M4A can stutter audio or delay Stop/Quit behind queued seeks.
- **Unbounded telemetry queue during UI stalls:** while native modal file dialogs block the UI loop (or the screen is locked), the audio worker keeps enqueueing position/wave/level messages, so memory grows slowly until the UI resumes and drains the backlog.
- **End-of-track handling:** EOF uses a fixed 250 ms sleep rather than waiting for the speaker ring to drain, which can cut the last fraction of a second on high-latency/Bluetooth outputs, or advance playback after Stop if Stop arrived in that final window. A missing or corrupt track shows an error modal rather than skipping automatically to the next playable track.

**EQ, volume and balance**
- **Balance is visual-only:** dragging the balance slider moves and persists its position, but audio remains centred.
- **Mute has no visual indicator:** pressing `M` or clicking mute silences audio, but the volume slider and thumb render the same as when unmuted.
- **EQ state not fully restored on launch:** EQ band and preamp values reset to flat (`0 dB`) on relaunch, and a saved EQ DSP bypass (`eqdsp=0`) updates the UI flag but is not sent to the audio worker on boot — so the EQ lamp state and actual audio filtering can disagree after relaunch.
- **EQ Auto and main EQ lamp semantics:** the EQ `AUTO` flag is saved but does not automatically engage/release DSP; the main window’s `EQ` lamp lights when the EQ *window* is open (`s.eq_on`), not strictly when DSP is active.
- **EQ label vs DSP frequency mismatch:** printed EQ labels use classic Winamp numerals (`60, 170, …, 12K, 14K, 16K`) while DSP bands are octave-spaced (`31.25 Hz`–`16 kHz`) mapped by slider index. The EQ curve preview draws straight segments between band gains rather than true summed biquad responses.

**Keyboard, window scaling and modals**
- **Broken host-consumed chords:** `Cmd+W` and `Shift+O` do not fire reliably on physical Mac keyboards because of Blood macOS host menu/key decoding (unshifted `` ` `` and unshifted `?` bindings likewise never receive those characters; `Shift+?` works on Main). Use titlebar `X` buttons, `E`/`L`, `O`, `1`/`2`, `Ctrl+W` and `Cmd+Q` instead.
- **Windowshade modal trap:** opening `Cmd+P` path entry or Help from EQ/Playlist while the main window is windowshaded hides the modal (it only draws in the unshaded main view) while suppressing panel hotkeys. Avoid opening dialogs while Main is shaded.
- **Double Size / custom scaling slider math:** at scales other than 100%, EQ slider drags use unscaled travel heights (clamping much of the track to −12 dB) and horizontal slider thumbs track with slight offset/dead zones. Docking (`D`) also assumes 2× Retina backing scale and does not recompute offsets after resizing.

**Playlist, tags and unfinished modes**
- **Visualizer `3` (Wave) and `4` (Plasma) modes are non-reactive placeholders** (they do not receive live FFT levels and overwrite live PCM wave with a tiny synthetic sine). Use Spectrum (`1`) or Oscilloscope (`2`).
- **`.milk` presets** only parse INI-style settings text; `per_frame`/`warp`/`comp` EEL/HLSL scripts are stored as strings and never executed.
- **Playlist label/tag loading is synchronous and heavy:** label caching reads whole MP3 files on the UI thread with a simple ID3v2 parser (ignoring text encodings and M4A/MP4 tags, so M4A titles fall back to filenames), never evicts cache entries, and probes durations by synchronously opening each file on import. `#EXTINF` / PLS embedded titles and lengths are not used. M3U/PLS internet radio URLs are not supported as streams.
- **Menus and shortcuts gaps:** `MISC` and `LIST OPTS` currently open the same menu (`SORT` / `RANDOMIZE` / `REVERSE` / `CLEAR`); saving playlists is via `Cmd+S`/`Ctrl+S` (bound on Main) rather than a dedicated UI menu entry. Playlist hotkeys are not suppressed while popup menus are open.
- **Play/Pause/selection quirks:** Pause sets paused state even when stopped and does not resume on second press; pressing Enter on an already-playing playlist row restarts it; track auto-advance and Next/Prev clear multi-selection; several hotkeys still work behind menus.

**Distribution and platform scope**
- **No `.wsz` skin support** and no skin switcher — the single vector Winamp-style chrome is fixed. Legacy raster skin files are not loaded.
- **No Finder drag-and-drop, no Finder double-click / “Open With” association, and no native Dock minimize** on these borderless panels (use Windowshade instead). Use CLI file arguments or the app’s file pickers.
- **Packaging hygiene:** `build_app.sh` currently does not clean stale files in `Contents/MacOS` before copying and ships some non-runtime helper files inside `assets/skin`. The bundle has no `CFBundleDocumentTypes` or `LSMinimumSystemVersion` entries and no Apple Event open-documents handler.
- **Plugins and Spotify not wired:** `plugins/` is a separate workspace package with manifest validation and a credential-free stub returning error strings. It is not linked into `app` and provides no Spotify playback or process-audio tap integration (and process taps would need `NSAudioCaptureUsageDescription` and macOS 14.2+).
- **No Winamp startup sound** (omitted intentionally pending audio-rights clearance).


---

## Credits and acknowledgements

- Inspired by the classic **Winamp 2.x** interface originally created by Nullsoft. This is an unofficial, independent tribute project and is not affiliated with or endorsed by Winamp, Nullsoft or Llama Group.
- The local audio decoder, speaker output, tag reader and equalizer package (`sound/`) was adapted from the `sound` package in **[awesamarth/bloodify](https://github.com/awesamarth/bloodify)** (**MIT** licence), and extended for MacAMP’s worker protocol and visualizer tap points.
- Built with the **[Blood](https://blood-lang.org)** programming language and its native `ui` toolkit.


---

## Licence

No top-level `LICENSE` file is currently included in this repository, so no blanket open-source licence grant is stated for original MacAMP code yet; third-party components retain their own licences (notably `sound/` from `awesamarth/bloodify` under MIT). Add an explicit licence before redistributing modified versions of original MacAMP code if you plan public distribution.

---

<div align="center">

**MacAMP** · [Releases](https://github.com/styles01/macamp/releases) · [Report an issue](https://github.com/styles01/macamp/issues) · [Full review](docs/reviews/full-review-2027-01-01.md) · [Build instructions](#build-and-run)

Unofficial tribute to classic Winamp 2.x. Built with [Blood](https://blood-lang.org).

</div>
