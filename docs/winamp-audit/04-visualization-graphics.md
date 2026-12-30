# 04 — Visualization & graphic language: Winamp 5.x source audit → MacAMP port plan

Audit target: `/Volumes/1TBSSDClawd/winamp-source` (Nullsoft Winamp 5.8-era community source, read-only).
Port target: MacAMP, native macOS player in Blood 0.0.25 at `/Volumes/1TBSSDClawd/workspace/macamp`
(`app/` UI in Blood; audio worker in `app/state.blood` over `sound/`).

Scope of this document: the spectrum analyzer, oscilloscope, waveform, VU/meters, AVS,
MilkDrop 2, NSEEL, the visualization plugin contract, preset formats, overlay text,
transitions, and the classic-skin graphic language that the visuals are drawn *into*.

Out of scope here (see the sibling audits): core audio/DSP (`01-core-audio.md`),
library/playlist (`02-library-playlist.md`), video decoding, the Wasabi widget toolkit
internals, installer, Gracenote/online services.

---

## 0. Conventions

**Refs.** `Src/…:line` or `Src/…:line-line` is relative to the source root and points at the
declaration, the exact statement, or the branch being described. Where a behaviour spans
files, every load-bearing file is cited. Nothing here is inferred from a filename; if a
claim has no ref it was not verified and is marked as an open question (§8).

**Verdicts.**
- `PORT` — implement in MacAMP (this phase or a named later phase).
- `DEFER` — real feature, correct eventually, not now; reason given.
- `REJECT` — deliberately not ported; reason given (platform, licensing, or design conflict).

**MacAMP baseline assumed (verified in this checkout, not guessed).**
- `app/state.blood:3-24` — `Order`/`Told`. `Told.Levels{levels:[f64;20]}`,
  `Told.Wave{wave:[f64;78]}`, `Told.Position{ms,rate,kbps}`, `Told.State{playing}`.
- `app/state.blood:229` — the worker reads **4096 frames per `sound.File.read`**, then
  computes `band_levels` (`:271`) and `scope_waveform` (`:273`) once per block and emits
  `Levels` + `Wave`. 4096 frames @ 44.1 kHz = **92.9 ms → 10.8 Hz** visual data rate.
- `app/spectrum.blood:8-17` — `BANDS=20`, `WINDOW=1024`, Hann, 20 log bands 40 Hz–16 kHz,
  `BAR_PX=20`, `SCOPE_POINTS=78`, `TICK_MS=83` (12 Hz UI tick).
- `app/spectrum.blood:120-130` — `band_levels` = 60 dB range at 3 dB/px.
- `app/spectrum.blood:158-170` — `scope_waveform`: 78 points, rising zero-crossing trigger.
- `app/spectrum.blood:188-218` — `Spectrum.push`/`decay`: 500 ms peak hold, 60 px/s fall.
- `app/visuals.blood:10-64` — `VisualMode{Bars,Scope,Wave,Plasma}`, `VisualFrame`
  with `levels[20]`, `peaks[20]`, `wave[78]`, `plasma[128]`, `bass/mid/treble`, colours.
- `app/visuals.blood:242-425` — `parse_milk` / `visual_apply_preset`: **parses** `.milk`
  scalars and keeps EEL/HLSL as text; nothing is executed.
- `app/skin_vector.blood:83-141` — `paint_visualizer`: the 76×16 classic field, 20 bars at
  4 px pitch (3 px wide), phosphor ramp, 1 px cap, scope/wave variants.
- `app/ui.blood:409-419` — `paint_stereo_meter`: four **static** bars; decorative, not a VU.
- `app/on.blood:535-544` — `Msg.Tick` pushes levels with `TICK_MS=83`, then `visual_tick`.

**The two numbers that decide this whole plan.**
1. Winamp's visualization contract is **576 bytes per channel** of both spectrum and
   waveform (`Src/Winamp/VIS.H:19-20`). The classic in-window analyzer uses **75 bands**
   and **75 scope points** (`Src/Winamp/classic_vis.cpp:233`, `:59`).
2. MacAMP today carries **20 bands** and **78 points**, produced at **10.8 Hz**, drawn at
   **12 Hz**. Winamp produced plugin vis data at **~76.6 Hz** (one 576-frame block,
   `Src/Plugins/Input/in_mp3/DecodeThread.cpp:308-320`) and repainted the classic analyzer
   at **~38 Hz** (`Src/Winamp/SA.cpp:17,222`).

Every port decision below is downstream of those two facts.

---

## 1. How Winamp's visualization stack actually works

### 1.1 Four independent visual surfaces

```
                     ┌──────────────────────────────────────────────┐
 decoded PCM ───────►│ Viz()  (in_mp3/DecodeThread.cpp:308)          │
 (576 frames @ a    │  SAGetMode()      → classic mode 0/1/2/3     │
  time)             │  VSAGetMode()     → plugin channel counts    │
                     └───────┬───────────────────────┬──────────────┘
                             │                       │
             sa_addpcmdata() │                       │ vsa_addpcmdata()
        (classic_vis.cpp:287)│                       │ (VIS.cpp:679)
                             ▼                       ▼
        ┌────────────────────────────┐   ┌───────────────────────────────┐
        │ SABuffer 512-pt Hann,      │   │ 512-pt FFT → 256 bins →       │
        │ 256 hop → 75 bands,        │   │ 576 bytes, log/16, interleaved│
        │ 75 scope pts, 2 VU bytes   │   │ ring buffer keyed by timestamp│
        │ (SA.cpp ring, 172 FFT/s)   │   │ (vsa_* , ~76 Hz)              │
        └───────────┬────────────────┘   └──────────────┬────────────────┘
                    │                                   │
        ┌───────────▼───────────┐          ┌────────────▼─────────────────┐
        │ bivis_thread          │          │ vis_thread                    │
        │ SA.cpp:201, draws at  │          │ VIS.cpp:319, Render() at      │
        │ 76/config_saref fps   │          │ 1/delayMs, latencyMs lookahead│
        └───────────┬───────────┘          └────────────┬─────────────────┘
                    │                                   │
        ┌───────────▼───────────┐          ┌────────────▼─────────────────┐
        │ draw_sa → 76×16×8bpp  │          │ vis DLL (NSFS / AVS / MD2 /   │
        │ DIB, viscolor.txt     │          │ any third-party) in its own   │
        │ palette, blitted to    │          │ window or the vis drawer      │
        │ main / pl vis window   │          │ (IPC_SETVISWND, VIS.cpp:794)  │
        └───────────────────────┘          └───────────────────────────────┘
```

They are *separate* features that merely share the PCM. The classic analyzer is not a
visualization plugin; it is part of the main window's skin drawing. A plugin vis *replaces*
it when running (`Src/Winamp/SA.cpp:235`: `(!config_disvis || !vis_running())`).

### 1.2 The plugin contract (`Src/Winamp/VIS.H`)

| Field | Ref | Meaning |
|---|---|---|
| `sRate`, `nCh` | `VIS.H:10-11` | host fills; MD2 ignores `nCh`, always assumes 2 (`Src/Plugins/Visualization/vis_milk2/vis.cpp:264`) |
| `latencyMs` | `VIS.H:12-13` | "latency from call of RenderFrame to actual drawing"; host adds it to the output clock when picking data (`VIS.cpp:389`) |
| `delayMs` | `VIS.H:14` | sleep between Render calls (`VIS.cpp:439`) |
| `spectrumNch`, `waveformNch` | `VIS.H:17-18` | how many of the 2 channels the plugin wants |
| `spectrumData[2][576]`, `waveformData[2][576]` | `VIS.H:19-20` | the data |
| `Config/Init/Render/Quit` | `VIS.H:22-25` | lifecycle; `Render` returns non-zero to end |

Version gate: `VIS_HDRVER 0x102` when the header is requested with the host HWND, else
`0x101` (`VIS.H:42,48`); the 1.02 change is only "pass Winamp's main hwnd so bundled
plugins can localise" (`VIS.H:52-58`).

The *drawer* is a host feature, not part of the plugin ABI: a plugin creates its own child
window, then announces it with `IPC_SETVISWND`, and the host relocates it into the vis
drawer, forwarding `ID_VIS_NEXT/PREV/RANDOM/FS/CFG/MENU` as `WM_COMMAND`s
(`Src/resources/SDK/wa5vis.txt:5-64`). Winamp Modern's drawer is the Wasabi container
`guid:{0000000A-000C-0010-FF7B-01014263450C}` with a button strip
(`Src/resources/skins/Winamp Modern/xml/vis.xml:1-3`, `xml/vis-normal.xml:1-58`).

### 1.3 The 576-byte spectrum: exactly how a band is computed

`vsa_addpcmdata` (`Src/Winamp/VIS.cpp:679-790`):

1. `FillRealSamples` (`VIS.cpp:643-677`) takes **only the most significant byte** of each
   sample (`VIS.cpp:651-653` comment: "we only end up with 6 bit data anyway"), mono-sums or
   de-interleaves, applies a one-pole **DC filter** `y = x - x1 + 0.99*y1` (`VIS.cpp:664-667`),
   then a 512-point **Hann** window (`VIS.cpp:676`).
2. `fft_9` → `nsutil_fft_Forward_F32R_IP` on a cached 512-point real transform
   (`Src/Winamp/FFT.cpp:18-28`).
3. Magnitude `sqrt(re²+im²)/16`, clamped to 255 by the branch-free `FASTMIN`
   (`VIS.cpp:729-732`).
4. Two bytes per bin: the **average of this and the previous bin**, then the raw value
   (`VIS.cpp:733-736`); 256 bins → 512 bytes, then a decaying tail `la/=2` fills to 576
   (`VIS.cpp:738-742`).
5. Waveform: 576 raw signed bytes per channel, mono-mixed when `waveformNch==1`
   (`VIS.cpp:754-786`), duplicated when mono input and stereo requested (`VIS.cpp:748-752`).

So a plugin's "spectrum" is a **256-bin linear-magnitude, log-free, 8-bit** array padded to
576 — deliberately not dB, not octave-spaced. Plugins that want octave bands do their own
mapping (MD2 does, see §2.5). This is why the classic analyzer's 75-band mapping exists
in a *different* file with a *different* FFT (`classic_vis.cpp`) — same audio, two
incompatible analyses.

### 1.4 Timing, latency and timestamp matching

- The classic path FFTs every **256 samples** (50 % overlap) and stamps each result
  `ts += MulDiv(256,1000,_srate)` = 5.8 ms (`Src/Winamp/classic_vis.cpp:339`,
  `SABuffer.h:4`, `SABuffer.cpp:75-80`) → **172 analyses/s**.
- The plugin path FFTs once per decoded 576-frame block (`in_mp3/DecodeThread.cpp:318`
  passes `576 * sampleFrameSize`), i.e. **76.6 analyses/s** — which is why the shipped
  `sa_fps` constant is 76 (`SA.cpp:17`).
- Consumers do **nearest-timestamp lookup**, not "latest": `vsa_get(timestamp)` scans the
  ring and breaks once it is within 200 ms (`VIS.cpp:565-602`); `sa_get` accepts within
  400 ms and otherwise draws an idle animation (`SA.cpp:125-143`). The vis therefore shows
  the audio that is *audible now* (`in_mod->GetOutputTime()+latencyMs`, `VIS.cpp:389`),
  not the audio the decoder just produced.
- Repaint rate is independent and configurable: `config_saref` 1–4 divides the redraw
  (`SA.cpp:222-228`), labelled 70/35/18/9 fps (`Src/Winamp/options_classic.cpp:137-143`).

---

## 2. Feature inventory

Each entry: name → refs → rendering technique → data inputs → performance constraints →
MacAMP port plan → verdict → `GD:` graphic-design spec.

### 2.1 Classic in-window spectrum analyzer

#### VIS-01 — 75-band spectrum analyzer, single size (the canonical Winamp look)
- **Refs:** `Src/Winamp/classic_vis.cpp:212-281` (analysis), `Src/Winamp/draw_sa.cpp:138-186`
  (drawing), `Src/Winamp/draw.cpp:368-443` (palette), `Src/Winamp/SA.cpp:201-254` (thread).
