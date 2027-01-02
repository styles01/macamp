# Changelog

All notable changes to MacAMP are recorded here.

## Unreleased on `main` — MilkDrop GPU visualizer, local batch converter and Main window fixes (2027-01-02)

Everything in this section is merged on public `main` (`25b124d` and earlier) and **not yet in a tagged GitHub release zip** (`v0.1` and `v0.1.1` prebuilt downloads predate the MilkDrop visualizer). Build from source with `./packaging/build_app.sh` to run it.

### Added — MilkDrop native Metal visualizer

- **Separate native Metal visualization window:** `MacAMP Visualization` is a standard titled macOS `NSWindow` (default 640×480 pt, min 320×240 pt), resizable by corners and supporting native fullscreen (`F`, `Enter`, double-click; `Esc` exits fullscreen without closing; `Alt+V` closes only Vis). Opened via `Alt+V`, main titlebar menu `VISUALIZER`, or `--vis` CLI flag; `viswin` and `vis_idx` persist in `config.txt`.
- **`visgpu` Metal engine (`visgpu/mac/`):** native Metal ping-pong feedback framebuffers, output snapshot textures, pipeline cache per preset, multi-folder merge scanning with duplicate-name dedup, and a C EEL interpreter (`eel_vm.c`) for MilkDrop `init`, `per_frame`, `per_vertex` (`per_pixel`) and custom wave/shape scripts with standard MilkDrop variables (`time`, `bass`, `mid`, `treb`, `bass_att` etc., `q1`–`q32`, `t1`–`t8`, `value1`/`value2`, `sample`, `rad`/`ang`, `bspectrum`, `blur*` etc.).
- **Official blur and rendering semantics:** 6-pass separable Gaussian blur pyramid (long horizontal taps + short vertical taps with normalized weights summing to 1, `edge_darken` on `blur1`, `GetSafeBlurMinMax` progressive `fscale`/`fbias`, final `[min,max]` range stored per blur target); `LoadPerFrameEvallibVars` non-motion preset variable resets every frame before per-frame EEL (`wave_r`/`wave_g`/`wave_b`, flags, `echo_*`, `blur*`, motion defaults); official C++ custom shape fan geometry (center `(r,g,b,a)` to rim `(r2,g2,b2,a2)`, `m_fAspectY` x scaling, `tex_ang`/`tex_zoom` UVs) and built-in wave/oscillator overlays.
- **HLSL → GLSL → Metal shader translation:** `milk_to_frag.py`, `hlsl_expr.py`, `glsl_to_msl.py` and `prebuild_msl.py` translate MilkDrop `shader_body` HLSL (`warp_shader` and `comp_shader`), EEL and scalars to standalone `.frag` + `.json`, then deterministic Metal `.metal` passes (pure Python 3 standard library — no `pip` dependencies). Includes HLSL non-square matrix types (`float2x3`, `float3x2` etc.), row/column `mul` linear algebra, `static` local/global initializer semantics, and Metal compiler fixups.
- **High-rate stereo audio analysis:** 1024-frame PCM ring on the audio worker emits coalesced `Told.Vis` packets at ~45 Hz carrying 128 L/R log-spaced spectrum bands (35 Hz–16 kHz) and 256 L/R waveform samples per channel. Feeds the engine `audio` texture (R = wave L, G = spectrum, B = wave R) and EEL `value1` (L) / `value2` (R), honoring `bspectrum`.
- **Preset browser, crossfade and HUD:** `Tab` / `M` or the `PRESETS (M)` vector button opens an in-window scrollable browser (arrow/page keys, `Enter` or click to load, `Esc` closes unchanged, backdrop modal). Preset switches animate a smooth **0.85 s crossfade** and display a **~2.5 s preset-name HUD banner**.
- **6 original redistributable presets:** bundled in `assets/presets/` (Aurora Mandala, Crystal Feedback Lattice, Liquid Plasma Chorus, Neon Spectrum Tunnel, Prismatic Fractal Bloom, Starlight Vortex) and copied into `MacAMP.app/Contents/Resources/assets/presets`.

### Added — Batch `.milk` / `.frag` converter and in-app import

- **Batch CLI (`tools/import_milkdrop.py`):** accepts one or more `.milk` files, standalone `.frag` GLSL files, and folders (recursive, case-insensitive `.MILK`). Writes `.metal` + `.json` pairs to `~/Library/Application Support/MacAMP/Presets/Metal` by default (scanned first by the visualizer). Flags: `--out DIR`, `--limit N`, `--keep-frag`, `--overwrite`, and `--verify` / `--jobs N` (parallel `xcrun metal -c` compile check of every pass).
- **Collision-safe output naming:** duplicate basenames from different folders or pre-existing `.metal` presets in `--out` get parent-folder suffixes (`Preset (Folder)` / `Preset (Folder 2)`) unless `--overwrite` is passed, so batch imports do not clobber existing presets. Emits `MACAMP_IMPORTED_BASE=<name>` per imported preset.
- **Double-click Mac wrapper (`tools/import-milkdrop.command`):** opens a native macOS folder picker when double-clicked (or forwards arguments from Terminal) and runs the converter — bundled along with all 5 Python modules and recipe inside `MacAMP.app/Contents/Resources/tools/milkdrop/` (recipe also copied there as `README.md`). No Xcode or Python packages needed for conversion itself.
- **In-app `.milk` / `.frag` import:** `OPEN` button in the Visualization window topbar or `O` key opens a native multi-select file dialog (`allowed_extensions = ["milk", "frag"]`). Drag-and-drop of `.milk` / `.frag` files onto the Visualization window is routed by window title in `hostkeys.m` to a dedicated thread-safe vis drop queue (audio files dropped on Vis still go to the playlist). Both paths convert via `mvg_c_import_preset` (`NSTask` running clean `python3` with `PYTHONPATH`/`VIRTUAL_ENV` stripped and a 30 s timeout), rescan the library, **select the newly imported preset by exact reported base name**, and show import status in the HUD.
- **License-clean distribution:** Winamp / MilkDrop factory `.milk` presets and converted copies are **not** committed to the repository or shipped in `.app` bundles. Conversion is strictly local on each user's machine.

