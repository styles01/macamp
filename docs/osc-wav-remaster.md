# Classic Visualizer & WAV Remaster

## Spectrum analyzer (exact Winamp `draw_sa.cpp` + `VISCOLOR.TXT` model)
- **Geometry:** 19 vertical bars of 3 px width on a 4 px pitch across the 76×16 field (`x = 0, 4, …, 72`), bottom row at local `y = 15` (global LCD `y = 58`), 15 bar levels tall (`y = 58` up to `y = 44`), 1 px black gap above the blue dotted axis at `y = 60`.
- **Palette (base-2.91 `VISCOLOR.TXT`):**
  - Dot grid `(24, 33, 41)` `#182129` (palette index 1).
  - Bar row `k` above the bottom uses palette index `16 - k` (`k = 0..14`): bottom `(41,148,0)` up through lime `(148,222,33)` to orange/red `(206,41,16)` / `(239,49,16)` at full scale.
  - Grey peaks in palette 23 `(150,150,150)` hang for ~110 ms then fall with accelerating gravity, never dropping below the bar top.
- **Dynamics:** instant attack on rising FFT levels, smooth classic falloff (~22–30 px/s). 20 FFT band levels from `band_levels` feed the 19 bar engine with instant attack and peak-lift.
- **Canvas budget:** one 4×16 canvas per bar (`paint_spec_bar`), max 16 `vector_fill` rects = 32 `tri_solid` triangles per canvas (well under the 128-triangle budget).

## Oscilloscope (`config_sa == 2` port)
- **Samples:** 75 live PCM samples from zero-crossing-triggered `scope_waveform` (`s.sa_wave`), gain 30 so music fills the scope, `v = clamp(round(sample*30 + 7.5), 0, 15)`, local `y = 15 - v`.
- **Phosphor palette:** index `c = |v/2 - 4| + 18` over `VISCOLOR` 18 `(255,255,255)` down to 22 `(148,156,165)` — bright white near zero crossings and softer silver-grey at peaks.
- **Three authentic styles:**
  - Line (default): connected polyline segments with per-sample phosphor colors (`paint_classic_osc`, ≤75 strokes < 256 budget).
  - Solid: vertical stems from the centre line with amplitude-weighted colors.
  - Dots: crisp 1×1 square pixels rendered by `paint_classic_osc_dots_range` across two 38-column canvases (76 triangles each < 128).

## Controls & persistence
- Clicking the LCD analyzer area cycles **Spectrum → Oscilloscope → Off**.
- `O` cycles Spectrum → Oscilloscope → Off.
- `Shift+O` cycles oscilloscope style (Line → Solid → Dots) and shows oscilloscope.
- BOLT button toggles Spectrum ↔ Oscilloscope.
- `1`–`4` select Bars, Scope, Wave, Plasma directly.
- `vismode` (0=Bars, 1=Osc, 2=Off) and `oscstyle` (0=dots, 1=line, 2=solid) persist in `config.txt`.

## Pipeline fix that was hiding the visuals
Previously `drain` pushed FFT levels into `s.spectrum`, while the visualizer canvas read `s.visual_frame.levels` from a separate private `Spectrum` inside `Visual` that production never fed (`levels` were always 0). Also `.Wave` updates were overwritten by decoupled `visual_tick` snapshots. The new engine reads `s.sa_level` / `s.sa_peak` and `s.sa_wave`, which `drain` and `Tick`/`Poll` update from the live `.Levels` and `.Wave` audio messages.

## WAV deep pass
- **Duration:** `frames_441_to_ms(frames)` converts native-rate-resampled 44.1 kHz frames (`sound.File.length`) to milliseconds (`frames * 1000 / 44100`). Previously both `load` and `add_valid_paths` divided by `s.rate` (22050), doubling WAV lengths. Seek math uses the same 44.1 kHz frame base (`frame_at(ms)` and `sm_file_seek` `our_step`/`native_step`).
- **Bitrate readout:** PCM WAV reports `0` from `kAudioFilePropertyBitRate`; `wav_bitrate_bps(rate, channels, bits, compressed_bps)` computes uncompressed bitrate `rate × channels × bits` whenever the decoder returns 0, applied in `load` and every worker `Position`/`Seek`/`Play`/`Stop` message. Verified live on a 44.1 kHz stereo WAV: LCD reads `1411 kbps` and `44 kHz`.
- **Stereo/mono LEDs:** stereo WAV drives `channels = 2` → STEREO lamp green and MONO grey; mono WAV lights MONO. Verified on live screenshots.
