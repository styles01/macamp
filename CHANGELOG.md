# Changelog

All notable changes to MacAMP are recorded here.

## 0.1.1 — Reliability hardening and vector chrome polish (2027-01-01)

### Added

- **PLS v2 export** (`Playlist.pls_text_for_dir`): `FileN`/`TitleN`/`LengthN` with relative paths; native Save dialog writes `.pls` when chosen or `.m3u`/`.m3u8` otherwise; accessible from `MISC → SAVE LIST` and `Cmd+S`.
- **Wave (`3`) and Plasma (`4`) audio-reactive visual modes** wired to live PCM/levels, reachable by `1`–`4` on Main, EQ and Playlist.
- **`.milk` preset loader in `MISC` (`LOAD MILK`)** plus wave color/dots/thickness settings handling (INI parameters only).
- **Apple Event file-open support** (`CFBundleDocumentTypes` in `Info.plist` for supported audio formats and `.m3u`/`.m3u8`/`.pls`): `open -a`, Finder “Open With” and Finder double-click open files both on cold start and warm.
- **Volume wheel control** (scroll volume slider for volume; double-click resets) alongside existing seek wheel.

### Fixed

- **Cold-start `open -a` hang and lost files:** previously `NSApp finishLaunching` (inside `Runner.open`) overwrote custom `NSAppleEventManager` open handlers, routed `odoc` to `NSDocumentController`, and presented a modal `NSAlert` inside `poll_live` that froze `runner.next` indefinitely (confirmed via macOS `sample` stack trace). Fixed with `application:openFiles:`/`openFile:`/`openURLs:` installed on `UiAppDelegate` before launch, modal-alert-free `NSDocumentController` interceptors that never run `runModal`, Carbon handler bookmark (`'bmrk'`) decoding, and `booted` gating so queued Apple Event paths are drained only after `Msg.Boot` applies config and CLI files.
- **Playback & worker:** AAC seeking via `ExtAudioFileSeek` with bounded run-up; worker coalesces queued orders (no Quit/Stop starvation); `told` telemetry channel bounded (`256`) with non-blocking drop when full so UI/modal stalls never grow memory without bound; speaker ring drains before natural EOF; `Ended`/state/error messages generation-tagged so stale worker messages cannot advance a new track; output-unplug detection; finite auto-skip cap on read-failing files; pause toggles resume; Play/Enter on loaded track does not restart; selection preserved on advance.
- **EQ and balance:** balance is real smoothed stereo pan DSP and persists; `Eq.settle` on load/seek/stop/bypass; preamp and 10 band gains persisted (`preamp`, `eq0`–`eq9`) and sent to worker on Boot; EQ DSP bypass (`eqdsp`) and `AUTO` behavior synced; `BANDS` match printed labels (`60`–`16 kHz`); true summed biquad response curve (`Curve.response_db`) drawn through thumb travel and anchored at band centers.
- **Playlist integrity:** parallel tracks/durations/labels/selected/label_checked arrays permute together; `loaded_ix` remapped; chunked tag reading with encoding support (MP3 ID3v2, M4A/MP4 atoms, FLAC Vorbis comments); `#EXTINF` and PLS title/length used on import; labels sanitized against newlines; `O(1)` label lookup per row; M3U export uses relative paths and `#EXTINF`.
- **Menus, hotkeys and modals:** `MISC` and `LIST OPTS` open separate menus with backdrop close; playlist hotkeys suppressed while popup menus or modals are open; modal `Cmd+W` dismisses modal instead of quitting; hotkeys/modals unshade Main when needed; host `Cmd+W`/`Cmd+O`/`Cmd+S` menu shortcut equivalents cleared after menu creation while keeping menu items in the menu bar; `Shift+O` (`VisOscStyleCycle`), backtick `` ` `` (shade) and `Shift+?` (help) bound across windows.
- **Window scaling, docking and shade:** panels use consistent native scale `1.6` (`440×186` pt for 275×116 logical) and edge-to-edge docking; EQ/PL Windowshade heights use their own `eq_shade`/`pl_shade` flags rather than Main's `shade` flag, with diff-based native `set_logical_size` convergence so toggling shade/double-size immediately resizes native frames; EQ slider drag math uses scaled rect heights.
- **Vector visual polish:** symmetric pure-fill steel transport glyphs with `#4A5A6B` bevel outlines, square clock colon dots, solid REPEAT loop arrows, 6 pt bold lamp/menu labels, flat stepped button faces (modern gradients removed), classic `PLEDIT` colors (`#00FF00` / `#FFFFFF` current / `#0000C6` selection), proportional metallic scrollbar thumb with single-row chevron scroll, bevel mini transport buttons and clean Windowshade titlebars on Main and EQ; non-reference bottom-right starburst bolt removed.