### Fixed — Main window UI and analyzer bugs reported in live use

- **LCD analyzer / oscilloscope going black ~once per second:** root cause was `tick_step` running from `pump_ui`/`Poll` on every main-loop wake with a hardcoded 83 ms decay step while `sa_tick` zeroed `sa_target` on any drain without a fresh FFT packet. Fixed with monotonic real elapsed `dt_ms` (clamped to 120 ms), `marquee_ms` advanced by real `dt_ms`, HUD countdown on real `Msg.Tick` only, and smooth ~22 px/s falloff on non-fresh frames without zeroing `sa_target`. Verified by pump-storm and deterministic 2 s 16 ms-step tests.
- **Clutterbar buttons left of osc added and redesigned:** ported Winamp's 5-button clutterbar at exact global `(10,22,8,43)` with official `Ui.cpp` hit bands (`x=11..19`, pitch 8 px). After an adversarial UX review scored backplate chips **2/10**, replaced them with **borderless vector icons etched on the LCD dot matrix** (hamburger menu, pointed open-legged `A`, dot-separated lowercase `i`, closed 5×5 square, 3 spectrum bars; 22 rects / 44 triangles, transparent canvas over `main.svg` dot grid, slate-silver `#5A6A80` idle / `#A8C0D8` latched inks, fully transparent 9 px-wide hit targets). Buttons open Options menu, toggle Always-on-Top window level (`aot` persisted in `config.txt`), open a Track Info modal, toggle Double Size and cycle LCD visual mode.
- **Volume slider thumb at 100%:** thumb is now drawn as a native laid-out quad overlay (`draw_slider_thumb_native`) over the groove/fill canvas (`paint_slider_track`), immune to canvas primitive-cache drops, with `blocks_input: false` so drags pass straight to the slider.
- **Text ticker only half used:** `marquee_of` hardcoded a 21-character slice (~95 pt inside a ~152 pt box), leaving the right ~40% of the ticker empty. Raised window to 32 characters so slices fill the ticker width and scroll on real elapsed time.
- **Mini-panel (Windowshade) hard to exit:** both non-close gold buttons now route to `Msg.Shade` (middle square no longer triggers `DoubleSize`), double-clicking the mini strip unshades via `titlebar_shade_reply`, `Enter` unshades alongside `Esc`/`Space`/backtick, and `window_shade` hit button is wired to `Msg.Shade`.
- **Clutterbar placeholder artifacts:** removed stale `#333C49` placeholder ticks at `x=14` from `assets/skin/vector/main.svg`; corrected stale pitch and color GD numbers in `docs/winamp-audit/03-ui-skin-windows.md`.

### Fixed — Metal engine and C/MSL ABI bugs found during fidelity work

- **Bow-tie triangles across custom geometry:** C `GVert` was 36 bytes while MSL `GVert` (`float4` aligned to 16 bytes) is 48 bytes; Metal vertex shader read shifted memory after vertex 0. Fixed with explicit padding, `_Static_assert(sizeof(GVert) == 48)` and `GEO_CHUNK_VERTS = 84` (`84 × 48 = 4032 B < 4 KB` `setVertexBytes` limit, multiple of 3). Eliminated giant slivers across presets.
- **Blur whiteouts (`Cosmic Dust 2`) and blob shading (`Reaction Diffusion`):** replaced non-unit-weight cross blur with official unit-weight separable pyramid; added 36-vs-48 struct and custom-shape fan fixes.
- **Metal compile rate:** raised local 558-preset library from partial custom pass coverage to **558/558 presets (1116/1116 shader passes) compiling both custom Metal warp and composite directly** (`xcrun metal` verified).

### Tests and docs

- Workspace `blood test` suite: **201/201 passing** on `main` (`app` 150, `sound` 43, `visgpu` native GPU tests 3, `plugins` 5). New native tests verify crossfade pixel math and end-to-end `.milk` + `.frag` conversion → scan → Metal compile → non-black render. New Scene/UI tests verify clutterbar exact rects and click/input routing, 32-char marquee width, volume thumb positions at 50%/100% across rebuilds, shade exit paths and SA pacing stability. C NSPasteboard unit test verified vis-only drop filtering.
- Added `docs/milkdrop-import.md` (converter recipe, flags, preset scan order and license notes), expanded `README.md` (public visibility, correct `v0.1.1` download URLs, MilkDrop visualizer guide and batch porting section), and updated `tools/import_milkdrop.py` help strings.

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
- Test count expanded from **109** to **172** workspace tests; full suite passes uncached under AddressSanitizer (`180/180 executed`, 0 sanitizer errors).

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