- **Technique:** 8-bit buffer of 76×16 px, `specData` DIB (`draw.cpp:437-442`). 75 bars in
  4 px groups: each displayed bar averages **4 adjacent bands** (`draw_sa.cpp:143-149`),
  and every 4th column is skipped (`draw_sa.cpp:165`) so the visible bar pitch is 4 px with
  a 1 px gap. Bar fill writes **one palette index per row**, the index *decreasing* as the
  bar rises (`t-y`, `draw_sa.cpp:167-171`) so the colour ramp runs bottom-green → top-red.
  A per-bar decay floor in 1/16-row units (`bx[x] -= dbx`, `draw_sa.cpp:152-154`, with
  `bx = v<<4` at `:153`) gives the characteristic slow "slide back" instead of an instant
  snap: at the default falloff the floor is `12/16` of a row per repaint.
- **Data:** `sa_get(now, mode=1, data)` → 75 unsigned bytes, 0..15 usable
  (`SA.cpp:238-246`; values are clamped at 15 in `draw_sa.cpp:151`).
- **Perf:** 76×16 = 1216 writes per frame, 38 fps, one palette lookup per pixel — trivial
  even on 1997 hardware; the cost that mattered was the 512-point FFT at 172 Hz, which is
  why it got its own `THREAD_PRIORITY_HIGHEST` thread (`SA.cpp:205`).
- **MacAMP plan:** replace `paint_visualizer`'s 20-bar block
  (`app/skin_vector.blood:110-140`) with a 75-band path. Because the panel is 76 px wide,
  port the *same* geometry: 75 bands → 4-band average → 19 drawn bars at 4 px pitch is the
  source's own reduction; but MacAMP's 76×16 field can afford 1 px bars, so the better
  port is **75 bands, 1 px per band, no 4-bar averaging** (see GD-01 for why this is a
  deliberate divergence). Requires a 75-band producer: add
  `Told.VisBands{bands:[f64;75]}` to `app/state.blood:20-25` computed by a new
  `macamp.band_levels75` in `app/spectrum.blood` (1/12-octave edges per
  `classic_vis.cpp:209-211`), and keep `Told.Levels[20]` for the compact/plasma path.
- **Verdict:** `PORT` (phase 2).
- **GD-01:** composition — 76×16 field inside the 275×116 window at the classic (24,43)
  origin, 0 px gutter, no border (the skin art supplies the recess). Palette — exact
  Winamp default ramp, bottom→top: 17 `#188408`, 16 `#299400`, 15 `#319C08`, 14 `#39B510`,
  13 `#32BE10`, 12 `#29CE10`, 11 `#94DE21`, 10 `#BDDE29`, 9 `#D6B521`, 8 `#DEA518`,
  7 `#C67B08`, 6 `#D67300`, 5 `#D66600`, 4 `#D65A00`, 3 `#CE2910`, 2 `#EF3110`
  (`draw.cpp:373-388`); background `#000028` (sampled from `MAIN.BMP` vis region, dominant
  colour 265/1216 px), dot grid `#181829` (`draw.cpp:372`). Motion — decay floor `{3,6,12,16,32}` in 1/16-row
  units per repaint at falloff 0–4 (`draw_sa.cpp:22`), i.e. **7.1 / 14.3 / 28.5 / 38 / 76
  px/s** at 38 fps; peak marker falls `3/256` of a row per frame, then accelerates
  ×1.05–1.6 per frame (`draw_sa.cpp:23,182-184`). Typography — none inside the field. States — playing,
  paused (data frozen: `SA.cpp:231`), stopped (`draw_sa(NULL,…)` clears to the dot grid,
  `draw_sa.cpp:93-95` + `SA.cpp:214-216`). 60 fps budget — 1216 px, ≤1 draw call per bar
  segment; 75 `fill` rects + 75 cap rects + 19 grid dots ≈ 170 primitives, well inside a
  1 ms CPU budget. Divergence from Winamp: 75 × 1 px bars read as a *denser* comb than the
  original's 19 × 3 px blocks; keep 3 px blocks if the 1.0 look is the priority.

#### VIS-02 — Spectrum analyzer, double size
- **Refs:** `draw_sa.cpp:344-395` (non-shade), `draw_sa.cpp:428-477` (shade); `draw.cpp:614-624`
  (2× StretchBlt for the whole window).
- **Technique:** same analysis, buffer 76×32; each band occupies 2 px horizontally and each
  level step 2 px vertically (`draw_sa.cpp:370-377`), colour index `t-y/2` so the ramp spans
  twice the rows.
- **Perf:** 4× the pixels of VIS-01 (2432), still trivial; the whole window is redrawn at 2×
  through `mainBM2` (`draw.cpp:616-623`).
- **MacAMP plan:** `DEFER`. MacAMP is resolution-independent vector output
  (`ui.canvas.Ctx`), so "double size" is already implied by the panel scale factor; a
  dedicated 2× mode only makes sense once a classic 1×/2× window toggle exists.
- **Verdict:** `DEFER`.
- **GD-02:** if built, double the pixel grid, not the bar count: 76×32 field, 75 bands at
  2 px pitch, identical palette and decay *per second* (halve the per-frame decay so the
  fall speed in px/s is preserved).

#### VIS-03 — Windowshade spectrum (37 bars × 5 rows)
- **Refs:** `draw_sa.cpp:188-241`.
- **Technique:** 37 bars, each averaging 8 bands (`t=((x)&~3)*2`, `draw_sa.cpp:196`), 5 rows
  tall; level is rescaled `v=(v*5)/15` (`:218`) so 15 source steps map onto 5 rows; ramp
  index `t-(y*15)/5` (`:225`).
- **Perf:** 38×5 = 190 px.
- **MacAMP plan:** `PORT` with the collapsed/shade layout if/when a shade mode ships;
  today MacAMP has no windowshade panel. Track under "not covered" (§7) until then.
- **Verdict:** `DEFER` (blocked on shade mode).
- **GD-03:** 37×5 px, 1 px bands, 1 px gap; palette rows 17..13 only (the 5 lowest ramp
  steps) so the shade strip never turns red; peak markers off (no room).

#### VIS-04 — Classic oscilloscope (single, double, shade) with three "fire" modes
- **Refs:** `classic_vis.cpp:49-71` (`makeOscData`), `draw_sa.cpp:101-136` (single),
  `draw_sa.cpp:243-272` (shade), `draw_sa.cpp:279-342` (double).
