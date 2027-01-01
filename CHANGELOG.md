# Changelog

All notable changes to MacAMP are recorded here.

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
