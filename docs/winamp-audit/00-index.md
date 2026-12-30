# Winamp → MacAMP feature audit

Generated from the real Winamp community tree at `/Volumes/1TBSSDClawd/winamp-source`.
Target: MacAMP, Blood 0.0.25, `/Users/clawdio/workspace/macamp`.

## Read in this order

1. [01-core-audio.md](01-core-audio.md) — 87 features. Decoding, output, DSP, EQ math, metadata, streaming, CD, gapless, ReplayGain.
2. [02-library-playlist.md](02-library-playlist.md) — 100 features. Playlist model/UI, media library, local DB, Gracenote, history, bookmarks, queue, services.
3. [03-ui-skin-windows.md](03-ui-skin-windows.md) — ~90 features. Main/EQ/PL/Video/Library windows, docking, shade, menus, prefs, skin engine, fonts, cursors, shortcuts.
4. [04-visualization-graphics.md](04-visualization-graphics.md) — 42 features. Spectrum, scope, waveform, VU, AVS, MilkDrop, NSEEL, presets, overlay text, classic skin graphic language.
5. [05-plugins-platform.md](05-plugins-platform.md) — 43 features. Plugin ABIs, services, auth, agent/tray, installer, localization, settings persistence, macOS integration risks.
6. [06-adversarial-technical-review.md](06-adversarial-technical-review.md) — score **72/100**. 38 line claims spot-checked; 30 exact. Five S1 blockers.
7. [07-adversarial-design-review.md](07-adversarial-design-review.md) — score **43/100**. Five Criticals; 24-row contradiction matrix; 22 surfaces × 9 states coverage.

Total enumerated: **362 features**.

## Must-fix before any build

- **Licence:** Winamp Collaborative License §5 forbids distributing modified versions and forking. Pixel-exact copies of `MAIN.BMP`, `PLEDIT.BMP`, and the AVS palette are not shippable. Redraw from measurements; do not ship Winamp assets.
- **One canvas authority:** docs disagree between 1×, 1.5×, 2×, 4×. Shipping truth is `app/ui.blood:826 scale: 1.5` with `app/main.blood:175 413×174`. Define one logical canvas and one integer raster factor.
- **Marquee:** one speed only. `main_command.cpp:382` + `Ui.cpp:1160` = **25 px/s** (200 ms).
- **Analyser:** one implementation only. `draw_sa.cpp:140/165` = **19 bars × 3 px + 1 px gap** for the classic in-window analyser; doc 04's 75-band producer is a separate visualizer path.
- **Pause blink:** `ui_drawtime` clears all five digit cells at 1 Hz (`Ui.cpp:1024`, `main_timer.cpp:70-79`); it is not a colon blink.
- **Playlist selection:** pick one spec. White on `#0000BC` is the only one that meets contrast; do not mix the three docs.
- **State model:** define hover, pressed, disabled, focus, empty, error, loading, playing, selected for all 22 surfaces. Classic sheets have zero disabled art; the derivation rule is missing.
- **Sequencing:** five incompatible phase vocabularies. Use 06's proposed 9-step ladder.

## Current app defect still open

`app/panels.blood` playlist action labels render in the titlebar rather than over the ADD/REM/SEL/MISC/OPTS buttons. This is a layout bug, not a design decision. Fix before the playlist can be called wrapped.