- **Technique:** 75 points sampled from a 576-sample block by nearest index
  (`little_block/75`, `classic_vis.cpp:51,62`) — explicitly *no* interpolation ("interpolation
  is too expensive for this use", `:62`), summed to mono and scaled `/8` into ±32
  (`:64-69`). Drawing is a polyline: for each x, the writer fills the vertical run between
  the previous and current sample, in colour `|v/2-4|+18` (`draw_sa.cpp:111`), i.e. the
  near-white oscilloscope ramp 18..22 (`draw.cpp:389-393`) indexes *by distance from
  centre*, so extremes are brightest. `config_safire&3` selects: 0 = points only,
  1 = "fire"/connected (`:123-124`), 2 = solid fill to the baseline (`:132-133`).
  `config_safire>>2` selects the four **wave styles** (dots / lines / solid / …) mirrored in
  the shade branch (`:245,254-270`).
- **Data:** `sa_get(now, 2, data)` → 75 signed bytes.
- **Perf:** ≤75 vertical runs, 16 rows max.
- **MacAMP plan:** `PORT`. `scope_waveform` (`app/spectrum.blood:158-170`) already produces a
  triggered 78-point wave; render it as 75 connected vertical runs in
  `app/skin_vector.blood:89-109` (which today draws either a 1 px dot column per sample or a
  1 px line, hard-coded). Add the three fire modes as `VisualSettings.wave_mode`
  (already exists, `app/visuals.blood:21`, currently only used by the procedural Wave).
- **Verdict:** `PORT` (phase 1 — the smallest visible win).
- **GD-04:** composition — full 76×16 field, baseline at y=7.5, vertical span ±7.5 px,
  1 px stroke, no anti-aliasing (the source writes single bytes). Palette — `#FFFFFF` at the
  extremes falling to `#94A4B5` near the axis (18→22, `draw.cpp:389-393`); a 1 px dim grid
  at `#242337` behind it. Motion — trigger-stabilised, so the trace appears to stand still;
  no decay, no peak hold. Typography — none. States — flat line at baseline when silent
  (data all `0x80` → `(0x80^128)-128 = 0`), frozen on pause. 60 fps budget — 75 line
  segments; batch into one polyline stroke where the canvas allows, else 75 fills ≈ 0.3 ms.

#### VIS-05 — Falling peak markers
- **Refs:** `draw_sa.cpp:161-164,177-180` (single), `:366-388` (double), `:450-471` (shade).
- **Technique:** per-band `t_bx[x]` in 1/256 of a row; on a new max it is set to `v*256` and
  the velocity `t_vx` reset to 3.0; each frame the position decrements by `t_vx` and `t_vx`
  multiplies by `pfo[config_sa_peak_falloff]` ∈ {1.05,1.1,1.2,1.4,1.6} (`:22-23,182-184`).
  The marker is drawn in palette index 23 (`#969696`, `draw.cpp:394`) at
  `specData[base + peak_row*stride + x]`.
- **Perf:** 75 extra writes.
- **MacAMP plan:** `PORT` as `Spectrum.peek`-driven overlay. `peak` already exists and decays
  (`app/spectrum.blood:188-218`), but it falls at a constant 60 px/s after a 500 ms hold —
  the Winamp feel is *accelerating* fall with no hold. Change to velocity×1.05..1.6 per
  frame (equivalent to an exponential fall) behind `VisualSettings` so classic and modern
  can differ.
- **Verdict:** `PORT` (phase 1).
- **GD-05:** 1 px (2 px double-size) horizontal tick, colour `#969696`, no glow, drawn one
  row above the bar top so it never merges with the bar cap; disabled in the 5-row shade.

#### VIS-06 — Idle animation when no vis data
- **Refs:** `SA.cpp:134-143`.
- **Technique:** if the nearest sample is >400 ms away or the mode bit does not match, the
  buffer is zeroed and one pixel (index 15) is walked across 150 positions
  (`data[(sa_pos%150)>=75 ? 149-(sa_pos%150) : sa_pos%150] = 15`) while the "scope" half is
  filled with `7*sin((sa_pos+x)*0.1)` — a bouncing dot plus a slow sine, i.e. the classic
  "not playing yet" life.
- **Perf:** 150 writes.
- **MacAMP plan:** `PORT` — cheap and it is the difference between "dead" and "powered on"
  during a stopped state. Put it in `app/visuals.blood` as a `visual_idle(elapsed)` branch
  used when `s.playing == false` and no track is loaded.
- **Verdict:** `PORT` (phase 1, small).
- **GD-06:** single 1×1 dot at the field's vertical centre in `#41CE10`, sweeping 76 px over
  ~2 s (150 ticks at 76 fps ≈ 2 s), ping-ponging; the sine underneath at 30 % opacity.

#### VIS-07 — Analyzer vs oscilloscope mode switch and refresh divider
- **Refs:** `Src/Winamp/config.h:116-118`, `Src/Winamp/options_classic.cpp:135-240`,
  `SA.cpp:230-238`, `In.cpp:1077`.
- **Technique:** `config_sa` 0 = off, 1 = spectrum, 2 = scope (`options_classic.cpp:209-212`);
  `config_saref` 1..4 → redraw every 1/1..1/4 of the 76 Hz event stream, labelled
  70/35/18/9 fps (`:137-143`); `config_safalloff` 0..4, `config_sa_peak_falloff` 0..4,
  `config_sa_peaks` bool, `config_safire` bitfield (bits 0-1 fire mode, bits 2-3 wave style,
  bit 5 "no 4-band averaging"). Defaults: `sa=1, safire=4, saref=2, safalloff=2, peaks=1,
  peak_falloff=1` (`config.h:116-118`).
- **Perf:** the divider exists purely to throttle `BitBlt` on 1999 GPUs.
- **MacAMP plan:** `PORT` the *semantics* into a `VisualSettings` block, not the bitfield:
  `mode`, `falloff` (0..4), `peak_falloff` (0..4), `peaks`, `fire_mode` (0..2),
  `refresh_hz` (9/18/35/70). Map onto the existing `bars_mode`, `wave_mode`,
  `bars_num_x` fields (`app/visuals.blood:19-37`) and add `falloff`, `peak_falloff`,
  `peaks`. Do **not** port `safire` bit 5 (4-band averaging) — see VIS-01.
- **Verdict:** `PORT` (phase 2).
- **GD-07:** a settings sheet with the same six controls, in the same order as
  `options_classic.cpp:150-180`: refresh (4 stops), falloff (5), peak falloff (5), peaks
  (toggle), analyzer/scope/off (3), fire style (3), wave style (3). Labels copy Winamp's
  wording so muscle memory transfers.

#### VIS-08 — VU meter data service
- **Refs:** `Src/Winamp/vu.cpp:185-237`; ring `vu_add`/`vu_get` `:56-119`;
  `export_vu_get` `:121-131`; call site `classic_vis.cpp:310`.
- **Technique:** per 576-frame block, RMS per channel (`nsutil_stats_RMS_F32`, `:203-204`),
  then a **loudness-tracking** gain: `peak = 0.855*peak + 0.095*rms + 0.5` and
  `rms = 10*rms/peak` (`:206-212`) — an automatic-gain VU, not absolute dB. Squared to
  `rms²`, then asymmetric smoothing: falling `0.2*new + 0.8*old`, rising
  `0.75*new + 0.25*old` (`:219-227`), clamped 0..255. Two bytes out.
- **Data:** 2 bytes, one per channel, at ~76 Hz.
- **Perf:** two 576-tap RMS loops per block.
- **MacAMP plan:** `PORT` the maths into `app/meters.blood` (`pub fn vu(block)->[f64;2]`),
  emit as `Told.Vu{l:[f64;2], r:[f64;2]}` alongside `Levels`. Replace the decorative
  `paint_stereo_meter` (`app/ui.blood:409-419`), which currently draws four fixed bars and
  ignores `s`, with a real two-channel meter.
- **Verdict:** `PORT` (phase 2; data phase 1 since it is cheap).
- **GD-08:** composition — two 3 px-wide columns, 16 px tall, 2 px gutter, right-aligned in
  the classic mono/stereo well (the `MONOSTER.BMP` zone, 27×12 px at the main window's
  bottom-left). Palette — Winamp's own `volcolor`/`monoster` art supplies the gradient; for
  MacAMP use the vis ramp truncated to 8 steps (`#188408`→`#D6B521`) plus `#CE2910` above
  87 %. Motion — attack 40 ms, release 300 ms (derived from `:219-227` at 76 Hz: rise
  coefficient 0.75 → 63 % in ~1 frame, fall 0.2 → 63 % in ~4.5 frames ≈ 59 ms; MacAMP must
  slow the release to look right at 12–60 Hz, see §4.3). Typography — none. States —
  silent = both columns at 0 with the base pixel lit; paused = frozen, not zeroed;
  mono file = both columns identical (source duplicates, `vu.cpp:200-201`). 60 fps budget —
  2 rects, negligible.

#### VIS-09 — `viscolor.txt` palette override
- **Refs:** `Src/Winamp/draw.cpp:396-443`; parser `:398-424`.
- **Technique:** 24 lines of `r,g,b` read from `viscolor.txt` in the skin directory, mapped
  onto a 24-entry DIB colour table; on any missing entry the default table is kept
  (`:425-430`). Index roles: 0 black, 1 dot grid, 2–17 spectrum ramp (2 = top/red),
  18–22 oscilloscope, 23 peak (`:371-394`).
- **Perf:** one file read at skin load.
- **MacAMP plan:** `PORT` as a tiny parser (`app/vispalette.blood`) producing the same 24+
  roles, loaded from `assets/skins/<name>/viscolor.txt`. Map roles onto explicit
  `VisualSettings` colours (`bar_top`, `bar_bottom`, `cap`, `grid`, `peak`, …) rather than
  palette indices, so the vector renderer keeps working.
- **Verdict:** `PORT` (phase 2 — needed for skin-faithful visuals).
- **GD-09:** the file format is the spec: 24 lines, decimal `r,g,b`, one per role. Ship
  MacAMP's default derived from `draw.cpp:371-394` so an unskinned build matches Winamp
  pixel-for-pixel.

#### VIS-10 — Vis drawer (visualization when the main window is closed)
- **Refs:** `Src/Winamp/VIS.cpp:792-838` (`VIS_WndProc`), `draw_sa.cpp:481-515`
  (blit targets), `SA.cpp:234` (drawer eligibility: playlist ≥350 px wide and not shade).
- **Technique:** a separate child window hosts either the classic 76×16 DIB (blitted at
  76×16 or 38×5 in shade) or a plugin vis; it forwards mouse events back to the parent with
  translated coordinates (`VIS.cpp:798-818`) and accepts drops (`:819-821`).
- **Perf:** one BitBlt per frame.
- **MacAMP plan:** `DEFER`. MacAMP is a single-window native app; the equivalent is a
  detached mini-player window. Note it, don't build it now.
- **Verdict:** `DEFER`.
- **GD-10:** if built, the drawer is chrome-free black `#000028`, vis flush to the edges,
  no title, 21 px control strip below (per `vis-normal.xml:1-58` button order:
  fullscreen, previous, next, random + LED).

### 2.2 TinyVis / NSFS fullscreen visualizer

`Src/Plugins/Visualization/vis_nsfs/` — 4 modules registered as one plugin, 8-bit palettized
DirectDraw, `640×480` default, `delayMs=5`, `latencyMs=16` (`Svis.cpp:148-149`).

#### VIS-11 — Fullscreen spectrum analyzer ("Spectrum Analyzer + Oscilloscope" module)
- **Refs:** `_render_analyzer` `Svis.cpp:436-488`; window/palette `:252-388`;
  surface lock/blit `:390-434`.
- **Technique:** the 576-byte plugin spectrum is treated as **400 usable bins**
  (`dpos=(400<<16)/w`, `:448`), horizontally interpolated to screen width with 16.16 fixed
  point (`:457`), then tilted by bin index `l = l*(ipos+40)/80` (`:459`) — a deliberate
  spectral tilt that fattens the top octave. Colour is a palette index built by walking up
  the column and adding `c += 1+hdiv` per row (`:480-485`), so a bar is a *gradient*, not a
  flat colour, and its ramp is re-based with height. Falloff is a per-column floor
  `lv = last[0][x]-falloff*2` (`:454`). Peaks use a second array advancing by
  `peak_falloff` per frame (`:463-475`) and are drawn as index 254.
- **Data:** 576-byte spectrum, mono (`spectrumNch=1`, `Svis.cpp:150`).
- **Perf:** one lock + w×h byte writes per frame at 200 fps cap (`delayMs=5`); the original
  targeted a Pentium.
- **MacAMP plan:** `REJECT` as a fullscreen module; **`PORT` the two ideas** that matter
  and are missing today: (a) the 400-bin → width interpolation with spectral tilt, (b) the
  height-dependent gradient ramp. Both belong in `paint_visualizer`
  (`app/skin_vector.blood:110-140`), where the ramp is currently fixed per 3 px band.
- **Verdict:** `REJECT` (module) / `PORT` (tilt + gradient, phase 2).
- **GD-11:** composition — full-window, 0 margin, bars anchored to the bottom edge, no
  axes, no labels. Palette — module 0 uses `colpoints[0]` six-stop ramp
  `#C80000 #FA0019 #F34105 #EDA307 #FAFA00 #FFFFFF` (`Svis.cpp:67-74`) expanded to 64 steps
  per segment (module 1 uses the 16-step `#221D36 #FB7D00 #FFA042 #F2ED15 #FFFF00 #FFFFFF`
  ramp, `:75-82`). Motion — 8 px/frame falloff at default (`configst.falloff=8`, `:90`),
  peak 8/frame. Typography — 12 px Arial Bold title, top 32 px, white, centred
  (`Svis.cpp:416-431,647-648`). States — playing only; the plugin quits on Esc
  (`Svis.cpp:657-659`). 60 fps budget — w×h byte writes; at 1280×800 that is 1.0 MB/frame,
  61 MB/s — fine as a memset-speed fill, unacceptable as per-pixel vector draws.

#### VIS-12 — Fullscreen oscilloscope overlay
- **Refs:** `_render_scope` `Svis.cpp:490-518`.
- **Technique:** 576 wave bytes → screen width; each column draws a **vertical run** from
  the previous value to the current value in palette 253 (`:510-515`), so the trace is
  always closed vertically (no gaps), amplitude scaled by `scopesc` % of height
  (`:497-500`), centred (`:500`).
- **Data:** 576-byte waveform.
- **Perf:** width vertical runs of ≤ h.
- **MacAMP plan:** `PORT` the closed-run drawing rule (it is what makes a 1 px scope look
  continuous at low widths) into the scope branch of `paint_visualizer`.
- **Verdict:** `PORT` (phase 1, rule only).
- **GD-12:** as GD-04 but pure white `#FFFFFF` on black, no gradient, and the trace closes
  to the previous column so no horizontal gaps appear.

#### VIS-13 — Scrolling voiceprint
- **Refs:** `render_super_vp` `Svis.cpp:520-564`.
- **Technique:** a ring buffer of one byte per x pixel, two rows advanced per scanline
  (`p1`,`p2`), blitted into the frame; the new column is the spectrum value at that moment
  colour-coded 65..129 (`:546-551`); the write head is marked 255 (`render_sa_vp_mono`,
  `:603`). Scrolling is done by byte-shifting the whole row (`*p1++=p1[1]`, `:541-542`) —
  O(w) per row per frame.
- **Perf:** w×h/2 byte moves per frame.
- **MacAMP plan:** `DEFER` (it is a 1997 aesthetic; see GD-13 for what would have to be
  true to bring it back).
- **Verdict:** `DEFER`.
- **GD-13:** horizontal time axis scrolling right→left at ~1 column/frame, 2 rows per
  column; palette indices 65..129 give an orange→yellow heat ramp on the `colpoints[1]`
  base `#221D36`; no axes, no grid; a single 1 px white write-head at the right edge.

#### VIS-14 — Spectrum + voiceprint, mono
- **Refs:** `render_sa_vp_mono` `Svis.cpp:566-612`.
- **Technique:** voiceprint occupies the band `h-96 .. h-64` with a scrolling buffer
  (`:575-608`), analyzer underneath (`:581`), draw head 255 (`:603`).
- **MacAMP plan:** `REJECT` — composite of two deferred features.
- **Verdict:** `REJECT`.
- **GD-14:** n/a (superseded by VIS-01 + VIS-13).

#### VIS-15 — "Random Intelligent Visualization" (sd module)
- **Refs:** `moveframe.cpp` — `XRES=24, YRES=16` (`:7-8`), `NUM_FX 25` (`:153`),
  `COMBINE_FX 4` (`:155`), `__fxsfunc` 25 movement functions (`:98-152`), `fx_apply`
  (`:236`), `fx_init` (`:163-235`); waveform shapes in `scope.cpp:22-114` (`NUM_SC 17`,
  `:117`); palette fade in `dd.h:12` / `ddraw.cpp`.
- **Technique:** render a **24×16** low-resolution buffer by sampling 4 combined movement
  transfer functions applied to a 17-shape oscilloscope, then bilinear/MMX upscale to the
  screen (`moveframe.cpp:256-300`). Palettes are randomly generated and continuously
  cross-faded (`dd::setpalette(rgb768, time_ms)`, `dd.h:12`).
- **Perf:** 384 cells + an upscale — the *cheapest* way to fill a 640×480 screen at the
  time; the 24×16 grid is the whole trick.
- **MacAMP plan:** `REJECT` the feature; **`PORT` the low-res-grid idea** as the render
  strategy for any future full-window plasma: `app/visuals.blood:6-8` already uses a
  16×8 grid (`VISUAL_PLASMA_W/H`) and `:148-158` a decay blend — that is the same
  technique, so MacAMP is already on the right side of this decision.
- **Verdict:** `REJECT` (feature) / already satisfied (technique).
- **GD-15:** composition — full field, no chrome. Palette — generated: 4 anchor colours,
  each segment interpolated over 64 entries, re-rolled every 2.5–10 s and cross-faded
  (`scope.cpp:139-160` shows the same "every 2.5–10 s" cadence for shapes).
  Motion — morph between two shape pairs with a 0.25–0.75 blend weight, 4 combined
  movement functions, each re-rolled on the same timer. Typography — none.
  States — runs even with silence (it is "intelligent", not reactive). 60 fps budget —
  384 cells + 1 upscale pass.

#### VIS-16 — Fullscreen title overlay (NSFS)
- **Refs:** `Svis.cpp:679-731` (WM_TIMER), `:412-434` (DrawText into the surface).
- **Technique:** every timer tick, read the host window title, strip the trailing
  "- Winamp", then append `[m:ss / m:ss]` from `WM_USER` 105/106 (`:712-726`); draw with
  `DT_CENTER|DT_TOP` in white over the top 32 rows, which are cleared to black first
  (`:417-431`). If no time is available the trailing " - " is removed (`:728-731`).
- **Perf:** one GDI text draw per tick.
- **MacAMP plan:** `PORT` the *format* only: `Artist - Title [m:ss / m:ss]`, top-centre,
  white, 12 px bold, on a 32 px black band that fades out after ~5 s. MacAMP already has
  the pieces (`s.title`, `s.ms`, `s.duration_ms`).
- **Verdict:** `PORT` (phase 2, as the fullscreen HUD).
- **GD-16:** 32 px top band `#000000`, text 12 px Arial Bold `#FFFFFF`, horizontally
  centred, one line, ellipsised; band opacity 85 % for the first 5 s after a track change
  then 0 % (the source keeps it permanently — MacAMP should fade, see §4.4).

### 2.3 AVS (Advanced Visualization Studio)

`Src/Plugins/Visualization/vis_avs/` — 67 `.cpp`, **46** built-in effects (`rlib.cpp:115-160`,
counted from the `DECLARE_EFFECT` calls), 5 built-in APEs,
one global transition engine, per-effect blend modes, NSEEL for scripting.

#### VIS-17 — AVS host: framebuffer, effect chain, blend modes
- **Refs:** `r_defs.h:40-49` (`C_RBASE`), `:51-67` (`C_RBASE2` SMP API), `:101-260`
  (blend primitives), `main.cpp:326-392` (data intake), `main.cpp:442-570` (render thread),
  `r_list.cpp:358-...` (chain walk).
- **Technique:** a single **32-bit `int*` framebuffer** (0x00RRGGBB, alpha unused), each
  effect gets `framebuffer` in and may either write in place or return 1 with the result in
  `fbout` (`r_defs.h:40`); the list swaps them. Blending is per-pixel integer math on channel
  masks: `BLEND` (saturating add, `:101-112`), `BLEND_MAX`/`BLEND_MIN` (`:150-177`),
  `BLEND_AVG` (half-add with the low bits masked, `:227-230`), `BLEND_SUB` (saturating
  subtract, `:233-244`), `BLEND_ADJ` (table-driven alpha blend through a 256×256 LUT,
  `:250-257`), `BLEND_MUL` (`:259-...`). Each effect exposes its own blend combo
  (`r_bright.cpp:246-260` shows the pattern: `if (blend) … BLEND(pix, op)`).
- **Data:** `visdata[2][2][576]` — spectrum and waveform, 2 channels, passed to every effect
  every frame (`r_defs.h:40`).
- **Perf:** the pipeline is O(w·h) **per effect**; a preset with 20 full-screen effects at
  640×480 is 20 × 1.2 MB of read-modify-write per frame. The default frame sleep is
  `cfg_speed=5` ms (`cfgwin.cpp:85`, applied at `main.cpp:563-565`), i.e. a ~200 fps cap,
  and 8 threads of SMP are available to effects that opt in (`r_defs.h:59-66`).
- **MacAMP plan:** `REJECT` the effect-chain runtime (see VIS-30 for why). **`PORT` the
  blend-mode set** as a small enum in `app/visuals.blood` — MacAMP's plasma and bar
  compositing currently uses only lerp (`visual_smooth`, `:104-107`) and
  `decay` (`:148-158`); additive and max blending are needed to reproduce any AVS/MD look.
- **Verdict:** `REJECT` (runtime) / `PORT` (blend modes, phase 2).
- **GD-17:** composition — AVS defines no composition; every pixel is authored by the
  preset. The *default* preset (no preset loaded) is `R_Clear` to black + one
  `R_SimpleSpectrum`. Palette — per-effect, 0xRRGGBB, no palette. Motion — per-effect.
  Typography — only via `Render/Text`. States — beat / no-beat (two EEL programs, `:283`).
  60 fps budget — 640×480×4 = 1.23 MB per full-screen pass; a 10-effect preset at 60 fps is
  737 MB/s of memory traffic. This is the number that justifies `REJECT`.

#### VIS-18 — Effect catalogue (46 built-ins + 5 APEs)
- **Refs:** registration order `rlib.cpp:113-161`; APEs `rlib.cpp:183-202`; per-effect
  `render()` entry points are listed in the table below; APE→builtin remap
  `rlib.cpp:163-181`.
- **Technique / inventory** (index = load order, which is also the preset compatibility
  index; `NamedApeToBuiltinTrans`, `rlib.cpp:163-181`, proves the indices are stable ABI):

| # | Effect | File:line of `render()` | Class | What it does |
|---|---|---|---|---|
|0|Render/Simple (spectrum & scope)|`r_simple.cpp:99`|audio→pixels|13 display modes: solid/dot analyzer & scope, 3 y-positions, per-channel or centre mix (`r_simple.cpp:109-110,142-186`)|
|1|Render/Dot Plane|`r_dotpln.cpp:146`|audio→pixels|spectrum as a 2-D dot plane (x = band, y = channel)|
|2|Render/Osc Star|`r_oscstar.cpp:109`|audio→pixels|radial scope star|
|3|Trans/Fadeout|`r_fadeout.cpp:120`|framebuffer|per-channel fade LUT, `fadtab[3][256]` (`:133-141`)|
|4|Trans/Blitter Feedback|`r_blit.cpp:451`|framebuffer|zoom/rotate blit of the previous frame|
|5|Trans/None / Clear|`r_nfclr.cpp:91`|framebuffer|clear or leave|
|6|Blur|`r_blur.cpp:818`|framebuffer|box/gaussian-ish blur, separable, per-channel rounding|
|7|Trans/Bump Spin|`r_bspin.cpp:111`|framebuffer|rotating bump-map light|
|8|Render/Parts|`r_parts.cpp:115`|audio→pixels|particle burst on beat|
|9|Trans/Rotate Blit|`r_rotblit.cpp:126`|framebuffer|arbitrary rotation with bilinear sampling|
|10|SuperScope (external .svp host)|`r_svp.cpp:143`|plugin host|loads `*.svp`/`*.uvs` DLLs, down-samples 576→512 wave and 576→256 spectrum (`:152-168`)|
|11|Trans/Color Fade|`r_colorfade.cpp:130`|framebuffer|per-channel fade toward a colour|
|12|Trans/Contrast Enhance|`r_contrast.cpp:95`|framebuffer|S-curve via LUT|
|13|Render/Rotating Stars|`r_rotstar.cpp:97`|audio→pixels|star field rotated by beat|
|14|Render/Osc Rings|`r_oscring.cpp:109`|audio→pixels|concentric scope rings|
|15|Trans/Trans (movement)|`r_trans.cpp:756`|framebuffer|scripted coordinate transform|
|16|Render/Scatter|`r_scat.cpp:86`|audio→pixels|random dot scatter|
|17|Render/Dot Grid|`r_dotgrid.cpp:117`|audio→pixels|grid of dots|
|18|Render/Stack|`r_stack.cpp:109`|container|nested effect list; the preset tree's group node|
|19|Render/Dot Fountain|`r_dotfnt.cpp:151`|audio→pixels|particles from the centre|
|20|Trans/Water|`r_water.cpp:105`|framebuffer|feedback displacement|
|21|Render/Comment|`r_comment.cpp:80`|no-op|free-text note; renders nothing (returns 0)|
|22|Trans/Brightness|`r_bright.cpp:178`|framebuffer|`BLEND` of LUT-scaled channels, SMP (`:228-260`)|
|23|Trans/Interleave|`r_interleave.cpp:129`|framebuffer|scanline interleave of two frames|
|24|Trans/Grain|`r_grain.cpp:153`|framebuffer|additive noise|
|25|Trans/Clear Screen|`r_clear.cpp:111`|framebuffer|fill colour / black|
|26|Trans/Mirror|`r_mirror.cpp:130`|framebuffer|mirror halves/quadrants|
|27|Render/Starfield|`r_stars.cpp:200`|audio→pixels|3-D starfield|
|28|Render/Text|`r_text.cpp:521`|text|see VIS-24|
|29|Trans/Bump|`r_bump.cpp:215`|framebuffer|bump-map lighting from a height field; optional custom EEL light position (`:473`)|
|30|Trans/Mosaic|`r_mosaic.cpp:128`|framebuffer|block pixelate|
|31|Trans/Water Bump|`r_waterbump.cpp:272`|framebuffer|water + bump combined|
|32|Render/AVI|`r_avi.cpp:222`|video|plays an AVI into the frame|
|33|Render/BPM|`r_bpm.cpp:137`|info|draws the BPM readout (see VIS-22)|
|34|Render/Picture|`r_picture.cpp:160`|image|draws a bitmap|
|35|Trans/Dynamic Distance Modifier|`r_ddm.cpp:234`|NSEEL|see VIS-21|
|36|Render/SuperScope|`r_sscope.cpp:188`|NSEEL|see VIS-20|
|37|Trans/Invert|`r_invert.cpp:94`|framebuffer|`~` per channel|
|38|Trans/Onetone|`r_onetone.cpp:134`|framebuffer|mix toward one colour by brightness|
|39|Trans/Timescope|`r_timescope.cpp:120`|framebuffer|time-displaced feedback|
|40|Trans/Line Mode|`r_linemode.cpp:97`|framebuffer|scanline displacement|
|41|Trans/Interferences|`r_interf.cpp:176`|framebuffer|radial interference patterns|
|42|Trans/Shift|`r_shift.cpp:147`|framebuffer|EEL-driven x/y shift per row/column|
|43|Trans/Dynamic Movement|`r_dmove.cpp:209`|NSEEL|per-vertex (grid) transform|
|44|Trans/Fast Bright|`r_fastbright.cpp:102`|framebuffer|cheap brightness (add constant)|
|45|Trans/D Color Mod|`r_dcolormod.cpp:146`|framebuffer|EEL-driven per-pixel colour|
|APE|Channel Shift|`r_chanshift.cpp:118`|framebuffer|R/G/B channel offset|
|APE|Color Reduction|`r_colorreduction.cpp:128`|framebuffer|posterise|
|APE|Multiplier|`r_multiplier.cpp:168`|framebuffer|multiply by a constant|
|APE|Video Delay|`r_videodelay.cpp:187`|framebuffer|N-frame delay buffer|
|APE|Multi Delay|`r_multidelay.cpp:223`|framebuffer|multi-tap delay|

- **Perf:** dominated by framebuffer passes; blur/bump/water are the expensive ones
  (multi-tap neighbourhood reads), `r_blur.cpp:818` being the classic.
- **MacAMP plan:** `REJECT` the catalogue wholesale. The three worth mining are
  `Trans/Fadeout` (the decay primitive MacAMP already has), `Trans/Bump` (a cheap way to
  get a "living" background without a GPU) and `Render/Simple` (the 13 display modes are
  the best-documented spec of what "spectrum display" meant to users).
- **Verdict:** `REJECT`.
- **GD-18:** no single composition; the catalogue is a *toolbox*. Design rule to carry
  forward: every AVS frame is (clear | fade) → (audio render) → (transform stack) → (text),
  and MacAMP's plasma should follow the same order.

#### VIS-19 — Render/Simple: the 13 spectrum/scope display modes
- **Refs:** `r_simple.cpp:86-93` (defaults), `:99-200` (render).
- **Technique:** `effect` packs three fields: mode bits 0-1 (0 = solid analyzer, 1 = solid
  scope, 2 = dot scope), channel `(effect>>2)&3` (L / R / centre), and vertical position
  `(effect>>4)&3` (bottom / centre-mirrored / top) — default `0|(2<<2)|(2<<4)`
  (`r_simple.cpp:88`). Horizontal scale `xs = 200/w` (`:165`) means only **200 of the 576
  bands** are shown — a deliberate crop. Colour cycles through `num_colors` (default 1,
  white) at 64 frames per colour with linear interpolation (`:111-129`).
- **MacAMP plan:** `PORT` the *mode matrix* as `VisualSettings.bars_mode` values
  (MacAMP has `bars_mode` but only two meanings today, `app/visuals.blood:205-206`).
  Add: solid/dot × analyzer/scope, L/R/centre, 3 vertical positions.
- **Verdict:** `PORT` (phase 2).
- **GD-19:** the 3×3×2 matrix is the design: bottom-anchored solid bars (classic), centred
  mirrored bars (the "butterfly" look), top-anchored (inverted) — all with the same 200-band
  crop so the low end is fat and the high end compresses.

#### VIS-20 — Render/SuperScope (NSEEL-authored curve)
- **Refs:** `r_sscope.cpp:188-343`; variables registered `:194-213`; presets `:359-381`.
- **Technique:** the user writes four EEL programs — **init**, **point**, **frame**, **beat**
  (`:272-274`). Per frame: run init once, run frame, run beat if `isBeat`. Then for
  `a = 0 .. n-1` (n from the script, clamped to 131072, `:283`): compute `i=a/(n-1)`,
  `v` = interpolated visdata at `a*576/n` scaled to ±1 (`:287-290`), execute the point
  program, read `x`,`y` back (normalised −1..1 → pixels, `:294-295`), read `red/green/blue`
  (`:298`) and either plot a dot or draw a line from the previous point with `linesize`
  thickness (`:299-330`). `skip` suppresses a segment.
- **Data:** 576-byte waveform or spectrum, channel selectable (`which_ch`), or the two
  channels averaged (`:236-241`).
- **Perf:** **one EEL program execution per point**; the default `n=800` (`:366`) means 800
  interpreter calls per frame, and presets use `n=800..4096`. This is the single most
  expensive thing in AVS short of per-pixel EEL, and the reason SuperScope presets drop
  frames on period hardware.
- **MacAMP plan:** `DEFER` the EEL interpreter (see VIS-25/26) but **`PORT` the curve model**:
  a `Curve` effect in Blood that takes a *closure-free* parameter set (n, radial/linear,
  colour cycle, thickness) and renders a SuperScope-style curve. Ship 4 of the 17 stock
  presets (`r_sscope.cpp:366-370`: Spiral, 3-D Scope Dish, Rotating Bow, Vertical Bouncing
  Scope) as fixed presets.
- **Verdict:** `DEFER`.
- **GD-20:** composition — curve is centred, spans the full field, no axes. Palette — a
  16-entry user colour table cycled at 64 frames/entry (`:243-261`), default white.
  Motion — authored by the script (typically a rotation `t=t+0.01`, `:368`). Typography —
  none. States — beat program can change `n` and colours (`:375`). 60 fps budget — budget
  1 interpreter call per point per frame; at n=800 that is 48 000 calls/s, which a
  bytecode VM can do but a tree-walking interpreter cannot.

#### VIS-21 — Trans/Dynamic Distance Modifier (per-pixel effect via radius LUT)
- **Refs:** `r_ddm.cpp:234-408`; the LUT build `:284-297`; the pixel loop `:302-402`.
- **Technique:** the EEL program is evaluated **once per radius bucket**, not per pixel:
  `for x < max_d+32: *var_d = x/(max_d-1); execute; m_tab[x] = d*256*max_d/(x+1)`
  (`:286-291`), where `max_d = sqrt((w²+h²)/4)` (`:242`) — 433 evaluations at 640×480.
  Then for every pixel: integer square root of the squared radius (`isqrt`, `:75-109`,
  a 256-entry table), one LUT lookup, and a bilinear or nearest fetch
  (`BLEND4`, `:337/:360`), optionally averaged with the current pixel when `blend` is set.
- **Perf:** w·h LUT lookups + a copy — the *cheapest* way to do a "per-pixel scripted warp"
  on a CPU, and the model to copy if MacAMP ever wants scripted geometry.
- **MacAMP plan:** `DEFER` (needs EEL). **`PORT` the LUT-over-radius trick** as the
  mechanism for any future radial warp in `app/visuals.blood`.
- **Verdict:** `DEFER`.
- **GD-21:** composition — full field; the script decides. Default program
  `d=d-sigmoid((t-50)/100,2)` (`:205`) is a soft radial vignette that pulses with `t`.
  Palette — untouched (it is a geometry pass). Motion — driven by `d`, `b`, `t`.
  Typography — none. States — beat program (`:283`). 60 fps budget — 433 script evals +
  307 200 pixel copies at 640×480 ≈ 2 memory passes.

#### VIS-22 — Beat detection and BPM readout
- **Refs:** `bpm.cpp:44-56` (API), `:44 refineBeat`, `r_bpm.cpp:137-...` (draw);
  AVS's inline detector `main.cpp:349-388`.
- **Technique:** AVS's own detector sums |waveform| over 576 samples per channel, takes the
  max, and compares against a decaying peak: `lt >= peak*34/32 && lt > 576*16` fires a beat,
  with a refractory `beat_cnt` (`main.cpp:366-379`). `bpm.cpp` is a much heavier
  autocorrelation/"smart beat" engine with an 8-entry history and half/double discrimination
  (`bpm.cpp:57-72`), and `refineBeat` post-filters (`bpm.cpp:44`).
- **Perf:** the inline detector is 1152 adds; the smart BPM engine is the expensive one and
  is off by default (`cfg_smartbeat=0`, `bpm.cpp:57`).
- **MacAMP plan:** `PORT` the **inline** detector only (it is ~30 lines and gives every
  visual a beat flag). Put it in `app/state.blood` next to `band_levels`, emit as
  `Told.Beat{on:bool, bpm:u64}`. `REJECT` the smart-BPM engine.
- **Verdict:** `PORT` (inline detector, phase 2) / `REJECT` (smart BPM).
- **GD-22:** no visual surface of its own except `Render/BPM`, which draws the number as
  text. If ported, show BPM only in a debug/HUD line, never in the classic field.

#### VIS-23 — Global preset transitions (15 modes)
- **Refs:** `r_transition.cpp:46-63` (mode table), `:193-...` (render), `:280-292`
  (timing), `:292-520` (per-mode compositing); defaults `cfgwin.cpp:88-91`.
- **Technique:** when a new preset loads, the *old* preset's effect list keeps rendering into
  `fbs[ep[1]]` while the new one renders into `fbs[ep[0]]`, then a chosen transition blends
  them (`:271-277`). Progress `n = elapsed*256/(250*cfg_transitions_speed)` clamped to 255
  (`:280-287`), and the positional transitions use a **sine ease**
  `sintrans = sin(n/255*π - π/2)/2 + 0.5` (`:289`) — 0→1 with zero velocity at both ends.
  Modes: random, cross-dissolve, L→R/R→L/T→B/B→T push, 9 random blocks, split L/R push,
  L/R-to-centre push, centre squeeze, four wipes, dot dissolve (`:46-63`).
  Default: crossfade (`0x8001` → mode 1 with the high bit, `cfgwin.cpp:91`), 2 s
  (`cfg_transitions_speed=8` → 250×8 ms), enabled in fullscreen only (`:158`).
- **Perf:** up to 3 full framebuffers live (`:250-259`) — 3.7 MB at 640×480.
- **MacAMP plan:** `PORT` the **sine-eased crossfade and the L/R wipe only**, as
  `app/visuals.blood` preset-change transitions with a 1.7 s default (MilkDrop's user blend
  time, `vis_milk2/plugin.cpp:937`). `REJECT` the nine composite modes.
- **Verdict:** `PORT` (crossfade + wipe, phase 3) / `REJECT` (the rest).
- **GD-23:** crossfade is a per-pixel lerp with the sine ease, not a linear one — that is the
  whole "feel". Wipe is a hard edge with no feather, moving L→R. Duration 1.7 s user /
  2.7 s auto (MilkDrop's defaults, `vis_milk2/plugin.cpp:937-938`).

#### VIS-24 — Render/Text overlay
- **Refs:** `r_text.cpp:521-700`; outline/shadow drawing `:668-700`.
- **Technique:** GDI `DrawText` into an offscreen DIB, cached and only re-rendered when the
  text, alignment, colour, blend or shadow changes (`:636-663`). Outline = the same string
  drawn 8 times at ±`outlinesize` (`:670-689`); shadow = once at +size (`:692-698`).
  Words are split on `;` (`:501-512`) and cycled on a timer or on the beat
  (`onbeat`, `onbeatSpeed`, `insertBlank`, `randomword`, `:547-561`). Position is a
  percentage shift of a screen-sized box with 9-way alignment (`:624-632`).
- **Perf:** one blit per frame from the cached buffer; the text raster is amortised.
- **MacAMP plan:** `PORT` — this is the only overlay-text authoring model Winamp had.
  Implement in Blood: a `TextCue { words:[str], on_beat:bool, hold_ms:u64,
  align:u64, outline:u64, colour }` and a cached raster keyed on (text, size, colour).
  The cache rule matters more than the rendering: never re-rasterise per frame.
- **Verdict:** `PORT` (phase 3).
- **GD-24:** typography — user font, default 12–16 pt bold, 1 px outline (8-way) or 1 px
  shadow, never both. Palette — free; default white with black outline. Motion — either
  timed swap or beat-locked swap, with an optional blank frame between words
  (`insertBlank`, `:549`). Composition — 9-way anchor, percentage offset from centre;
  no background box (unlike MilkDrop's dark box, see VIS-29). States — empty text hides the
  effect entirely (`:529`). 60 fps budget — one cached-blit per frame.

#### VIS-25 — SMP rendering
- **Refs:** `r_defs.h:51-67`; example `r_bright.cpp:187-260`.
- **Technique:** an effect opts in with `smp_begin(max_threads,…)` returning the thread count
  it wants; the host then calls `smp_render(this_thread, max_threads, …)` once per thread and
  `smp_finish`. Effects partition by **row bands** (`start_l = thread*h/max_threads`,
  `r_bright.cpp:234-241`) because rows are independent for most transforms.
- **Perf:** near-linear for row-independent effects; the limit is memory bandwidth, not ALU.
- **MacAMP plan:** `REJECT` — Blood's task model and the single-window canvas do not give
  row-level parallelism, and the visuals that survive (VIS-01..VIS-08) are far too cheap to
  need it. Note it as the reason AVS scales where MacAMP's deferred path would not.
- **Verdict:** `REJECT`.
- **GD-25:** n/a.

#### VIS-26 — APE plugin ABI and the .aph format
- **Refs:** `rlib.cpp:163-202` (built-in APEs + name mapping), `:205-240` (`_add_dll`);
  `Src/resources/data/avs/*.ape` (7 shipped: `AddBorder.ape`, `colormap.ape`,
  `convolution.ape`, `fyrewurx.ape`, …).
- **Technique:** an APE is a DLL exporting a `C_RBASE*`-returning factory; the host keeps a
  function table (`RetrFuncs` for built-ins, `DLLFuncs` for loaded DLLs, `rlib.cpp:84-107`),
  and the preset stores the *string* name which is remapped to a built-in index when the
  APE has been folded into the host (`NamedApeToBuiltinTrans`, `:163-181`).
- **MacAMP plan:** `REJECT` — no C-ABI plugin loading in Blood (per BRIEF); the port path is
  `plugins/registry.blood` with in-process modules.
- **Verdict:** `REJECT`.
- **GD-26:** n/a.

### 2.4 NSEEL (Nullsoft Expression Evaluator Library)

#### VIS-27 — The language and its compiler
- **Refs:** `Src/ns-eel2/ns-eel.h:44` (`EEL_F` = `double`), `:122-140` (VM/code API),
  `:208-250` (limits); `Src/ns-eel2/ns-eel-int.h:99-101` (`opcodeRec`, `NSEEL_CLOSEFACTOR`);
  `Src/ns-eel2/nseel-compiler.c` (5700 lines — the whole compiler);
  `Src/ns-eel2/y.tab.c` (2191 lines, yacc grammar); `Src/ns-eel/` is the older, smaller
  v1 (3404 lines total) still shipped for legacy.
- **Technique:** a C-like expression language (`;`-separated statements, assignment, `?:`,
  `if()`, `above/below/equal`, `loop()`, `while()`, string literals as comments) that is
  **compiled to native x86** by emitting machine code into an executable buffer
  (`glue_x86.h`, `asm-nseel-x86-msvc.c:4101` lines) with a portable C fallback
  (`EEL_TARGET_PORTABLE`, `ns-eel-addfuncs.h:37-67`). Numeric model is IEEE double
  throughout; `NSEEL_CLOSEFACTOR = 0.00001` is the epsilon for closing comparisons
  (`ns-eel-int.h:101`).
- **Limits:** `NSEEL_MAX_VARIABLE_NAMELEN 128`, `NSEEL_MAX_EELFUNC_PARAMETERS 40`,
  `NSEEL_LOOPFUNC_SUPPORT_MAXLEN 1048576`, `NSEEL_MAX_FUNCTION_SIZE_FOR_INLINE 2048`,
  `NSEEL_SHARED_GRAM_SIZE 1 MB` (`ns-eel.h:208-220`); RAM is 512 blocks × 65 536 doubles,
  default max 128 blocks (`ns-eel.h:239-248`).
- **Perf:** because it emits native code, a per-point program (VIS-20) is a few ns/point; a
  per-*pixel* program would still be fatal, which is exactly why VIS-21 uses a radius LUT.
- **MacAMP plan:** `DEFER`, with a concrete trigger: build it only if `.avs`/`.milk` preset
  *fidelity* becomes a product requirement. If built, do **not** port the x86 JIT (no
  execute-permission in a signed macOS app, and Blood has no JIT story): port the grammar to
  a **stack bytecode VM in Blood** and interpret. Budget: `vis_avs`'s EEL surface is ~15
  functions (`avs_eelif.cpp:48-140` + the built-ins) and the grammar is small enough to
  hand-write a Pratt parser for.
- **Verdict:** `DEFER` (JIT `REJECT`).
- **GD-27:** n/a (no visual surface).

#### VIS-28 — AVS's EEL host bindings
- **Refs:** `avs_eelif.cpp:48-93` (`getspec`, `getosc`), `:95-112` (`gettime`),
  `:114-140` (`getkbmouse`, `setmousepos`), `:155-168` (registration),
  `:192-227` (compile/execute with a critical section), `:230-234` (variable reset).
- **Technique:** `getspec(band,bandw,chan)` and `getosc(...)` average the 576-byte arrays over
  a window `bandw` starting at `band`, normalised to 0..1 (`:73,:79`); `gettime(-1/-2)`
  returns playback ms/seconds from the host, otherwise `now - arg` (`:95-112`).
  Execution is serialised by one global critical section (`:146-153`) — EEL is not
  thread-safe, which is why SMP effects that use EEL declare it.
- **MacAMP plan:** `DEFER`, but the *function list* is the API contract to design against if
  MacAMP ever exposes a scripting layer: `getspec`, `getosc`, `gettime`, `getkbmouse`,
  plus MilkDrop's `bass/mid/treble/vol/beat`.
- **Verdict:** `DEFER`.
- **GD-28:** n/a.

#### VIS-29 — MilkDrop's EEL surface (per-frame / per-vertex / per-pixel)
- **Refs:** `Src/Plugins/Visualization/vis_milk2/state.h:390` (per-frame vars),
  `:429` (per-vertex vars), `milkdropfs.cpp:461-557` (`LoadPerFrameEvallibVars`,
  `RunPerFrameEquations`), `:2484-2527` (per-shape/per-wave vars).
- **Technique:** three script tiers per preset — per-frame (once), per-vertex (once per mesh
  vertex, `MAX_GRID_X*MAX_GRID_Y` = 192×144 = 27 648 vertices, `md_defines.h:55-56`), and
  per-pixel (only inside the GPU shaders, never on CPU). Variables include `zoom`, `zoomexp`,
  `rot`, `warp`, `cx/cy/dx/dy/sx/sy`, `q1..q8`, `bass/mid/treble` and their `_att` versions.
- **MacAMP plan:** `DEFER`. MacAMP's `parse_milk` already preserves the EEL text
  (`app/visuals.blood:242-262`) — that is the correct place to stop until a VM exists.
- **Verdict:** `DEFER`.
- **GD-29:** n/a.

### 2.5 MilkDrop 2

#### VIS-30 — The render pipeline (warp shader → composite shader)
- **Refs:** `Src/Plugins/Visualization/vis_milk2/milkdropfs.cpp:752` (`RenderFrame`),
  `:945-960` (shader-presence bitmask), `:1095-1200` (warp/comp blend branches);
  preset state `state.h:273-330` (`m_fDecay`, `m_fZoom`, `m_fRot`, `m_fWarpAmount`),
  `:377-378` (`m_szWarpShadersText`, `m_szCompShadersText`); mesh
  `plugin.h:556-561` (`FCGSX 32 × FCGSY 24` final composite grid).
- **Technique:** classic MilkDrop feedback loop — sample the previous frame with a
  per-vertex UV warp (zoom/rotate/warp/decay), draw the wave/shape geometry, then run the
  composite pixel shader over a 32×24 vertex grid (30×22 quads). Presets may replace either
  stage with HLSL (`warp_1=`/`comp_1=` blocks), and the host blends old and new preset
  shaders when a preset is mid-transition (`:945-960`). Decay default `0.95` per frame
  (`state.h:273` comment: "1.0 = none, 0.95 = heavy decay").
- **Perf:** two full-screen texture passes + geometry; designed for Direct3D 9 with ps_2_0+.
  On a CPU this is not reproducible at 640×480/60 fps.
- **MacAMP plan:** `DEFER`, and be honest about the reason: MacAMP's `Visual.plasma` is a
  16×8 field with a decay blend (`app/visuals.blood:148-158`) — a legitimate low-cost
  approximation of the *look*, not of the pipeline. To go further, the only viable Blood
  path is a Metal/Core Image shader behind a small FFI, which is out of scope for 0.0.25.
- **Verdict:** `DEFER` (pipeline) — `app/visuals.blood` already covers the "MilkDrop-ish"
  intent at 1/40th the cost.
- **GD-30:** composition — full field, symmetric about the centre, feedback-driven so there
  is no fixed layout. Palette — per preset, gamma-corrected (`m_fGammaAdj`), typically
  high-saturation with a dark floor. Motion — decay + zoom + rot, all per-frame scalars;
  the "feel" is that nothing ever fully clears. Typography — overlay only (VIS-33).
  States — preset change blends over 1.7 s (`plugin.cpp:937`). 60 fps budget — 2 texture
  passes at native res; at 1280×800 that is ~4 MB/frame of texture traffic.

#### VIS-31 — MilkDrop sound analysis (the 3-band + smoothed model)
- **Refs:** `vis_milk2/pluginshell.cpp:2004-2149`; FFT core `vis_milk2/fft.cpp:61-138`
  (init, envelope, equalize), `:203-...` (transform).
- **Technique:** 576 bytes → float (`(v^128)-128`, `:2019`), pre-damped
  `0.5*(x[i]+x[i-1])` (`:2027-2028`), then a 512-point FFT with a **sine envelope**
  `pow(0.5+0.5*sin(...), power)` (`fft.cpp:113-138`) and an optional log equalise table
  `-0.02*log(i/N)` (`fft.cpp:99-109`). Three bands, **equal in octaves**, 200 Hz–11 025 Hz
  (`:2035-2041`), averaged (`:2061-2064`), multiplied by empirically fitted inverse
  loudness `1/0.3268`, `1/0.3809`, `1/0.1999` (`:2115-2120`), then three temporal
  smoothings: `avg` (0.2 rise / 0.5 fall adjusted to FPS, `:2130-2134`), `med_avg` 0.91,
  `long_avg` 0.96 (`:2140-2145`).
- **Perf:** one 512 FFT + 3 band sums per frame.
- **MacAMP plan:** `PORT` the **three-band + three-time-constant model** into
  `app/visuals.blood`. MacAMP has `bass`/`mid`/`treble` (`:171-176`) and one smoothing
  alpha (`visual_smooth`, `:104-107`); it lacks the `_att` trio and the octave-equal band
  split. Implement `VisualFrame.bass_att/mid_att/treble_att` with the 0.2/0.5, 0.91, 0.96
  coefficients expressed per-second (so they are frame-rate independent — the source does
  this with `AdjustRateToFPS`, `:2131`).
- **Verdict:** `PORT` (phase 2).
- **GD-31:** no direct visual; but these three numbers are what any "reactive" MacAMP
  visual must be driven by, so they belong in `VisualFrame` and in the `Told` contract.

#### VIS-32 — MilkDrop preset format and blending
- **Refs:** `plugin.cpp:8007` (`LoadPreset`), `:937-938` (blend times),
  `:1204-1205` (INI persistence); preset field definitions `state.h:273-448`.
- **Technique:** `.milk` is an INI-like text file with scalar keys (`decay`, `zoom`, `rot`,
  `warp`, `wave_r/g/b/a`, `nWaves`, `nShapes`, …), per-wave/per-shape sections, and the
  two shader blocks plus `per_frame_1..n`, `per_vertex_1..n` EEL strings. MacAMP already
  parses the container and static scalars (`app/visuals.blood:351-425`).
- **MacAMP plan:** `PORT` the remaining static fields that MacAMP can render —
  `wave_r/g/b/a`, `nWaves` (up to `NUM_WAVES 8`, `md_defines.h:57`), `bTexWrap`,
  `fWaveAlpha`, `decay`, `gamma`, `zoom`, `rot` — and map them onto `VisualSettings`.
  `REJECT` shader blocks and EEL blocks (retained as text, per existing design comment
  `app/visuals.blood:242`).
- **Verdict:** `PORT` (static fields, phase 3) / `REJECT` (code blocks).
- **GD-32:** n/a (a file format, not a surface).

#### VIS-33 — MilkDrop overlay text and help
- **Refs:** `vis_milk2/textmgr.cpp:119,171` (`DrawText`/`DrawTextW`),
  `plugin.cpp:3996-3999` (song title polling), `:9354` (title into the overlay buffer),
  `pluginshell.cpp:2210-2225` (`DrawDarkTranslucentBox`).
- **Technique:** D3DX fonts with a dark translucent box behind the text; the song title is
  polled from the host window, compared against the previous value and only redrawn on
  change (`plugin.cpp:3996-3999`).
- **MacAMP plan:** `PORT` the *dark box + title on change* pattern for the fullscreen HUD.
  MacAMP should use `ui.canvas` text with a `#000000` at 55 % box, 8 px padding
  (the source's `DrawDarkTranslucentBox` adds margin, `:2210-2214`).
- **Verdict:** `PORT` (phase 2, shared with VIS-16).
- **GD-33:** box `#000000` 55 % alpha, 8 px padding, text 12 pt regular white, bottom-left,
  fades 5 s after a track change. Never over the visual's focal centre.

### 2.6 Overlay text, OSD, notifier

#### VIS-34 — Classic song ticker and time display
- **Refs:** `Src/Winamp/draw.cpp:629-698` (`getXYfromChar` — the `text.bmp` font map); art
  `Src/Winamp/resource/text.bmp` (155×74 px, 31 glyph cells of 5×6, verified with `file`),
  `numbers.bmp` (99×13, 9 time cells of 11×13), `monoster.bmp`, `playpaus.bmp`.
- **Technique:** the main window's text is **bitmap glyphs**, not a font: each character is
  mapped to a (col,row) cell at 5×6 px (`draw.cpp:652-698`) and blitted from `text.bmp`;
  accented/national characters are folded to a base glyph (`:634-651`). The time display uses
  `numbers.bmp` cells. This is the entire typography of the classic skin.
- **MacAMP plan:** `PORT` — MacAMP's classic skin already draws its own LCD
  (`app/ui.blood:587-616`, `paint_lcd`), but the ticker/time do not use a 5×6 bitmap font.
  Add `app/classic_font.blood` with the 5×6 cell metrics and the Winamp glyph set so the
  classic skin's ticker matches pixel-for-pixel.
- **Verdict:** `PORT` (phase 3, cosmetic).
- **GD-34:** 5×6 px cells, 1 px tracking, 6 px line height; ink from the skin's `text.bmp`
  palette (default green `#00C800`); scrolling at 1 px/`TICK_MS` (Winamp's marquee timer is
  1 s per `draw_main.cpp:527-529` per `01-core-audio.md` §1.3).

#### VIS-35 — OSD sprite overlay
- **Refs:** `Src/Winamp/Winamp.rc:2121` — `IDB_OSD RCDATA "resource\\OSD-Sprite-Controls.png"`.
- **Technique:** a 9-slice/sprite sheet PNG used to compose the on-screen display overlay
  (corners, edges, control pips) at arbitrary sizes.
- **MacAMP plan:** `REJECT` the sprite sheet; `PORT` the idea as a vector-drawn HUD frame
  (MacAMP has no bitmap resources and should not gain any).
- **Verdict:** `REJECT` (asset) / `PORT` (HUD frame, phase 3).
- **GD-35:** 1 px frame at 60 % white, 12 px corner radius, 6 px padding, 65 % black fill —
  the sprite sheet's own proportions, re-drawn as vectors.

#### VIS-36 — Winamp Modern notifier popup
- **Refs:** `Src/resources/skins/Winamp Modern/notifier/notif-bg.png`,
  `notif-bg-alpha.png`, `xml/notifier.xml`, `xml/notifier-elements.xml`.
- **Technique:** a skinned popup with album art (`sc_alb_art.jpg`, `aol_radio_alb_art.jpg`),
  title/artist text, and an alpha-blended background frame.
- **MacAMP plan:** `PORT` as the macOS notification-style HUD on track change, built from
  `ui.canvas` — square art at 48 px, two lines of text, 220 px wide, 1 px border, drop
  shadow. Not a Winamp visual but the same information design.
- **Verdict:** `PORT` (phase 3).
- **GD-36:** 220×64 px, art 48×48 at 8 px inset, title 12 pt semibold white, artist 10 pt
  `#B0B8C4`, background `#12121A` 92 % with a 1 px `#2C2C3A` border.

#### VIS-37 — AVS in-vis status text
- **Refs:** `vis_avs/draw.cpp:877-887` (`DDraw_SetStatusText`), `:838-874`
  (`do_gettitle`), `r_transition.cpp:217-225` (preset name on load).
- **Technique:** a status line with a lifetime, drawn top-left in the 32 px cleared band;
  preset changes print the preset name for 2 s (default `statustext_len=2000`).
- **MacAMP plan:** `PORT` the pattern (transient, self-expiring status text) into the
  fullscreen HUD; it is the cheapest way to tell the user what just happened.
- **Verdict:** `PORT` (phase 3).
- **GD-37:** one line, 12 pt, `#FFFFFF` on the same 32 px top band as VIS-16, left-aligned
  at 8 px, lifetime 2 s, no fade-in, 300 ms fade-out.

### 2.7 Preset and configuration formats

#### VIS-38 — `.avs` binary preset
- **Refs:** `vis_avs/r_list.cpp:1225` (signature), `:1227-1253` (save), `:1256-1291`
  (load), `:137-210` (`save_config_ex`); per-effect `load_config`/`save_config` (e.g.
  `r_simple.cpp:65-82`); undo path `:1294-1330`.
- **Technique:** magic `"Nullsoft AVS Preset 0.2\x1a"` followed by length-prefixed nested
  effect records (each effect's own `save_config`). Strings are 4-byte-length + NUL-terminated
  (`rlib.cpp:45-82`), with a 32 KB cap that still throws a message box in the release build
  (`rlib.cpp:65-71`).
- **MacAMP plan:** `REJECT` loading (no effect runtime to load into), but **`PORT` the
  header check** into a tiny `preset_kind(path) -> enum` helper so a `.avs` drop produces a
  clear "AVS presets are not supported" message instead of a parse error.
- **Verdict:** `REJECT`.
- **GD-38:** n/a.

#### VIS-39 — `.milk` preset
- **Refs:** see VIS-32; MacAMP side `app/visuals.blood:243-425`.
- **MacAMP plan:** already `PORT`ed in structure; extend field coverage (VIS-32).
- **Verdict:** `PORT` (extend).
- **GD-39:** n/a.

#### VIS-40 — `.svp`/`.uvs` external visual modules
- **Refs:** `vis_avs/r_svp.cpp:87-125` (LoadLibrary + `QueryModule`),
  `:143-175` (data marshalling: 576→512 wave, 576→256 spectrum).
- **Technique:** AVS hosts third-party "UltraVis" DLLs with a `Render(fb,w,h,pitch,VisData)`
  entry; it halves the spectrum (`v[p*2]/2 + v[p*2+1]/2`) and truncates the wave to 512.
- **MacAMP plan:** `REJECT` — third-party native modules.
- **Verdict:** `REJECT`.
- **GD-40:** n/a.

#### VIS-41 — `viscolor.txt`
- **Refs:** see VIS-09.
- **Verdict:** `PORT` (phase 2).

### 2.8 omBrowser (browser chrome)

#### VIS-42 — Online Media browser curtain and skinned chrome
- **Refs:** `Src/omBrowser/curtain.cpp:46-77` (window class + colour mapping),
  `:250-280` (`Curtain_LoadImage`, frame count), `:280+` (`Curtain_UpdateLayout`),
  `graphics.cpp` (alpha-blended image helpers), `pngLoader.cpp`;
  `Src/omBrowser/toolbar*.cpp`, `statusbar.cpp`, `ratingMenu.cpp`.
- **Technique:** an IE/MSHTML host with a skinned toolbar, a "curtain" overlay shown while a
  page loads (image + text, colour-mapped to the skin, `:77`), and a themed status bar.
- **Perf:** an entire embedded browser process.
- **MacAMP plan:** `REJECT` — no embedded browser will ship in MacAMP. The only port-worthy
  fragment is the *curtain* idea: a centred logo + one line of text over a dimmed panel while
  a slow operation runs.
- **Verdict:** `REJECT` (`PORT` the curtain pattern, optional, phase 3).
- **GD-42:** dimmed panel `#000000` at 70 %, centred 32 px wordmark, one line of 12 pt text
  at 8 px below, no spinner (the source has none).

---

## 3. Graphic design specification

### 3.1 The classic skin's graphic language (measured, not invented)

| Element | Value | Source |
|---|---|---|
| Window | 275 × 116 px | `Src/Winamp/Main.h:71-72` |
| Vis field | 76 × 16 px (152 × 32 double) | `draw.cpp:437-438` |
| Vis well background | `#000028` (dominant, 265/1216 sampled px) | `MAIN.BMP`, sampled |
| Vis dot grid | `#181829` (24,24,41) | `draw.cpp:372` |
| Spectrum ramp (bottom→top) | 16 steps, green → yellow → red, exact values below | `draw.cpp:373-388` |
| Peak marker | `#969696` | `draw.cpp:394` |
| Oscilloscope ramp | `#FFFFFF → #94A4B5` (5 steps) | `draw.cpp:389-393` |
| Time numerals | 11 × 13 px cells, 9 cells | `numbers.bmp` (99×13) |
| Text font | 5 × 6 px cell, 31 glyphs/row | `text.bmp` (155×74) |
| Default vis settings | SA on, fire=4, refresh÷2, falloff 2, peaks on | `config.h:116-118` |

**The exact classic spectrum ramp** (index 2 = top of bar, 17 = bottom), from
`draw.cpp:373-388`:

```
 2 #EF3110   3 #CE2910   4 #D65A00   5 #D66600   6 #D67300   7 #C67B08
 8 #DEA518   9 #D6B521  10 #BDDE29  11 #94DE21  12 #29CE10  13 #32BE10
14 #39B510  15 #319C08  16 #299400  17 #188408
```

Read top-to-bottom a bar goes **red → orange → amber → yellow → lime → green**: the ramp is
*not* a hue sweep, it is a heat ramp with the yellow band deliberately wide (indices 8–11
are four near-yellow steps) so the mid-levels read as "loud" earlier than luminance alone
would. Bottom green `#188408` is dark enough to sit on `#000028` without a border.

**Composition rules that fall out of the source.**
1. Nothing is padded: the vis is flush inside a recessed well supplied by `MAIN.BMP`; the
   renderer never draws a frame or a background gradient.
2. Bars are quantised to a 4 px pitch with a 1 px gap (`draw_sa.cpp:143-165`) — the gap is
   *not* drawn, it is simply not written, so the well colour shows through.
3. Bars grow from the bottom; the ramp is indexed by *row*, not by band, so every bar has
   the same colour at the same height. That is the single most-copied property of the
   Winamp look, and MacAMP's current `paint_visualizer` (`:122-136`) violates it by
   assigning colours per height *band* with fixed breakpoints (8/11/14 px) — close, but
   the ramp should be computed from `row/16` so it scales with the field.
4. Peak markers are grey, 1 px, and always one row above the bar. They are the only
   non-ramp colour in the field.
5. The field is 16 rows tall and the default falloff is 2 (index 2 of `{3,6,12,16,32}`),
   i.e. **12/16 of a row per repaint**, so a full-height bar takes ~21 repaints (~0.55 s)
   to reach the floor at 38 fps: the classic look is a *slow slide* of the bar body with a
   *fast, accelerating* peak.

### 3.2 Classic vs modern remaster

| Axis | Classic (faithful) | Modern remaster |
|---|---|---|
| Field | 76×16 logical px, integer-snapped | same 76×16 grid, drawn at 1×/1.5×/2× with pixel snapping |
| Bars | 75 bands → 19 drawn at 3 px + 1 px gap | 75 bands → 75 × 1 px (denser) or 19 × 3 px (faithful); user switch |
| Ramp | 16-step heat ramp, row-indexed | same ramp, plus an optional 3-stop "mono" and a "spectrum-cyan" alt |
| Peak | `#969696`, exponential fall | same, with 1 px of glow at 20 % |
| Background | `#000028` + `#181829` dot grid | same, plus optional 8 % vignette |
| Typography | 5×6 bitmap glyphs | 5×6 bitmap glyphs at 1×, SF Mono/Inter at 2× with the same 6 px rhythm |
| Scope | near-white polyline, 3 fire modes | same, anti-aliased at 2× only |
| Motion | 38 fps repaint, 12 px/repaint falloff | 60 fps, decay expressed in px/s so speed is identical |

The rule for the remaster: **geometry and colour are invariant; only sampling density and
frame rate change.** A MacAMP bar at 60 fps must fall at the same px/s as Winamp's did at
38 fps, otherwise it stops looking like Winamp.

### 3.3 Per-surface GD specs (compact)

- **GD-A Classic analyzer (VIS-01/02/03).** As §3.1. Composition: flush, bottom-anchored,
  zero chrome. Palette: 16-step ramp + `#000028` well + `#181829` grid + `#969696` peak.
  Motion: falloff `{7.1, 14.3, 28.5, 38, 76}` px/s (falloff 0–4 at 38 fps, `draw_sa.cpp:22`,
  where `dbx` is in 1/16-row units);
  peak fall 3 px then ×1.05–1.6/frame. Typography: none. States: playing / paused(frozen) /
  stopped(dot grid + idle sweep) / no-data(idle). Budget: ≤170 rects/frame.
- **GD-B Classic oscilloscope (VIS-04).** Composition: full field, baseline y=7.5,
  ±7.5 px span, 1 px stroke, no AA. Palette: `#FFFFFF`→`#94A4B5` by distance from centre.
  Motion: trigger-stabilised, no decay. Typography: none. States: flat line when silent,
  frozen on pause. Budget: 75 vertical runs.
- **GD-C VU (VIS-08).** Two 3×16 px columns, 2 px gutter, in the mono/stereo well.
  Palette: 8-step truncation of the vis ramp + `#CE2910` above 87 %. Motion: attack 40 ms,
  release 300 ms. Typography: none. States: silent / playing / paused(frozen) / mono
  (both columns equal). Budget: 32 px.
- **GD-D TinyVis spectrum (VIS-11).** Full field, bottom-anchored, 400-bin interpolation
  with spectral tilt `l*(i+40)/80`. Palette: 6-stop 64-step heat ramp (module 0) or the
  16-step amber ramp (module 1). Motion: `configst.falloff`=8 → `8*2`=16 units/frame of the
  column's 0..127 value, peak `8`/frame (`Svis.cpp:90,454,465`). Typography:
  12 px bold white title in a 32 px top band. States: playing only. Budget: 1 byte/pixel.
- **GD-E AVS frame (VIS-17/18).** Composition: authored. Palette: 0xRRGGBB, no palette.
  Motion: authored, beat-gated. Typography: `Render/Text` only. States: beat/no-beat.
  Budget: 1.23 MB per full-screen pass at 640×480.
- **GD-F MilkDrop frame (VIS-30).** Composition: authored, centre-symmetric by convention.
  Palette: per-preset with gamma. Motion: decay/zoom/rot feedback, nothing fully clears.
  Typography: overlay box only. States: preset-blend 1.7 s. Budget: 2 texture passes.
- **GD-G Overlay HUD (VIS-16/33/37).** 32 px top band `#000000` 85 %→0 % over 5 s; text
  12 pt white, centred (title) or left 8 px (status); MilkDrop-style dark box `#000000`
  55 % with 8 px padding when over a busy field. Typography: one line, ellipsised, never
  wrapped. States: idle(absent) / track-change(5 s) / status(2 s).

### 3.4 The 60 fps budget

Measured constraints in MacAMP today:

| Constraint | Value | Ref |
|---|---|---|
| Visual data rate | 10.8 Hz (4096-frame reads) | `app/state.blood:229,271-274` |
| UI tick | 12 Hz (`TICK_MS=83`) | `app/spectrum.blood:15` |
| Analysis window | 1024-point FFT, Hann | `app/spectrum.blood:9,33-73` |
| Bands | 20 log-spaced 40 Hz–16 kHz | `app/spectrum.blood:8-24` |
| Scope points | 78, zero-crossing triggered | `app/spectrum.blood:158-170` |
| Bars drawn | 20 × (3 px wide, 4 px pitch) | `app/skin_vector.blood:119-138` |

Winamp's, for comparison: data at 76.6 Hz (plugin) / 172 Hz (classic FFT), repaint at
38 Hz (classic) or `1/delayMs` (plugins), analysis 512-point with a 256 hop.

**Work required to hit 60 fps, in order of cost:**

1. **Decouple the visual clock from the decode block.** The 4096-frame read is right for
   the speaker, wrong for the eye. Add a small ring of the last ~2048 decoded frames in
   `app/state.blood` and let the UI ask for a window at its own cadence
   (`Told.VisRequest{seq}` → `Told.Vis{bands:{…}, wave:{…}}`). Without this, no amount of
   drawing speed helps: the picture can only change 10.8 times a second.
2. **Raise `TICK_MS` to 16 or 17 ms.** `app/spectrum.blood:15` is the single constant that
   gates the whole UI to 12 Hz (`app/on.blood:535-544`). Changing it also changes the
   marquee speed (`:536`), so the marquee step must become time-derived, not tick-derived.
3. **Compute 75 bands, not 20.** The 75-band mapping (`classic_vis.cpp:208-279`: 1/12-octave
   edges, Hermite interpolation between FFT bins, `WARP` brightness curve) is the only way
   to get the classic comb. It is ~75 Hermite evaluations per frame — free.
4. **Draw 75 (or 19) rects, not 20.** `paint_visualizer` writes 20 bars + up to 4 colour
   slices + 1 cap + 1 dim background rect = ~120 `vector_fill` calls. At 60 fps that is
   7 200 fills/s. Fine, but it is 5× more than the classic renderer needed (one palette
   write per pixel) — keep the per-bar slice count to 3 by computing the ramp by row.
5. **Only defer what is genuinely expensive.** Full-window AVS/MD-class frames
   (w × h × 4 bytes, 2+ passes) do not belong on the CPU at 60 fps. Everything in
   VIS-01…VIS-09 and VIS-16/31/37 does: the whole classic surface is 1 216 px.

Estimated per-frame cost at 60 fps for the ported set (arithmetic, not measured):
75-band FFT over 1024 points ≈ 0.8 MFLOP/s; 76 bar fills + 75 peak ticks + 19 grid dots ≈
170 primitives; HUD text is cached. The dominant risk is not compute, it is **Blood's
per-primitive overhead in `ui.canvas`** — that must be measured on the real app before
committing to 75 bands at 2× scale.

---

## 4. Inventory table

Files marked *(new)* do not exist yet — they are the proposed homes for this work.
Everything else is an existing file at the cited line.

| ID | Feature | Verdict | Phase | MacAMP home |
|---|---|---|---|---|
|VIS-01|75-band classic analyzer|PORT|2|`app/skin_vector.blood`, `app/spectrum.blood`|
|VIS-02|Double-size analyzer|DEFER|–|–|
|VIS-03|Windowshade analyzer|DEFER|–|blocked on shade|
|VIS-04|Classic oscilloscope + 3 fire modes|PORT|1|`app/skin_vector.blood:89-109`|
|VIS-05|Falling peaks|PORT|1|`app/spectrum.blood`|
|VIS-06|Idle animation|PORT|1|`app/visuals.blood`|
|VIS-07|Mode/refresh/falloff settings|PORT|2|`app/visuals.blood` `VisualSettings`|
|VIS-08|VU data + meter|PORT|1 data / 2 UI|`app/meters.blood` *(new)*, `app/ui.blood:409`|
|VIS-09|`viscolor.txt`|PORT|2|`app/vispalette.blood` *(new)*|
|VIS-10|Vis drawer|DEFER|–|–|
|VIS-11|TinyVis spectrum (tilt+gradient)|REJECT module / PORT ideas|2|`app/skin_vector.blood`|
|VIS-12|Closed-run scope rule|PORT|1|`app/skin_vector.blood:101-109`|
|VIS-13|Voiceprint|DEFER|–|–|
|VIS-14|Spectrum+voiceprint|REJECT|–|–|
|VIS-15|Random intelligent viz|REJECT (technique already used)|–|`app/visuals.blood:148-158`|
|VIS-16|Fullscreen title overlay|PORT|2|`app/ui.blood` HUD|
|VIS-17|AVS effect-chain runtime|REJECT / PORT blend modes|2|`app/visuals.blood`|
|VIS-18|44-effect catalogue|REJECT|–|–|
|VIS-19|13 spectrum/scope display modes|PORT|2|`app/visuals.blood` `bars_mode`|
|VIS-20|SuperScope (EEL)|DEFER|–|–|
|VIS-21|DDM radius-LUT trick|DEFER (LUT idea noted)|–|–|
|VIS-22|Beat detection|PORT inline / REJECT smart|2|`app/state.blood`|
|VIS-23|Preset transitions|PORT crossfade+wipe / REJECT rest|3|`app/visuals.blood`|
|VIS-24|Text overlay|PORT|3|`app/text_cues.blood` *(new)*|
|VIS-25|SMP threading|REJECT|–|–|
|VIS-26|APE ABI/.aph|REJECT|–|–|
|VIS-27|NSEEL language|DEFER (JIT REJECT)|–|–|
|VIS-28|AVS EEL bindings|DEFER|–|–|
|VIS-29|MilkDrop EEL tiers|DEFER|–|–|
|VIS-30|MilkDrop pipeline|DEFER|–|`app/visuals.blood` approximation|
|VIS-31|3-band + 3-time-constant model|PORT|2|`app/visuals.blood`|
|VIS-32|`.milk` static fields|PORT|3|`app/visuals.blood:351-425`|
|VIS-33|MilkDrop overlay box|PORT|2|`app/ui.blood`|
|VIS-34|Classic bitmap font + ticker|PORT|3|`app/classic_font.blood` *(new)*|
|VIS-35|OSD sprite sheet|REJECT asset / PORT frame|3|`app/ui.blood`|
|VIS-36|Modern notifier|PORT|3|`app/ui.blood`|
|VIS-37|Transient status text|PORT|3|`app/ui.blood`|
|VIS-38|`.avs` format|REJECT (header check only)|–|`app/formats.blood` *(new)*|
|VIS-39|`.milk` format|PORT (extend)|3|`app/visuals.blood`|
|VIS-40|`.svp` modules|REJECT|–|–|
|VIS-41|`viscolor.txt`|PORT|2|`app/vispalette.blood` *(new)*|
|VIS-42|omBrowser chrome/curtain|REJECT / curtain pattern|3|–|

---

## 5. What the port must not break

- **`Told` capacity.** `Told` is 256-deep (`app/state.blood:36-79`, per `01-core-audio.md`
  §0). Adding `Told.VisBands` at 60 Hz (75 floats) plus `Told.Vu` (2 floats) is ~4.5 KB/s of
  messages; safe, but `Levels` + `VisBands` + `Vu` + `Position` from the same block should be
  coalesced into **one** `Told.Vis{…}` message rather than four.
- **`Spectrum` state is UI-side state.** `Spectrum.push` is called from `app/on.blood:531,539`
  with `TICK_MS`. If the tick changes, the peak-hold tests (`app/spectrum_tests.blood:66-130`)
  encode the 83 ms assumption. They must be re-derived, not merely re-run.
- **Colour constants are duplicated.** The same phosphor ramp exists in
  `app/skin_vector.blood:84-88` and `app/ui.blood:410-411` with different values
  (`0,206,16` vs `0,255,0`). A palette module (VIS-09) should become the single source.

---

## 6. Not covered

Deliberately excluded from this audit, with reasons:

1. **`dsp_sps` and the DSP-side spectrum** (`Src/Plugins/DSP/`) — it feeds the classic
   analyzer from a different tap; the visual result is identical, so it does not change any
   port decision.
2. **Video visualizers** — `in_dshow`'s overlay/`Viz()` path and `in_nsv`'s video logo.
   Different pipeline (`01-core-audio.md` scope).
3. **Wasabi's `Vis` component internals** — the C++ class behind
   `guid:{0000000A-000C-0010-FF7B-01014263450C}`. The skin XML contract is covered
   (§1.2); the implementation is a widget-tree detail with no visual semantics.
4. **The D3DX shader compiler and ps_2_0 assembly** inside MilkDrop — the *preset* surface
   is covered (VIS-32); the shader generation is a GPU concern MacAMP is not adopting.
5. **`Src/ns-eel` v1 vs `ns-eel2`** — only the v2 limits and the host bindings matter;
   v1 exists for binary compatibility with old `.avs` presets.
6. **Localisation resource strings** for vis plugins (`Agave/Language`, `IDS_*`) — text is
   listed where it is a design element (VIS-07's labels), not audited as a string table.
7. **`gen_*` plugins that draw in the media library** (e.g. album-art views) — outside the
   visualization scope.
8. **`Src/resources/data/freeform/`** — Wasabi component definitions for a skin framework
   MacAMP does not implement.
9. **Colour-theme (`color-presets.xml`) gammagroup math.** The modern skin's theme system
   shifts colours through `gammagroup` values (`xml/color-presets.xml:27-28` etc.). It is a
   skin-engine feature; MacAMP's classic-skin remaster does not need it. Noted so it is not
   mistaken for an omission.

---

## 7. Open questions (unverified in source, must not be guessed)

1. **`SPEC.BMP` (66×16) is orphaned.** `resource.h:199` defines `IDB_SPEC` but no `.cpp`
   references it. It may be a leftover of a 66-px-wide pre-2.x analyzer. Do not build from
   it.
2. **The 66-px vs 76-px width** — the vis field is 76 px everywhere in code
   (`draw.cpp:437`, `draw_sa.cpp:18`), but `SPEC.BMP` is 66 px. Unresolved; 76 is what the
   renderer uses.
3. **`sa_fps=76`** (`SA.cpp:17`) is never used as an fps value in the file — it is a buffer
   sizing hint. The real redraw rate is `76/config_saref`. Anyone porting "76 fps" would be
   wrong by 2×.
4. **`config_safire` bit 5 semantics** — the docs say "no 4-band averaging"
   (`draw_sa.cpp:144`); the settings UI checkbox is labelled per `options_classic.cpp:227-231`
   and the resource string was not read. Treat the mode mapping as verified, the label
   wording as unverified.
5. **MilkDrop's `m_fDecay` default** — `state.h:273` documents 0.95 as "heavy decay" but the
   initialiser value was not traced to a line; per-preset values override it anyway.

---

## 8. Recommended order of work

1. **VIS-04 + VIS-05 + VIS-12** (phase 1, days): scope fire modes, row-indexed ramp,
   closed-run drawing, exponential peak fall. All inside `app/skin_vector.blood` +
   `app/spectrum.blood`; no contract change.
2. **VIS-08 data + VIS-31** (phase 1): `vu()` and the 3-band/3-time-constant model as pure
   functions with tests, emitted in `Told`.
3. **VIS-01 + VIS-07 + VIS-09** (phase 2): 75 bands, the six settings, `viscolor.txt`. This
   is the phase that needs the contract decision (`Told.Vis{…}`) and the 60 fps work in §3.4.
4. **VIS-16 + VIS-33 + VIS-37** (phase 2): one HUD surface, three uses.
5. **VIS-19 + VIS-23 + VIS-24 + VIS-32** (phase 3): display-mode matrix, transitions,
   text cues, more `.milk` fields.

Everything in §2 marked `REJECT` should stay rejected: the value of this audit is as much in
what MacAMP declines to become (a CPU effect-chain runtime, an EEL JIT, a native plugin
loader) as in what it adopts.