- **Real native Dock (`D`) and Nudge (`Opt+Arrow`):** reducer queues `OriginMove` requests applied to live `NSWindow`s via `set_panel_origin`; `D` also opens closed EQ/Playlist panels before docking them.
- **Finder drag-and-drop onto Main/EQ/Playlist:** native `NSView` `draggingEntered:`/`performDragOperation:` handlers read `NSPasteboardTypeFileURL` URLs into the shared open-path FIFO (`dnd=` window count exposed in `--geom-dump`).
- **Titlebar options menu on Main:** clicking the gold titlebar bolt opens a native 9-item vector menu (Windowshade, Double Size, Dock, Add Files, Open Audio/List, Save List, Load Milk, Path Entry, Help) with backdrop and `Esc` close instead of opening Help.
- **`.milk` partial preset merging and persistence:** `parse_milk` tracks which settings were present so `visual_apply_preset` merges only present fields onto current `VisualSettings`; visual settings persist in `config.txt` under `vis_*` keys with round-trip tests.
- **Playlist reorder and selection invariants:** `Playlist.move_selected_step` permutes all five parallel arrays together (`Opt+Up`/`Opt+Down` on Playlist) and remaps `loaded_ix`; `select_range` updates cursor and range selection and reveals; `select` reveals off-screen rows; scrollbar thumb dragging maps 1:1 using proportional thumb travel; `j`/`Ctrl+J`/`Cmd+J` jump shortcuts work on EQ and Playlist too; `Cmd+O` Open dialog accepts both audio files and playlists.
- **Visual refinements:** EQ response curve moved into authentic recessed dark header graph box (`[86,17,114,19]`) matching base-2.91 layout; Main Windowshade chrome unified with dark slate + gold strips and 3 exact-position vector-icon bevel buttons; EQ title ink brightened; `ON`/`AUTO` label vertical ink center measured at 0.00 px offset; playlist selected/total time box centered.

### Packaging & tests

- Version `0.1.1` (`CFBundleVersion` `2`), `LSMinimumSystemVersion` `15.0`, `CFBundleDocumentTypes` limited to supported formats (Ogg/Opus removed since AudioToolbox does not decode them here), clean temporary `iconutil` build directory, obsolete root `main.blood`/`package.blood` removed, EQ asset scripts moved to `tools/`.
- Test count expanded from **109** to **172** workspace tests; full suite passes uncached under AddressSanitizer (`178/178 executed`, 0 sanitizer errors).

## 0.1 — Initial macOS preview (2027-01-01)

First packaged GitHub pre-release (`v0.1`), universal `arm64` + `x86_64` `.app` bundle for macOS 15.0+.

### Added

- Classic Spectrum analyzer ported from Winamp `draw_sa` geometry and `VISCOLOR` palette (19 bars, 16-level ramp, grey gravity peaks, instant attack/smooth falloff, narrow-band FFT bridging).
- Classic oscilloscope with phosphor palette curve `|v/2 - 4| + 18` and Line, Solid and Dots styles; `vismode` and `oscstyle` persisted in `config.txt`.
- Visualizer controls: `O` cycles Spectrum → Oscilloscope → Off; LCD click cycles all three; `1`/`2` select Spectrum/Oscilloscope directly; BOLT toggles Spectrum ↔ Oscilloscope.
- WAV uncompressed bitrate fallback (`rate × channels × bits`) verified at `1411 kbps` / `44 kHz` / `STEREO` on 44.1 kHz stereo WAV.

### Fixed

- Visualizer bars previously read an unfed private spectrum array (levels always zero); now fed from live audio worker FFT levels and PCM wave messages.
- Narrow low band 1 (`54.0–72.8 Hz`, between 43.07 Hz and 86.13 Hz FFT bins) previously stayed permanently zero; bracketing FFT bins now bridge it.
- WAV durations divided by source sample rate instead of the 44.1 kHz frame base (22.05 kHz WAV durations showed doubled); now use `frames_441_to_ms`.
- Pixel-exact SHUFFLE, REPEAT, EQ, PL and EQ `ON`/`AUTO` bevels, lamp wells, loop icon and calibrated label positions; later set to bold font per maintainer direction.
- LED green colours audited across all windows: neon `(0, 255, 0)` on-states, olive `(16, 90, 0)` off-states, non-teal LCD off-lamp and original `(0, 226, 0)` playlist clock.
- Jump-to-Time input `u64` overflow trap (`parse_jump_time` overflow on huge numbers) fixed with upper bounds and regression tests.

### Packaging

- `packaging/build_app.sh` removes stale `.app` contents before building and copies only runtime SVG chrome.
- `Info.plist` set to version `0.1` and `LSMinimumSystemVersion` `15.0`.
- Public README with screenshots, verified controls, configuration reference and documented known limitations.
