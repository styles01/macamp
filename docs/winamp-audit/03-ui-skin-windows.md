# 03 — Classic UI, Skin Engine & Windows

Audit of the **Winamp community source** (`/Volumes/1TBSSDClawd/winamp-source`, branch `community`,
HEAD `0954e03b3acbc11b6c90298598db6b6469568d72`) against **MacAMP** (Blood 0.0.25,
`/Users/clawdio/workspace/macamp`, which resolves to `/Volumes/1TBSSDClawd/archive/workspace-loose-20261104/macamp`).

Scope: classic UI only — main window, equalizer, playlist editor, video window, library/generic windows,
docking & snapping, windowshade, window controls, context menus, preferences, skin engine, `.wsz` loading,
sprite sheets, bitmap fonts, cursors, tooltips, keyboard shortcuts.

Out of scope here: audio pipeline, decoder plugins, media library database, podcast/online services,
modern (Wasabi) skin XML, encoders. `Src/resources/skins` and `Src/resources/SDK` are modern-skin /
plugin-SDK trees and are explicitly **not** the classic skin engine — see §18.

Read-only audit: no file in `winamp-source` was modified. No code was written in MacAMP.

---

## 0. How to read this document

**Feature IDs.** `F-<area>-<n>` (`MW` main window, `EQ`, `PL`, `VW` video, `GW` generic/skinned windows,
`DK` docking, `SH` shade, `WC` window controls, `CM` context menus, `PR` preferences, `SK` skin engine,
`KB` keyboard, `TT` tooltips, `CU` cursors, `FX` motion). IDs are stable; other documents in this
directory can cite them.

**Verdicts.**

| Verdict | Meaning for MacAMP |
|---|---|
| `PORT` | Reproduce the behaviour *and* the pixel/geometry contract 1:1. |
| `PORT-ADAPT` | Keep the behaviour and the visual language; change the mechanism because Windows-specific (Win32 window procs, `.cur` files, GDI blits). |
| `DEFER` | Real Winamp behaviour, implementable, but not worth a phase-1 slot. |
| `REJECT` | Do not implement. Reason given; usually a Windows-ism with no macOS analogue, or a behaviour macOS users would read as a bug. |

**Unit convention.** All geometry below is quoted in the source's own units, which are **logical skin
pixels at 96 dpi** (Winamp never scales classic chrome — see §2.5). MacAMP's Track A canvas is
275 × 116 logical px rendered at 4× (1100 × 464 physical), so every number in this document maps to
MacAMP as `logical_px * 4` device px. Where a value is a *runtime* measurement rather than a constant this
is marked.

**"GRAPHIC DESIGN spec" blocks** are normative for MacAMP's renderer and are derived from either
(a) source constants cited in the feature, or (b) colours sampled from the shipped default classic bitmaps
in `Src/Winamp/resource/` (sampled with PIL; the sample provenance is stated). Nothing is invented: if a
value is unknown, the block says so explicitly instead of guessing.

**Verdict on the source itself.** This is Winamp 5.8-era classic UI (Win32/GDI, single-threaded painting
into an offscreen 275 × 116 DIB per window, then `BitBlt` to screen). The classic window set is *not* the
Wasabi skin engine: `Src/resources/skins/*.wal` are modern skins consumed by `Wasabi2`/`omBrowser`, and the
new `skinWindow.cpp` in `Src/Winamp` is the *gen/genex* generic-window skinner, not the classic one.

---

## 1. Executive summary — what actually matters for MacAMP

1. **The classic UI is four independent skinnable top-level windows, not one window with panels.**
   `hMainWindow` 275 × 116 (`Main.h:71-72`), `hEQWindow` 275 × 315, `hPLWindow` ≥ 275 × 116 (quantised in
   29 px rows), `hVideoWindow` free-size. Each is a `WS_POPUP` window with a fake non-client area painted
   from skin bitmaps; there is no OS titlebar anywhere. MacAMP currently renders the classic chrome inside a
   single window with EQ/PL as in-app panels (`app/panels.blood:84 eq_panel`, `:208 pl_panel`). **This is the
   single largest structural divergence in the whole product** — every other feature in this document
   (docking, shade, per-window prefs, per-window context menus, "always on top per window") is downstream
   of it. See §19 phase 1.
2. **Everything is a bitmap blit at fixed integer offsets.** `draw_main.cpp` contains ~40 hard-coded
   `BitBlt` calls with literal source/dest coordinates. There is no layout engine, no theming abstraction,
   no anti-aliasing, no sub-pixel motion. Fidelity in MacAMP means *these exact rectangles*, which is
   compatible with Track A's SVG-per-widget approach only if the SVG geometry table is regenerated from the
   numbers in §4/§5/§6.
3. **Three of the four windows have a 14 px windowshade mode** (`config_windowshade`, `config_eq_ws`,
   `config_pe_height == 14`), each with its own strip art, its own mini controls, and its own hit map. The
   main window's shade bar is *static art* plus time/seek/buttons — there is **no marquee in shade mode**
   (`main_timer.cpp:117` gates scrolling on `!config_windowshade`). MacAMP has no shade mode at all.
4. **Docking is 4 directional edge-snap with a configurable tolerance (default 10 px) plus a sticky
   window *group*** — moving one attached window moves its neighbours (`DOCK.cpp:109-174`,
   `Ui.cpp:340-360`, `AdjustSnap` `DOCK.cpp:175`). Windows snap on *all four* edges, then align their
   perpendicular edge when already touching. This is the behaviour users remember; it is cheap to port.
5. **The skin format is a fixed set of BMPs with implicit sprite grids** (§3.2/3.3). A `.wsz` is a ZIP whose
   entry names *are* the skin contract; missing entries fall back to the built-in set
   (`draw.cpp:277-478`). Loading also reads `pledit.txt` (colours + fonts), `region.txt` (window shapes),
   29 fixed-name `.cur`/`.ani` cursors (§3.8), and `genex.bmp`/`nums_ex.bmp` optional extensions. MacAMP's vector skin
   (`app/skin_vector.blood`, `assets/skin/vector/main.svg`) is a *replacement* for this, not an
   implementation of it.
6. **Fonts are two parallel systems, and the default is the TrueType one.** Bitmap `text.bmp`
   (5 × 6 glyph cells, 31 columns × 3 rows, `getXYfromChar`, `draw.cpp:629`) is used only when
   "bitmap font" is enabled (`config_bifont`); by default the ticker and playlist render with a real font
   whose size comes from `config_pe_fontsize` (`draw.cpp:198`), family from `IDS_PLFONT`
   (`Winamp.rc:2487` → `Arial Unicode MS`) or the skin's `pledit.txt`.
7. **Tooltips are fixed rectangle tables** — 33 rects for the main window (25 normal + 8 shade),
   18 for the EQ (11 sliders + 7 buttons), 18 for the PL, 6 for the video window — with text drawn from a
   single `|`-separated string resource (`Set.cpp:517/641/701/840`, `Winamp.rc` `IDS_TOOLTIPS`). Porting
   means porting the *rect tables*, not the strings only.
8. **Keyboard is four accelerator tables** (`Winamp.rc:1888`, `:1937`, `:2016`, `:2067`), one per focused
   window + one global. They are *modal by window focus* — `VK_LEFT` is seek in the main window and
   pan-left in the EQ window. MacAMP's single-window model cannot express this; the multi-window port fixes
   it for free.
9. **Preferences for the classic UI live on two pages** ("Classic Skins" and "Classic Skins → Visualisation",
   `options_classic.cpp:259` and `:15/:135`) with ~14 checkboxes that change classic chrome behaviour
   (snap, snap distance, highlight, tooltips, cursors, bifont, EQ double-size, free-size resizing, plus two
   Litestep interop flags that are `REJECT`ed for macOS). These are the knobs that make the UI feel like
   Winamp.

---

## 2. Coordinate system, geometry model, scaling

### 2.1 The window grid

| Window | Constant / source | Size |
|---|---|---|
| Main | `Main.h:71-72` `WINDOW_WIDTH 275`, `WINDOW_HEIGHT 116` | 275 × 116 (shade 275 × 14) |
| Equalizer | `Eqmain.bmp` 275 × 315; `DOCK.cpp:33-40` | 275 × 315 (shade 275 × 14) |
| Playlist | `Pledit.cpp:704-709` | min 275 × 116, width free ≥ 275, height quantised to 29 px rows unless `config_embedwnd_freesize` |
| Video | `config.h:147-149` default 275 × 232 at (26,145) | free, **min 275 × 116**, quantised to 25 × 29 unless free-size |
| Generic (plugin/ML) | `skinWindow.cpp:66-82` | free, min 25+… (see §8) |

The 29 px quantum is the playlist row: one "side strip" tile (`Pledit.bmp` 0,42 → 12 × 29) plus the
bottom 38 px bar (`draw_pe.cpp:644-700`). Playlist height therefore always equals
`20 (top bar) + n*29 + 38 (bottom bar)`.

**Geometry note that bites:** the classic EQ is 275 × **315**, i.e. the EQ is 2.7× the height of the main
window, and when docked the pair occupies 275 × 431. MacAMP's `eq_panel` is an overlay, so this number has
never been tested.

### 2.2 Hit regions are *not* the drawn rectangles

Repeatedly, the clickable region is inset or offset from the drawn art by 1–2 px, and sometimes wider:

- Position bar: drawn at `x 16..263, y 72..81` (`draw_main.cpp:431`), clickable at
  `x 18..262, y 73..80` (`Ui.cpp:924 do_posbar` region → `inreg(18,73,263,81)`). 2 px dead band each side.
- Transport buttons: drawn from `x 16` in 23 px cells (`draw_main.cpp:356`), clickable from `x 16` in the
  same cells but the *rightmost* (eject) is a separate 22 × 16 region at `132,89`
  (`Ui.cpp:863 do_eject`).
- Shade transport: click cells at `168+` (`Ui.cpp:184 do_timedisplay`: `which = 5 - (x<215) - (x<204) -
  (x<195) - (x<186) - (x<176)`), while the *tooltip* rects for the same buttons are at `177,187,196,205,216`
  (`Set.cpp:840`) — a 1 px skew between hover and click.

`PORT` these offsets exactly; users' muscle memory includes them, and a "fixed" hit region reads as
sloppiness because the cursor changes over dead pixels.

### 2.3 Non-rectangular windows (`region.txt`)

`Skins.cpp:293 Skin_GetRegionPointList()` parses `region.txt` sections `Normal`, `WindowShade`, `Equalizer`,
`EqualizerWinShade`, `Playlist`, `PlaylistWinShade` — each a list of polygons in skin pixels — and
`Set.cpp:1130-1230` converts them into `HRGN`s applied with `SetWindowRgn`
(`Set.cpp:1166`, `:1190`, `:1221`). Point counts are read with `getnums()` (`Skins.cpp:351`).

This is how classic skins make shaped windows (e.g. a rounded or notched main window). Two consequences:
hit testing must be region-aware (you can click *through* the notch to the window behind), and the
window's shadow/drag area is also clipped.

`PORT` — macOS equivalent is a layer mask or a `NSWindow` with `isOpaque=false` + custom hit test. In Blood
terms: a per-window polygon list evaluated in `hit_test` before dispatch, and a clip path in the painter.
`DEFER` past phase 2 (very few skins in the wild use it, and it interacts badly with the 4× upscale:
polygon vertices are skin pixels, so the mask is a 275 × 116 grid upscaled 4×, which looks like stairs
unless you supersample the mask).

### 2.4 Multi-monitor / virtual desktop

`ensureInScreen` (`menuv5.cpp:538`) clamps popup menus into the monitor work area;
`set_aot` (`Set.cpp:917`) implements "always on top" as a *window group* (AOT is per-window but dropping
AOT on one drops it on all when `config_aot_drop_all`); `config_keeponscreen` is enforced 250 ms after a
display change (`main_timer.cpp:101`). See F-WC-9.

### 2.5 DPI and scaling — the single most important divergence

**Winamp never scales classic chrome.** `draw_main.cpp` blits `main.bmp` 1:1 into a 275 × 116 DIB at
96 dpi assumptions; on a 150 % display the window stays 275 × 116 *device* pixels and becomes physically
smaller. Only two things scale: TrueType font sizes via `ScaleY()` (`SkinUtils.cpp:29-32`,
`draw.cpp:198`) and dialog metrics (`dpi.cpp` — `ScaleX/ScaleY = v * dpi / 96`).

MacAMP does the opposite: it renders the 275 × 116 canvas at **4×** so the widget is a physically
normal-sized window on Retina, and re-draws everything as vectors rather than upscaled bitmaps. That is a
deliberate, defensible product decision (upscaled 275 × 116 BMPs look like a blurry postage stamp on a 27"
5K display), but it must be **recorded as a divergence** so that nobody "fixes" it later, and it forces two
follow-on rules:

- Every 1 px bevel in the tables below becomes a 4 px bevel with a *hard* edge (nearest-neighbour upscale
  of a 1 px line is a 4 px line, not a soft one). Do **not** anti-alias chrome edges; do anti-alias only
  text and the EQ curve.
- Every 1 px hit region becomes 4 px, so the dead bands in §2.2 stay proportionally the same.

---

## 3. Skin engine (classic)

### 3.1 Package format and load pipeline

`F-SK-1` **Skin package = ZIP (`.wsz` / `.zip` / `.wal` containing classic BMPs)**

- Source: `Skins.cpp:616 Skin_Load`, `Skins.cpp:106 make_skin_dir`, `Skins.cpp:70 Skin_CleanupZip`,
  `draw.cpp:89 draw_LBitmap`, `draw.cpp:277 draw_init`.
- Behaviour: the selected skin is a directory under `Skins/`; if the user drops a `.wsz`, `Skin_Load`
  unpacks it to `Skins/<name>/` (`make_skin_dir` sanitises the name), then every bitmap is looked up by
  filename with `draw_LBitmap(name, filename)` which tries `<skindir>\<filename>` and falls back to the
  compiled-in `IDB_*` resource. Lookup is **case-insensitive on Windows only** — skins in the wild mix
  `MAIN.BMP` / `main.bmp` freely and rely on that.
- Load is all-or-nothing per asset: a missing `video.bmp` means the video window uses the built-in one,
  not that the skin fails.
- `Skin_CleanupAfterCrash` (`:57`) and `Skin_CleanupZip` (`:70`) clean temp dirs left by a previous run.
- `Skin_Random` (`:877`) picks the next skin in directory order for Alt+S / "random skin".
- `Skin_Check_Modern_Support` (`:598`) decides whether a `.wal` should be handed to the modern engine; a
  `.wsz` is always classic.

**MacAMP plan.** Phase 3: implement `.wsz` as a *read-only provider that feeds the vector renderer*, not
as a bitmap blitter. Concretely: `assets/skin/vector/` gains a `classic_wsz.blood` importer that
(a) opens the ZIP, (b) reads `pledit.txt`/`region.txt`/`viscolor.txt`, (c) decodes the BMPs the renderer
actually needs, (d) **samples** the sprite grids described in §3.3 into the same geometry table the SVG
skin uses. Rationale: MacAMP's whole value proposition is a crisp 4× vector rendition; blitting the BMP
would look worse than today's hand-drawn skin. Case-insensitive filename matching is mandatory (macOS
`readdir` is case-preserving case-sensitive).

**GD spec.** No visual output of its own. Constraint: import must be synchronous and cancellable, and must
never leave a half-applied skin — validate all required assets first, then swap atomically (one frame
boundary), because Winamp's skin swap is instantaneous and any flash of unstyled chrome breaks the illusion.

### 3.2 Bitmap inventory — the actual contract

Measured from `Src/Winamp/resource/` (PIL, exact headers):

| File | Size | Role | Where drawn |
|---|---|---|---|
| `main.bmp` | 275 × 116 | entire main-window background + LCD wells | blitted 1:1 (`draw_main.cpp:41 draw_paintDC`) |
| `cbuttons.bmp` | 136 × 36 | 5 transport buttons, 2 rows (up / pressed), 23 × 18 cells, eject at x=114 (22 × 16) | `draw_main.cpp:356 draw_buttonbar`, `:27 draw_eject` |
| `titlebar.bmp` | 344 × 87 | caption strips ×4 states, 3 window buttons (9 × 9), shade-mode seeker, clutterbar icons | `draw_main.cpp:111 draw_tbar`, `:15 draw_tbuttons`, clutterbar via `draw.cpp:550` |
| `shufrep.bmp` | 92 × 85 | shuffle (28 × 15 ×4 states), repeat (28 × 15 ×4), EQ/PL toggles (23 × 12 ×4), on/auto (EQ) | `draw_main.cpp:601/615/680` |
| `posbar.bmp` | 307 × 10 | seek groove + 29 × 10 thumb (normal x=248, pressed x=278) | `draw_main.cpp:431 draw_positionbar` |
| `volume.bmp` | 68 × 433 | 28-state 15 px vertical slider + 14 px thumb | `draw_main.cpp:659 draw_volumebar` |
| `balance.bmp` | 68 × 433 | same, horizontal travel 24 px | `draw_main.cpp:577 draw_panbar` |
| `monoster.bmp` | 58 × 24 | MONO / STEREO indicators, 29 × 12 each, on/off rows | `draw_main.cpp:473 draw_monostereo` |
| `playpaus.bmp` | 42 × 9 | play(0) pause(9) stop(18) blank(27) + 3 px "work lamp"(36/39) | `draw_main.cpp:318 draw_playicon` |
| `numbers.bmp` | 99 × 13 | 11 cells 9 × 13: `0-9` + blank; `nums_ex.bmp` (108 × 13) adds a minus glyph | `draw_main.cpp:195 draw_time` |
| `text.bmp` | 155 × 74 | bitmap font: 31 columns × 5 px wide, 6 px rows at y=0/6/12 | `draw.cpp:629 getXYfromChar` |
| `eqmain.bmp` | 275 × 315 | EQ background, slider tracks, thumbs, on/auto, presets, titlebar | `draw_eq.cpp:20-260` |
| `eq_ex.bmp` | 275 × 82 | **optional** shade-EQ strip + shade sliders/thumbs | `draw_eq.cpp:140/166/237` when `eq_ex.bmp` present |
| `pledit.bmp` | 280 × 186 | PL top bar, list row art, scrollbar, bottom bar, mini-vis frame | `draw_pe.cpp:456/247/207/644` |
| `video.bmp` | 234 × 119 | video window frame, 9-sliced to any size | `draw_vw.cpp:116 draw_vw` |
| `gen.bmp` | 194 × 109 | generic-window frame (titlebar 25 × 20 cells, borders, close 9 × 9), **plus the titlebar bitmap font at y=74/90 and the 24-colour palette at x=48..94** | `draw_embed.cpp:77/163`, `draw.cpp:296-349` |
| `genex.bmp` | 130 × 75 | optional: gen buttons (min/max/shade/close ×2 states) + scrollbar parts | `draw_embed.cpp`, `skinWindow.cpp` |
| `mb.bmp` | 234 × 119 | minibrowser frame (modern-era only) | `omBrowser` |
| `SPEC.BMP` | 66 × 16 | legacy 16 × 66 analyzer background (`draw_sa.cpp:16`) | analyzer |
| `splash2.bmp`, `team.bmp`, `djegg.bmp`, `bitmap1/2.bmp`, `video_logo.bmp` | — | splash, About-window credits, easter eggs — **not** part of the skinnable contract | `SPLASH.cpp`, About box |

`PORT` this inventory as data, not as code: a `SkinAssets` table with `(id, filename, w, h, cells)`, so the
`.wsz` importer and the SVG skin share one geometry source of truth.

### 3.3 Sprite-sheet state conventions

The sheets encode state implicitly by row/column offset. The rules, all from the draw code:

- **Transport (`cbuttons.bmp`)**: `y=0` normal, `y=18` pressed; `x = 0,23,46,69,92` for
  prev/play/pause/stop/next; eject at `x=114, y=0/16`, 22 × 16 (`draw_main.cpp:27,356`).
- **Titlebar buttons (`titlebar.bmp`)**: three 9 × 9 buttons in columns `x = 0 (menu), 9 (minimise),
  18 (close)`; rows `y = 0` normal, `9` pressed (`draw_main.cpp:15`, `Ui.cpp:577 do_titlebuttons`).
  The shade toggle is a *fourth* column pair: it reuses `x = 0/9` with `y = 18` in normal mode and
  `y = 27` in shade mode — i.e. the same art slot changes meaning with mode.
- **Toggle buttons (`shufrep.bmp`)**: repeat at `x=0`, shuffle at `x=28`, each 28 × 15; rows
  `0 = off, 15 = off-pressed, 30 = on, 45 = on-pressed`. EQ toggle at `x=0/46`, PL toggle at `x=23/69`,
  `y=61` off / `y=73` on, 23 × 12 (`draw_main.cpp:601,615,680`).
- **Sliders**: thumb sprite is a fixed 14 px tall slice; travel is `value * N / 255` where N is 51 for
  volume, 24 for balance (centre) and 247 for seek (`draw_main.cpp:431-472,577-600,659-679`).
- **Clutterbar (`titlebar.bmp`)**: 8 × 43 column at `x=304` (idle: `x=312`), plus per-icon highlight
  cells at `y=44` (`draw.cpp:550 draw_clutterbar`, icons 8 px wide, 11 px pitch).
- **Playlist scrollbar (`pledit.bmp`)**: groove tiles at `y=42` (left 12 × 29, mid 5 × 29, right 7 × 29),
  arrows 8 × 5 at `(0,53)/(8,53)/(16,53)/(16,58)`, thumb 8 × 18 at `(52,53)` (`draw_pe.cpp:207 vslide`).
- **EQ**: sliders are 14 × 63 tracks at `x = 13 + n*15` for n = 0..10 with thumb 11 × 11; graph area
  113 × 19 at `(0,294)` with 1 px lines (`draw_eq.cpp:196 graphthingy`).
- **Generic windows (`gen.bmp`)**: titlebar cells 25 × 20 at `x = 0/26/78/104/130`, states `y = 0/20/40`;
  close 9 × 9 at `(144,3)` normal / `(148,42)` pressed (`draw_embed.cpp:77`, `skinWindow.cpp:414-540`).

`PORT` — encode as `cells: {w,h,cols,rows}` with named states; never hard-code offsets in the renderer.

### 3.4 Bitmap font (`text.bmp`) — glyph map

`F-SK-4` `getXYfromChar()` (`draw.cpp:629`) maps a wide char to a cell:

| Row (`y`) | Glyphs |
|---|---|
| 0 | `A-Z`, `0-9` (and `a-z` folded to upper) |
| 6 | `. : ( ) - ' ! _ + \ / [ ] ~ & % , = $ #` |
| 12 | `" @` and the accented/odd cluster at columns 0-4, default column 30 |

Cell is 5 × 6 px, advance 5 px, no kerning, no anti-aliasing. The blank cell used for "clear" is
`x=142, y=0` (a 5 × 6 empty cell inside the 155 px width) — note 142 is **not** a multiple of 5, i.e. the
sheet contains a dedicated blank outside the 31-glyph grid (`draw_main.cpp:195-317` uses `bmDC,142,0`
repeatedly).

**MacAMP plan.** Track A already draws LCD text with a vector font. To stay pixel-true *without* shipping a
bitmap: implement a 5 × 6 vector cell font (one `<path>` per glyph on a 5 × 6 grid, `shape-rendering:
crispEdges`) so "bitmap font" mode renders identical silhouettes at 4×. `PORT` the mapping table verbatim;
`REJECT` the 142-px blank hack (use an explicit `blank` cell ID).

### 3.5 Numbers and the time display

`F-SK-5` digits are 9 × 13 cells in `numbers.bmp` (99 px = 11 cells: `0`–`9` + blank at cell 10).
`numbers.bmp` is **preferred**; `nums_ex.bmp` (108 × 13, minus sign at cell 11) is used only as a *fallback
when `numbers.bmp` is absent* (`draw_main.cpp:215-225`: `if (numbersBM) … else { setSrcBM(numbersBM_ex);
ex=1; }`). The difference shows in time-remaining mode: a 5 × 1 dash at `(40,32)` from `text.bmp (20,6)`
normally, versus a full 9 × 13 minus glyph at `(38,26)` from `(99,0)` in `numbers_ex`. The colon is
**not drawn** — it is baked into `main.bmp`.

`PORT`. `GD spec`: digit advance 9 px, no tracking adjustment; glyph colour is the skin's green
(`#00F800` sampled from `numbers.bmp`), background pure black. On 4× use integer-scaled cells.

### 3.6 Titlebar font for generic windows (`gen.bmp`) — a font *inside a bitmap*

`F-SK-6` `draw.cpp:296-349` measures and blits a bitmap font that lives in `gen.bmp`'s caption strips: letter
cells at `y=90`, digit cells at `y=74`, with per-character advance widths and offsets read into
`titlebar_font_widths[]` / `titlebar_font_num_widths[]` / `..._offsets[]` at load. `:` prefers the digit set
when `Skin_UseGenNums`. Text is 7 px tall.

`PORT` (needed for §8 generic windows). `GD spec`: 7 px cap height, per-glyph advance from a table, colour
from the skin's `gen` text colour; this is the only place in the classic UI with *proportional* bitmap text.

### 3.7 Colours: `pledit.txt`, `viscolor.txt`, and the 24-slot gen palette

- `F-SK-7` `pledit.txt` (`Skin_LoadFreeformColors`, `Skins.cpp:547`) supplies `[Text] Normal/Current/
  NormalBG/SelectedBG`, `[Normal]`/`[Selected]` font name+size, and `[Fonts]`. Parsed with `parseColor`
  (`Skins.cpp:503`) accepting `#RRGGBB`. These colours drive the **listview** and the playlist rows.
- `F-SK-8` The 24-entry dialog palette lives in `gen.bmp`/`genex.bmp` at `x = 48 + 2*i, y = 0`
  (documented in `wa_dlg.h:1-56`, enumerated `wa_dlg.h:57-96`): listview bg/text, window bg/text, button
  text, window text, highlight, selection, three header-frame slots, header empty bg, scrollbar fg/bg,
  inverse fg/bg, dead area, selection bar text/bg (active and inactive), alternating row bg/text.
  Defaults when no skin provides them are the `WADLG_*` constants in `wa_dlg.h:98-…`.
- `viscolor.txt` (analyzer colours, 24 entries) belongs to the visualisation subsystem and is covered in
  doc 04.

`PORT` `pledit.txt` fully (it is the only classic-skin colour contract users edit by hand); `REJECT` the
24-slot `gen.bmp` palette for phase 1–2 (only used by non-classic dialogs on Windows; macOS dialogs are
native), revisit if/when generic-window skins are supported.

### 3.8 Cursors

`F-SK-9` `Skin_LoadCursors()` (`Skins.cpp:426-500`) loads exactly `N_CURSORS = 29` cursor files
(`Main.h:764`) from the skin dir, each falling back to a compiled-in cursor resource when absent. The table
is mode-segmented, which is the interesting part — the same visual element gets a *different* cursor in
shade mode:

| Idx | File | Used for | Fallback resource |
|---|---|---|---|
| 0 | `VolBal.cur` | main volume/balance | `IDC_LRSCROLL` |
| 1 | `Posbar.cur` | main seek bar | `IDC_LRSCROLL` |
| 2 | `WinBut.cur` | main buttons (non-shade) | `IDC_NORMALCURSOR` |
| 3 | `Min.cur` | minimise button | `IDC_NORMALCURSOR` |
| 4 | `Close.cur` | close button | `IDC_DANGER` |
| 5 | `MainMenu.cur` | clutterbar menu | `IDC_NORMALCURSOR` |
| 6 | `TitleBar.cur` | caption drag | `IDC_MOVEMAIN` |
| 7 | `SongName.cur` | ticker | `IDC_LRSCROLL` |
| 8 | `Normal.cur` | main background | `IDC_NORMALCURSOR` |
| 9-14 | `WinBut`, `Min`, `WSPosbar`, `Close`, `MMenu`, `WSNormal` | main **shade** equivalents | same as above |
| 15-20 | `PWinBut`, `PClose`, `PTBar`, `PVScroll`, `PSize`, `PNormal` | playlist normal | `IDC_UDSCROLL`/`IDC_RESIZE`/… |
| 21-24 | `PWinBut`, `PClose`, `PWSSize`, `PWSNorm` | playlist **shade** | `IDC_LRSCROLL` for size |
| 25-28 | `EQSlid`, `EQClose`, `EQTitle`, `EQNormal` | equalizer | `IDC_UDSCROLL`/`IDC_DANGER`/`IDC_MOVEMAIN` |

`.ani` works because `LoadImageW(…, IMAGE_CURSOR, …, LR_LOADFROMFILE)` accepts animated cursors.

`PORT-ADAPT`: macOS cursors are `NSCursor`s; animated cursors need a `CGImage` frame loop. `DEFER` to
phase 3 — the cursor *zones* matter far more than the art: `ui_handlecursor` (`Ui.cpp:1213-1273`) maps the
hover position through the full hit map on every mouse move and swaps the cursor per widget, which is what
makes the chrome feel alive.

### 3.9 Fonts

- Default playlist/ticker font: family `IDS_PLFONT` = `Arial Unicode MS` (`Winamp.rc:2487`), size
  `config_pe_fontsize` (default `PE_FONTSIZE = 12`, `config.h:72-73`; `pe_fontheight` is *measured* from the
  font and merely initialised to 8 at `draw.cpp:18`), created with
  `CreateFontW(ScaleY(-config_pe_fontsize), 0, …, ANTIALIASED/CLEARTYPE, DEFAULT_PITCH, GetFontNameW())`
  (`draw.cpp:198-219`).
- Bitmap font mode: `config_bifont` (see F-PR-8).
- `draw_reinit_plfont` (`draw.cpp:163`) re-creates the font when the skin or size changes and recomputes
  `pe_fontheight` from `GetTextMetrics` — row height is *measured*, not assumed, so row pitch varies with
  the user's font (this is why the playlist row count is a division, `Pledit.cpp:202`).

`PORT-ADAPT`: macOS has no `Arial Unicode MS` guarantee → use the system UI font at the same *measured*
cap height, and keep the "measure, then divide" row-count logic so a font swap cannot overflow the list.
`GD spec`: 8 px nominal, left-aligned, 2 px leading built into the cell; selected rows invert to
`#00C6FF` background with `#000000` text by default (`Pledit.bmp` sampled: sel bg `#00C6FF`, sel text
`#BFCDD3`→ overridden by `pledit.txt` when present).

---

### 3.10 Built-in vs. skinned fallbacks

`draw_init()` (`draw.cpp:277-478`) is a single 200-line function that loads every bitmap, sets up 8 memory
DC / DIB sections (`mainDC`, `specDC`, `fontDC`, …), and computes the derived tables (bitmap-font widths,
`gen.bmp` titlebar widths). `draw_kill()` (`:479`) releases them; `draw_clear()` (`:539`) blanks the
offscreen buffer for a skin swap. If `disable_skin_borders` is set, every `draw_*` function early-returns
and the window is a plain rectangle filled by the OS — a genuine "skin is broken" recovery mode that
MacAMP should also have (a prefs entry is sketched in §13).

---

## 4. Main window (`WINDOW_WIDTH 275 × WINDOW_HEIGHT 116`)

Painting model: one 275 × 116 offscreen DIB; `draw_paintDC()` (`draw_main.cpp:41-72`) blits `main.bmp`
first, then calls `draw_tbar`, `draw_clutterbar`, `draw_time`, `draw_playicon`, `draw_buttonbar`,
`draw_bitmixrate`, `draw_monostereo`, `draw_positionbar`, `draw_songname`, `draw_volumebar`, `draw_panbar`,
`draw_shuffle`, `draw_repeat`, `draw_eqplbut`, `draw_eject`. Partial updates go through
`update_area(x,y,w,h)` (`draw.cpp:594`) → `update_rect(r)`, which blits *only* that sub-rect to the screen
window. **Every animation in the UI is therefore a small dirty-rect blit**, never a full repaint.

### F-MW-1 — Chrome background

- **Source:** `draw_main.cpp:41-72` (`BitBlt(mainDC,0,0,275,116, bmDC,0,0)`), asset `main.bmp` 275 × 116.
- **Behaviour:** the entire window face, including the LCD wells, the recessed slider troughs and the
  "shaded bezel" edges, is one bitmap. Nothing is composited. Window is `WS_POPUP`; the client rect *is* the
  skin face (no OS border, no rounded corners, no drop shadow, no transparency except `region.txt`).
- **Port plan:** MacAMP already blits a vector chrome (`ui.blood:116 paint_chrome`). Replace the drawing
  with the measured sub-rectangle table (§20) so every bezel lands on the true pixel boundary; keep it a
  single paint pass.
- **Verdict:** `PORT`.
- **GD spec.** Face colour `#39395A` (dominant, sampled `main.bmp` 30,50-270,56), LCD field `#000000`,
  recessed groove `#181829`. Bevel: 1 px `#EFFFFF` highlight on the top/left of raised elements, 1 px
  `#4A5A6B` shadow on bottom/right, 1 px `#ADB5C6` mid-tone between faces and shadows. **No** blur, no
  gradient, no rounded corner. At 4× all of these become 4 px, drawn as hard rectangles.

### F-MW-2 — Caption strip (4 states + 2 easter-egg variants)

- **Source:** `draw_main.cpp:111-138` (`draw_tbar`), `titlebar.bmp` 344 × 87.
- **Behaviour:** `l = {0,15,29,42}[inactive + (shade ? 2 : 0)]`, sourced from `x = 27` and blitted
  275 × 14 at `(0,0)`. So the *active normal* caption is `titlebar.bmp[27..302, 0..13]`, *inactive normal*
  `y=15`, *active shade* `y=29`, *inactive shade* `y=42`. With the easter egg on and not shaded,
  `l += 57` (egg 0) or `+72` (egg 1) (`draw_main.cpp:116`). Inactive state is a *different bitmap row*, not
  a tint — skins can (and do) make the inactive caption a completely different design.
- **Port plan:** implement as 4 named caption strips in `app/skin_main.blood`; MacAMP must track per-window
  key-window state and swap strips on focus change, not on paint.
- **Verdict:** `PORT`.
- **GD spec.** Caption height **14 px** (shade uses the same 14). Typography: the classic default skins put
  a wordmark/grip here; there is no caption text (the OS title is set with `set_caption`,
  `Set.cpp:45`, and only shows in the taskbar / Mission Control). Palette: `#39395A` body with a 1 px
  `#EFFFFF` top highlight and `#181829` bottom shade. Motion: **none** — Winamp does not animate focus
  transitions.

### F-MW-3 — Window buttons (menu / minimise / shade / close)

- **Source:** `draw_main.cpp:15-26` (`draw_tbuttons`), hit-test `Ui.cpp:577-674` (`do_titlebuttons`).
- **Behaviour:** four 9 × 9 buttons:
  `menu (6,3)` ← `titlebar.bmp (0, b1*9)`; `minimise (244,3)` ← `(9, b2*9)`; `shade (254,3)` ←
  `(b4*9, shaded ? 27 : 18)`; `close (264,3)` ← `(18, b3*9)`. `bN` is 1 while the button is held. Note the
  asymmetry: menu is left, the other three are right-aligned at 244/254/264, i.e. a 10 px pitch with the
  close button 2 px from the right edge. Hover does **not** highlight — only press (`b=1`) changes art.
- **Port plan:** cross-ref §11. Put the same four rects in the per-window hit map before any other widget.
- **Verdict:** `PORT`.
- **GD spec.** 9 × 9, 10 px pitch, right-aligned with a 2 px right margin. Two states only (up/pressed);
  no hover, no focus ring. Glyph colour: `#BDCED6` face over `#39395A`. Pressed state shifts the glyph down
  1 px *and* swaps to the pressed sprite (a real 1 px nudge, not a tint).

### F-MW-4 — Clutterbar

- **Source:** `draw.cpp:550-593` (`draw_clutterbar`), `Ui.cpp:86-183` (`do_clutterbar`).
- **Behaviour:** the whole column is **one 8 × 43 blit** at `(10,22)` from
  `titlebar.bmp (304+x, y)` containing all five glyphs. With `config_ascb_new` ("new style") the column is
  always `x=304, y=0`; the old style uses `x=312` when idle and `x=(enable-2)*8, y=44` to show a *hot*
  cell. Only two cells get live overlays, because only two have real state:
  **AOT** glyph 7 × 8 at `(11,33)` from `(305,11)` off / `(313,55)` on,
  **double size** glyph 7 × 6 at `(11,49)` from `(305,27)` off / `(329,71)` on.
  The remaining three (menu, file info, visualisation) are static art in the column; their *hit* cells are
  `(11,24-31)`, `(11,40-47)`, `(11,56-62)` (`Ui.cpp:86`).
- **Port plan:** MacAMP currently has no clutterbar at all (`app/skin_main.blood` draws caption + LCD +
  controls only). Add it — it is one of the most recognisable elements and it is 5 small vector cells.
- **Verdict:** `PORT`.
- **GD spec.** Column **8 px wide × 43 px tall** at `(10,22)` over the LCD dot-matrix well (not the titlebar strip);
  hit bands from `Ui.cpp inreg` at **8 px pitch** `y = 24..31, 32..39, 40..47, 48..55, 56..62` (`inreg` inclusive x=11..19 -> continuous 9 px wide, heights 8/8/8/8/7).
  Measured `titlebar.bmp` glyph inks: unlatched `#333C49` on `#000000`/`#181829` dot grid; latched AOT/dsize `#70818F`
  (latch glyphs only AOT and dsize in `draw.cpp`; menu/info/vis are static). Official blit background is 75% dot-grid pixels so dots continue behind/between glyphs.

### F-MW-5 — Time display (elapsed / remaining / >99 min)

- **Source:** `draw_main.cpp:195-317` (`draw_time`), `Ui.cpp:184-230` (`do_timedisplay`),
  `Main.h:49` `UPDATE_DISPLAY_TIMER 38`, refresh 100 ms (`Play.cpp:92`).
- **Behaviour:** non-shade: 9 × 13 digit cells at `y=26`, `x = 48 (mm10), 60 (mm1), 78 (ss10), 90 (ss1)`,
  plus a hundreds slot at `x=36` that appears when minutes ≥ 100. `config_timeleftmode`
  (Ctrl+T / double-click the time) recomputes the value as `length - position` and shows a minus — a
  5 × 1 dash at `(40,32)` from `text.bmp (20,6)`, or a 9 × 13 glyph at `(38,26)` from `numbers_ex`.
  Shade mode: 5 × 6 cells from `text.bmp` row 6 at `y=4`: `x = 130 (mm10), 134 (mm1), 139 (ss10),
  147 (ss1)` with a 3 px colon gap at 144..146, a hundreds slot at `129` (`130-1`), and the remaining-time
  minus at `126` or `130` (3 px wide, from `text.bmp (75,6)`). When paused, the display still redraws once
  per second (`main_timer.cpp:80-87`), so any blink a skin bakes into the bezel becomes visible.
- **Port plan:** MacAMP's `ui.blood:156 paint_lcd` / `skin_vector.blood:38 paint_led_time` already render
  digits. Align them to these x offsets and add (a) the ≥100 min hundreds slot, (b) remaining-time mode with
  the minus, (c) the 5 × 6 shade variant, (d) mirroring into the playlist window
  (`draw_main.cpp:305-308` calls `draw_pe_timedisp` so the PL shows the same clock).
- **Verdict:** `PORT`.
- **GD spec.** Digit cell 9 × 13, advance 12 px in the mm/ss groups, 18 px across the colon gap
  (colon is skin art at x≈71-77). LED green `#00F800` on `#000000`. At 4×: 36 × 52 cells. No glow, no
  scanlines, no blinking — Winamp's LCD is a flat bitmap; any "retro glow" would be an invention.

### F-MW-6 — Play-state icon + buffer lamp

- **Source:** `draw_main.cpp:318-355` (`draw_playicon`).
- **Behaviour:** 9 × 9 at `(26,28)` from `playpaus.bmp` — `0 = play`, `18 = stop`, `9 = pause`, `27 = blank`;
  plus a **3 × 3 lamp** at `(24,28)` from `x=36` when playing or `x=39` when buffering/lost-sync, and a
  2 × 3 blank at `x=27` when idle.
- **Port plan:** trivial in the vector renderer; add the lamp (MacAMP lacks it).
- **Verdict:** `PORT`.
- **GD spec.** Icon 9 × 9 at `(26,28)`; lamp 3 × 3 at `(24,28)` (1 px left of the icon, vertically
  centred). Lamp colours from `playpaus.bmp`: green `#00F800`-family when playing. Motion: lamp is *static*
  per state (no blink) — Winamp's "playing" lamp does not pulse.

### F-MW-7 — Bitrate / sample-rate readout

- **Source:** `draw_main.cpp:380-430` (`draw_bitmixrate`).
- **Behaviour:** bitmap-font glyphs at `y=43`: bitrate occupies up to 3 cells from `x=111` (advance 5 px),
  sample rate 2 cells from `x=156`, both from `text.bmp` row 6 (digits). Units are *encoded in the glyph
  column*: bitrate ≥ 1000 shows `H` (for "hundreds"), ≥ 10000 shows `C`; blank cell is
  `text.bmp (100,12)`. Nothing is drawn when there is no stream. Dirty rect: `x 111..176, y 43..49`.
- **Port plan:** MacAMP has `skin_controls.blood:175 draw_readouts` with "kbps"/"kHz" **text labels** —
  that is a *deviation*: Winamp writes only digits plus a single letter suffix glyph. Decide explicitly:
  either keep MacAMP's label (nicer, but diverges) or match Winamp. Recommended: keep labels for the
  *vector* skin and make "`kbps`" a separate small caption, matching the sampled colour of the digits.
- **Verdict:** `PORT-ADAPT` (documented divergence).
- **GD spec.** 5 × 6 glyph cells, `y=43`, bitrate right-aligned within 15 px from x=111, sample rate from
  x=156. Colour: the LCD green used for digits, dimmer variant (`#00A000`-ish) is *not* used by the
  default skin — single colour.

### F-MW-8 — MONO / STEREO indicators

- **Source:** `draw_main.cpp:473-486` (`draw_monostereo`).
- **Behaviour:** MONO 28 × 12 at `(212,41)` from `monostereo.bmp (29, on?0:12)`; STEREO 29 × 12 at
  `(239,41)` from `(0, on?0:12)`. `value==3` (downmixed stereo) lights **neither**. The two lamps overlap by
  1 px (212+28 = 240 > 239) — a real quirk of the default skin that other skins reproduce.
- **Port plan:** add both lamps; they are the cheapest "it's Winamp" tell after the LCD.
- **Verdict:** `PORT`.
- **GD spec.** Lamp geometry 28-29 × 12 with a 1 px overlap at x=239; lit colour `#00FF00` sampled, off
  state is a dark bezel `#343452`. Label glyphs are bitmap letters 5 × 6 ("MONO"/"STEREO") inside the sprite.

### F-MW-9 — Song ticker (marquee)

- **Source:** `draw_main.cpp:139-177` `_draw_songname` (bitmap), `:178-194` `_draw_songname_winfont`
  (TrueType), `:487-576` `draw_songname` (driver), `Ui.cpp:1165-1190` `do_songname` (drag-scrub),
  `main_timer.cpp:117-121` (scroll tick).
- **Behaviour:**
  - Text field: `x 111..265`, bitmap path draws 5 × 6 cells at `y=27`; TrueType path draws into
    `{111 - start_pix, 23, 265, 28 + mfont_height}` with `DT_LEFT|DT_SINGLELINE|DT_NOPREFIX` and colour
    `#00FF00`. Clear region `x 108..268, y 23..38`.
  - Scroll: `ui_songposition += 5` every 200 ms (`Ui.cpp:1160`, timer set `main_command.cpp:382`,
    +5 px/tick → **25 px/s**), gated on `config_autoscrollname&1`.
  - **Scrubbing:** left-drag inside the ticker moves the text (`do_songname_active`, `Ui.cpp:1169-1186`);
    releasing starts a 10-tick (2 s) pause before auto-scroll resumes (`ui_songposition_tts=10`).
  - Title text is `"%s (%d:%02d)"` or `"%d. %s (%d:%02d)"` when `config_dotitlenum`; when the string is a
    transitory message rather than the current file title, scrolling is held for 1 s (5 s for
    `songlen == -2`) before it starts (`draw_songname`, `draw_main.cpp:487-530`).
  - Looping is achieved by formatting `"%s *** %s"` — the separator is literally the five characters
    `" *** "` (25 px in bitmap mode), measured for the font in TrueType mode. Text field is
    `258-112 = 146` px wide.
  - Ticker is **not drawn in shade mode** (`main_timer.cpp:117` requires `!config_windowshade`; and
    `draw_songname` writes at `y=23..36`, outside a 14 px window).
- **Port plan:** MacAMP has `skin_controls.blood:138 draw_ticker`. Port (a) the exact x-range and clip,
  (b) 25 px/s with 200 ms quantisation (do *not* smooth it — the steppiness is characteristic), (c)
  drag-to-scrub with the 2 s resume delay, (d) the marquee must stop when the window is not key? — no:
  Winamp scrolls regardless of focus, but stops when another widget is being dragged (`do_*_active`).
- **Verdict:** `PORT`.
- **GD spec.** Text baseline box 6 px tall (bitmap) / ~11 px cap (TTF 12 pt); colour pure LED green
  `#00FF00`; separator between loop repetitions is a 1 px gap plus the `·`-free padding of 3 cells.
  Clipping is hard at x=265 — glyphs are **cut**, not faded. At 4×: clip at 1060 device px.

### F-MW-10 / F-MW-11 — Volume and balance sliders (+ transient numeric readout)

- **Source:** `draw_main.cpp:659-679` (volume), `:577-600` (balance), `:629-658`
  (`update_panning_text`, `update_volume_text`), `Ui.cpp:1047-1154` (`do_volbar`, `do_panbar`).
- **Behaviour:** volume body 68 × 13 at `(107,57)`, sprite row `ypos = (vol*27/255)*15` (28 states);
  thumb 14 × 11 from `(0|15, 422)`, `xpos = vol*51/255` (so **51 px of travel in a 68 px trough**, 3 px of
  slack at the right). Balance body 38 × 13 at `(177,57)`, sprite read from `x=9` of `balance.bmp`,
  thumb `xpos = vol*12/127 + 12` → 0..24, centre detent at 12. While dragging, the ticker is temporarily
  replaced by a centred string (`"Volume: 73%"`, `"Balance: 24%"`, from `IDS_VOLUME`/`IDS_PANNING`) and
  restored 10 ticks after release.
- **Port plan:** MacAMP's `ui.blood:174 paint_hslider` is a generic horizontal slider. Implement two
  distinct ones with the exact travel constants above and the transient readout (a genuine Winamp
  interaction detail users notice).
- **Verdict:** `PORT`.
- **GD spec.** Trough 68 × 13 / 38 × 13; thumb 14 × 11, 1 px inset from the top. Thumb art is a beveled
  gold plate in the default skin (`#F4EAC7` top, `#AF9861` body, `#090202` outline). Volume state ladder is
  **28 steps** — dragging must snap to `round(v*27/255)`, not interpolate, because the art is discrete.

### F-MW-12 — Seek / position bar

- **Source:** `draw_main.cpp:431-472` (`draw_positionbar`), `Ui.cpp:924-1023` (`do_posbar`),
  `posbar.bmp` 307 × 10.
- **Behaviour:** trough 248 × 10 at `(16,72)`; thumb 29 × 10 at `x = 16 + pos*(248-29)/256`
  (219 px travel), sprite `posbar.bmp (248,0)` normal / `(278,0)` pressed. The trough is drawn in **three
  blits** (before thumb / thumb / after thumb) using the trough's own pixels — that is how skins get a
  gradient trough that reacts around the thumb.
  **Seek commit semantics** (`Ui.cpp:940-1024`): pressing in the trough grabs the thumb — if the press
  lands on the thumb the grab offset inside it is preserved, otherwise the thumb recentres under the cursor
  (so a click *does* jump the thumb). The seek is then committed **on mouse-up**; holding **Shift** while
  dragging seeks live and redraws continuously. During the drag the ticker shows
  `"Seek to: mm:ss/mm:ss (n%)"` and, in shade, the clock shows the target time.
  Shade mode: 14 px hit zone at `x 228..242, y 3..12`, groove 17 × 7 at `(226,4)` from
  `titlebar.bmp (0,36)` + 3 × 7 thumb at `x = 226 + op`, `op = pos*12/256` clamped 1..13, sprite
  `(17 + a*3, 36)` where `a = 0/1/2` by thirds — i.e. the shade seeker's thumb has **three** art
  positions, not thirteen.
- **Port plan:** implement both variants; the shade one is often missed by clones and is instantly
  recognisable.
- **Verdict:** `PORT`.
- **GD spec.** Trough height 10 px with a 1 px inner bevel; thumb 29 × 10 with a 3 px highlight band.
  Motion: **no easing** — the thumb follows the play position in 100 ms steps (`UPDATE_DISPLAY_TIMER`), so
  it visibly ticks. Do not animate smoothly in the classic skin; smooth interpolation is a MacAMP-only
  option and should be behind a preference if added at all.

### F-MW-13 — Transport buttons + eject

- **Source:** `draw_main.cpp:356-379` (`draw_buttonbar`), `:27-40` (`draw_eject`),
  `cbuttons.bmp` 136 × 36.
- **Behaviour:** 5 cells at `x = 16 + {0,23,46,69,92}`, width 23 (last 22), `y=88`, height 18; rows
  `y=0` up / `y=18` down; a press repaints only the pressed cell. Eject is a separate 22 × 16 at
  `(136,89)` from `(114,0|16)` — i.e. a 6 px gap after the button bar, and 1 px lower.
- **Port plan:** already present (`skin_controls.blood:287 draw_transport_hits`), but MacAMP's spacing must
  be corrected to the 23 px pitch with the odd last cell and the detached eject.
- **Verdict:** `PORT`.
- **GD spec.** Cell 23 × 18, pitch 23, `y=88`; eject 22 × 16 at `(136,89)`. Two states each (up/down),
  down = sprite swap only. Icons are light-on-dark `#BDCED6` glyphs; the pressed sprite in the default skin
  is *darker* and shifted 1 px down.

### F-MW-14 / F-MW-15 — Shuffle and repeat toggles

- **Source:** `draw_main.cpp:601-628`, `Ui.cpp:790-862`, `shufrep.bmp` 92 × 85.
- **Behaviour:** shuffle 47 × 15 at `(164,89)` from `(28, row)`; repeat 28 × 15 at `(210,89)` from
  `(0, row)`; `row = (on?30:0) + (pressed?15:0)`. Both are **latches** with 4 art states. Like *every*
  control in the classic UI, the action fires **on mouse-up inside the button** (`Ui.cpp:790-861`,
  `case -1`), and dragging off cancels. This is uniform across the app — there is no press-on-down anywhere
  in the classic chrome.
- **Port plan:** port state machine including the up-on-release timing and drag-off cancel.
- **Verdict:** `PORT`.
- **GD spec.** Shuffle 47 × 15, repeat 28 × 15, both baseline `y=89`; lit state = gold/amber glyph
  (`#ECCE7A` sampled from gen.bmp accents), unlit = `#4A5A6B`. 4 states: off, off-pressed, on, on-pressed;
  the "on-pressed" state must not fall back to "off-pressed".

### F-MW-16 — EQ and PL toggles

- **Source:** `draw_main.cpp:680-700` (`draw_eqplbut`), `Ui.cpp:714-789` (`do_peeq`).
- **Behaviour:** a 46 × 12 rect at `(219,58)` split into two 23 × 12 cells; EQ sprite
  `x = pressed?46:0`, `y = 61 + (on?12:0)`; PL sprite `x = +23`, same y. So both toggles live in one
  bitmap band and share rows.
- **Port plan:** port as two 23 × 12 cells with the shared sheet semantics.
- **Verdict:** `PORT`.
- **GD spec.** 23 × 12 per cell, 46 px total at `(219,58)`; pressed/hover art is a 1 px sunken bevel;
  "on" state lights the letter (`#00C6FF` accent in the default skin). No text label other than the
  single letter glyph.

### F-MW-17 — Spectrum analyser / oscilloscope (main window)

- **Source:** `draw_sa.cpp:16-…` (`draw_sa`), `SA.cpp:215/246` (vis callback), `draw.cpp:440-442`
  (76 × 16 BGRA DIB section), `SPEC.BMP` 66 × 16 (legacy 2.x backdrop).
- **Behaviour:** the host owns a 76 × 16 pixel buffer (76 × 32 in double-size, 37 columns in shade) filled
  with **indices into the 24-entry `viscolor` table**; the renderer supports spectrum
  (`config_sa==1`), oscilloscope (`config_sa==2`), three "fire" variants (`config_safire&3`), a peak-dot
  overlay (index 23), configurable falloff and peak-falloff speeds, and a 4-bar averaging mode
  (`config_safire&32` disables it). Painting is delegated to the visualisation plugin through the vis API —
  the *host* only supplies the buffer and blits it.
- **Port plan:** MacAMP already has `app/spectrum.blood` (224 lines) with its own analyser. Keep it, but
  (a) match the 76-column grid and 16-row quantisation so it reads as the same instrument, (b) expose
  `viscolor` 24-colour mapping, (c) support the shade 37-column variant, (d) do not add smoothing beyond the
  falloff ladder (Winamp's bars are deliberately steppy).
- **Verdict:** `PORT-ADAPT` (own implementation, same instrument).
- **GD spec.** Grid 76 columns × 16 rows (4 px per cell at 4×), no gaps between bars in "solid" fire mode,
  1 px gaps otherwise. Colour ramp from `viscolor.txt`, default skin: dark blue → cyan → green → yellow →
  red, peak dot at the brightest index (`#FFFFFF`-ish). Oscilloscope is 1 px wide, 2 px minimum height,
  connects adjacent samples (see the three `safire>>2` trace modes: dots, connected, filled).

### F-MW-18 — Double-size mode

- **Source:** `config_dsize` (`config.h`), `main_mouse.cpp:16 ScaleMouseButtons`, draw path scaling in
  `draw_paintDC` (2×2 stretch), clutterbar cell 4.
- **Behaviour:** the whole main window is rendered at 2× (550 × 232) by `StretchBlt` of the 275 × 116
  buffer; pointer coordinates are divided by 2 before hit-testing; the analyser buffer becomes 76 × 32.
  Skins stay 1:1 — double size is a *pixel doubling*, deliberately chunky.
- **Port plan:** `DEFER`. MacAMP renders at 4× already; adding a 2× "double size" that *upscales the
  logical canvas* is straightforward (`canvas_scale = 8`) but interacts badly with vector anti-aliasing,
  and no macOS user expects it. If implemented, make it a "Chunky" skin variant, not a runtime toggle.
- **Verdict:** `DEFER` (document as intentionally unsupported).
- **GD spec.** If built: integer 2× nearest-neighbour, no filtering, hit regions divided by 2 with
  `floor`, cursor hotspot unchanged.

### F-MW-19 — Easy move / whole-window drag

- **Source:** `config.h:112` `config_easymove DEF_VAL(1)`, `Ui.cpp:231-243` (`do_titlebar`),
  `Equi.cpp:315`, `Peui.cpp:567`, `embwnd.cpp:63`.
- **Behaviour:** when `config_easymove` is set (default **on**), grabbing *any* non-interactive part of the
  window body drags the window; the caption always drags regardless. With it off, only `y < 14` drags.
- **Port plan:** implement — this is what makes the small window feel grabbable. In Blood: a
  `drag_anywhere` flag consulted by the hit map after widget tests.
- **Verdict:** `PORT`.
- **GD spec.** No visual change. Cursor becomes the move cursor over the draggable body (`TitleBar.cur`
  / `IDC_MOVEMAIN`).

### F-MW-20 — Always-on-top latch

- **Source:** `Set.cpp:917 set_aot`, clutterbar cell 2, `config_aot`, `config_aot_drop_all`.
- **Behaviour:** toggles `HWND_TOPMOST` per window; the clutterbar AOT cell reflects state. AOT is applied as
  a *stack order* across all open Winamp windows so that docking still works (a topmost main window must not
  slide under its own EQ).
- **Port plan:** macOS: `NSWindow.level = .floating` for the whole window group. `PORT`.
- **Verdict:** `PORT`.
- **GD spec.** Clutterbar cell 2 lit `#EFFFFF` when on.

### F-MW-21 — Easter egg ("NULLSOFT")

- **Source:** `main.cpp:129` `eggstr[] = "NULLSOFT"`, `main.cpp:1477-1493` (WM_KEYDOWN matcher),
  `draw_main.cpp:111-138` (alternate caption rows), `djegg.bmp` (About art).
- **Behaviour:** typing the 8 letters (case-insensitive, anywhere in the main window, tracked across
  keystrokes with a resettable index) toggles `eggstat`, which swaps the caption strip to the *egg* rows
  (`l += 57` / `+72`) and enables the About-box easter egg. It only affects non-shade mode
  (`draw_main.cpp:116`).
- **Port plan:** implement in phase 4 as a pure delight feature; it costs ~20 lines and is a genuine part of
  Winamp's identity.
- **Verdict:** `DEFER`.
- **GD spec.** Alternate caption art only; no other visual change.

### F-MW-22 — Drag & drop onto the main window

- **Source:** `main.cpp` `WM_DROPFILES` → playlist add + play; `peui`/`Pledit.cpp` for the PL window.
- **Behaviour:** dropping files on the main window *appends to the playlist and starts playing the first*;
  dropping on the playlist editor *inserts at the drop position* if the drop lands between rows. Dropping a
  `.wsz`/`.zip` **swaps the skin** (`Skin_Load`). Dropping a `.wal` switches to the modern engine.
- **Port plan:** Blood/macOS: `NSWindow` drag destination; map drop location → behaviour table.
- **Verdict:** `PORT`.
- **GD spec.** No drop indicator in classic mode (the row highlight in the PL is the only feedback).

### F-MW-23 — Caption text (OS title)

- **Source:** `Set.cpp:45 set_caption`, `main_timer.cpp:104` (`set_caption(!playing, "%s - %S", …)`),
  `config_dotasknum`.
- **Behaviour:** `"<Artist> - <Title> - Winamp"` for the OS title (taskbar, Alt-Tab), with an optional track
  number prefix. Classic chrome shows *no* caption text, so this is purely for the window manager.
- **Port plan:** set `NSWindow.title` and `representedURL` accordingly; hide the native titlebar.
- **Verdict:** `PORT-ADAPT`.
- **GD spec.** N/A (no on-screen text in classic chrome).

---

---

## 5. Equalizer window (`275 × 315`)

`draw_eq.cpp` mirrors the main window's design: one 275 × 315 offscreen buffer, `eqmain.bmp` blitted whole,
then widgets. `config_eqdsize` doubles it to 550 × 630 (`draw_paintDC_eq`, `draw_eq.cpp:260-288`).

### F-EQ-1 — Background and caption

- **Source:** `draw_eq.cpp:140-165` (`draw_eq_tbar`), `eqmain.bmp` 275 × 315.
- **Behaviour:** caption 275 × 14 at `(0,0)` from `eqmain.bmp (0, 134)` active / `(0, 149)` inactive.
  **The EQ has no minimise button and no window menu** — only shade (if `eq_ex.bmp` present) and close.
- **Port plan:** MacAMP's `panels.blood:84 eq_panel` is an in-window panel with no chrome. Extract it into a
  real window with this caption.
- **Verdict:** `PORT`.
- **GD spec.** Caption 14 px; active `#39395A` body + 1 px `#EFFFFF` top bevel; inactive uses a *different
  bitmap row* (skins commonly darken it). Typography: none (wordmark art only).

### F-EQ-2 — Sliders: preamp + 10 bands

- **Source:** `draw_eq.cpp:166-185` (`draw_eq_slid`), `Equi.cpp:198-278` (`do_sliders`).
- **Behaviour:** 11 sliders, 14 × 63 tracks at `y=38`; x positions **21** (preamp) then
  `78 + 18*(n-1)` → 78, 96, 114, 132, 150, 168, 186, 204, 222, 240. Thumb 11 × 11 at
  `(xp+1, 38 + 63 - 12 - ((63-pos)*52)/64)` — i.e. **52 px of travel**, 11 px thumb, and the thumb is
  1 px inset from the track's left. Track art is chosen by `n = 27 - pos*28/64`: `n < 14` uses row
  `y=164` (`x = 13+n*15`), else row `y=229` (`x = 13+(n-14)*15`) — the two bands are the "below 0 dB" and
  "above 0 dB" halves of the trough art.
- **Interaction:** grab preserves the click offset inside the thumb, otherwise the thumb centres under the
  cursor (offset 5). Value `= ((y - offs - 39) * 64) / 52`, clamped 0..63, where **0 = +12 dB, 31 = 0 dB,
  63 = −12 dB**. Values 30–32 snap to 31 *unless Shift is held* (`Equi.cpp:236-237` — a 5.66 change to allow
  7 % balance). While dragging, the main-window ticker shows `"EQ: <band>: +3.5 dB"`, and the PL/EQ
  position bar is disabled for the duration.
- **Port plan:** MacAMP has `ui.blood:212 paint_eq_slider` + `panels.blood` sliders with a −12..+12 dB
  display. Port (a) the 64-step ladder with the 31 detent + Shift override, (b) 52 px travel geometry,
  (c) the ticker readout (needs the multi-window ticker from F-MW-9).
- **Verdict:** `PORT`.
- **GD spec.** Track 14 × 63 with a 1 px inset groove; thumb 11 × 11, gold plate (`#F4EAC7`/`#AF9861`) with
  a 1 px dark outline, 2 px bright centre band (the classic "fader cap"). At 4×: 56 × 252 track, 44 × 44
  thumb. Motion: thumb jumps per step (no interpolation); the graph redraws synchronously on every move
  (`draw_eq_graphthingy` after `draw_eq_slid`), so the curve *is* the drag feedback.

### F-EQ-3 — Response graph + preamp line

- **Source:** `draw_eq.cpp:196-236` (`draw_eq_graphthingy`).
- **Behaviour:** 113 × 19 backdrop at `(86,17)` from `eqmain.bmp (0,294)`. A 1 px horizontal **preamp line**
  at `y = 17 + 18 - preamp*19/64` from `eqmain.bmp (0,314)`. The curve itself is a **Catmull-Rom-ish spline
  through 12 keys** (`pl_Spline`, 10 band values + 2 clamped endpoints), sampled 109 times (one 1 px column
  per sample at `x = 88..196`), each column drawn as a vertical 1 px run from the sprite's curve colour row
  (`eqmain.bmp (115, 294+y)`) — so the curve is *drawn from the skin's own 1 px line strip*, never stroked.
- **Port plan:** MacAMP's `ui.blood:237 paint_eq_graph` already draws a spline. Match: 12 keys, endpoints
  clamped to the first/last band, 109 samples, **1 px columns with no anti-aliasing** (classic Winamp's
  curve is aliased and stepped; a smooth 2 px vector stroke looks wrong at 1×, acceptable at 4× but should
  still be 1 px *logical* = 4 px device, not 8).
- **Verdict:** `PORT`.
- **GD spec.** Graph 113 × 19 at `(86,17)`; axis lines are part of the skin backdrop; curve colour default
  `#00C6FF`-family (sampled from `eqmain.bmp` line strip). No gradient fill under the curve — **flat, 1 px**.
  Preamp line: 1 px, spans the full 113 px, colour = the same curve ink at 50 % perceived intensity.

### F-EQ-4 — ON / AUTO buttons

- **Source:** `draw_eq.cpp:186-195` (`draw_eq_onauto`), `Equi.cpp:167-197` (`do_togbuts`).
- **Behaviour:** ON 25 × 12 at `(14,18)`, AUTO 33 × 12 at `(39,18)`; sprite x offset
  `10 + (pressed?118:0) + (on?59:0)`, all at `y=119`. Four states each (off, off-down, on, on-down).
  ON gates the DSP; AUTO loads an auto-preset per track (`config_autoload_eq`).
- **Port plan:** port both with 4 states; MacAMP's eq_panel has an enable toggle only.
- **Verdict:** `PORT`.
- **GD spec.** 25/33 × 12, 1 px bevel; "on" lights the letter in `#00C6FF`; pressed = sunken 1 px shift.

### F-EQ-5 — Quick-set buttons (all up / flat / all down)

- **Source:** `Equi.cpp:279-311` (`do_quickbuts`).
- **Behaviour:** three stacked hit rects at `x 42..67`, `y 33..42 / 65..74 / 92..101`. On release they set
  **all 10 bands** to `0` (+12 dB), `31` (flat), `63` (−12 dB) respectively, redraw every slider and the
  graph. There is no visual pressed state beyond the button art; they are momentary.
- **Port plan:** add to the EQ window; they are the fastest way to demonstrate EQ responsiveness.
- **Verdict:** `PORT`.
- **GD spec.** Three 25 × 9 buttons in the left margin of the graph area; each shows a tiny curve glyph
  (rising / flat / falling) baked into `eqmain.bmp`.

### F-EQ-6 — Presets button

- **Source:** `draw_eq.cpp:131-139`, `Equi.cpp:145-166` (`do_presetbutton`).
- **Behaviour:** 44 × 12 at `(217,18)` from `eqmain.bmp (224, 164|176)`. Left-click opens the presets menu
  (Load / Save / Presets submenu built from `winamp.q1` + the factory list), right-click opens the same menu
  at the cursor. Saving writes `winamp.q1`.
- **Port plan:** port; MacAMP's `panels.blood:3 PRESET_OPTIONS` has 12 factory presets already — reuse them
  as the menu contents and add a "Save preset…" entry writing a plist/`.q1`-compatible file.
- **Verdict:** `PORT`.
- **GD spec.** 44 × 12 at `(217,18)`, 1 px bevel, label "PRESETS" in the skin's bitmap/TrueType font.

### F-EQ-7 — EQ windowshade (requires `eq_ex.bmp`)

- **Source:** `draw_eq.cpp:140-165` (shade branch), `:237-259` (`draw_eq_tbutton`),
  `config_eq_ws`, `enable_eq_windowshade_button`.
- **Behaviour:** with `eq_ex.bmp` present the EQ can collapse to **275 × 14**. The strip is
  `eq_ex.bmp (0, 0|15)`. It carries **volume and balance thumbs** (3 × 7 each) — volume at
  `x = 63 + 94*vol/255`, pan at `x = 166 + 39*(pan+128)/255` — plus shade-close at `(264,3)` from
  `(11, 38+b3*9)` and unshade at `(254,3)` from `(1,47)`. Without `eq_ex.bmp` the shade button is not drawn
  at all unless `enable_eq_windowshade_button`.
- **Port plan:** implement, but only expose the EQ shade button when the skin supplies the art (otherwise a
  dead button). MacAMP has no eq_ex equivalent today → phase 2.
- **Verdict:** `PORT` (phase 2).
- **GD spec.** 275 × 14; volume/pan mini-thumbs 3 × 7 with 3 art positions each; no title text, no ticker.

### F-EQ-8 — EQ window controls

- **Source:** `draw_eq.cpp:237-259`, `Equi.cpp:351-378` (`do_titlebuttons`).
- **Behaviour:** close 9 × 9 at `(264,3)` from `eqmain.bmp (0, 116 + b3*9)` (three states: up, down, and a
  third "disabled/off" state at `+18`); shade at `(254,3)`. **No minimise, no menu button.**
- **Port plan:** cross-ref §11; keep the asymmetry (it matters — the EQ is the only window without a
  minimise button).
- **Verdict:** `PORT`.
- **GD spec.** 9 × 9 at `(264,3)`, 2 px from the right edge; three art states.

---

## 6. Playlist editor window (`config_pe_width × config_pe_height`)

### F-PL-1 — Sizing model

- **Source:** `Pledit.cpp:700-720`, `draw_pe.cpp:644-700`.
- **Behaviour:** minimum **275 × 116**; width free (but layouts switch at `width >= 350` for the mini-vis and
  at `width >= 125+150+75` for its full form); height quantised to `20 + n*29 + 38` unless
  `config_embedwnd_freesize`. Resizing from the corner grip; the window snaps its height to whole rows on
  release. Shade = height 14 (`config_pe_height == 14`), width unchanged.
- **Port plan:** MacAMP's `playlist.blood:4 PLAYLIST_VISIBLE_ROWS = 3` hard-codes 3 rows — replace with the
  derivation `(h - 38 - 20 - 2) / row_height` so the panel can be any height.
- **Verdict:** `PORT`.
- **GD spec.** Row pitch = measured font height (default 12 px at 8 pt → 13 px rows in practice); left
  gutter 12 px; right gutter 20 px total = 5 px side strip + 8 px scrollbar + 7 px side strip.

### F-PL-2 — Caption bar (20 px, tiled)

- **Source:** `draw_pe.cpp:456-561` (`draw_pe_tbar`), `Pledit.bmp` 280 × 186.
- **Behaviour:** caption is **20 px tall** (not 14). Composition, left to right:
  `25 × 20` from `(0, state)` → alternating `12`/`25` px tiles from `(127, state)` to centre the middle
  block → **`100 × 20` centre block** from `(26, state)` (the title/ticker window) → more 25 px tiles from
  `(127, state)` → `25 × 20` from `(151|153, state)`. `state = active ? 0 : 21` (rows 21 px apart, so the
  PL's two caption states are *adjacent* rows, unlike the main window's 15 px spacing).
- **Port plan:** reproduce the tiling exactly — it is what makes a PL of any width look like Winamp
  (the tiles are the "cassette" pattern).
- **Verdict:** `PORT`.
- **GD spec.** 20 px tall; tiles 25 px (12 px for the odd remainder); centre block 100 px; text block
  x = centre ± 50. Palette `#383858` body, `#000000` inset, `#FFFFFF` hairline. No shadow.

### F-PL-3 — Caption title (ticker, shade and normal)

- **Source:** `draw_pe.cpp:247-275` (`draw_pe_song` with `pos < 0`), `:562-612` (`draw_pe_timedisp`).
- **Behaviour:** the PL title is drawn with the **TrueType font** (`mfont`), uppercased (`CharUpperW`),
  at `ypos = config_bifont ? 4 : 2`, `x = 4`, clipped to `w-29`; foreground/background from
  `Skin_PLColors[0]/[2]`. In normal mode the same routine draws it into the 100 px centre block. The time
  display is bitmap-font 5 × 6 at `x = w-86`, `y = h-15` with a 4 px first slot and a 3 px minus
  (`text.bmp (75,6)`) in remaining mode.
- **Port plan:** MacAMP draws a static playlist title; add the uppercasing and the y=2 placement (the 1 px
  difference between bitmap/TrueType mode is real).
- **Verdict:** `PORT`.
- **GD spec.** Uppercase, left-aligned at x=4, 2 px from the top; ellipsis truncation; time at bottom-right
  in 5 × 6 bitmap cells (`#00F800`).

### F-PL-4 — Row rendering (the part everyone gets wrong)

- **Source:** `draw_pe.cpp:247-455` (`draw_pe_song`), `draw_pl2` (`:701-794`).
- **Behaviour:**
  - Rows start at `y = 20`, `x = 12`, right edge `w-20`; each row is `pe_fontheight` tall.
  - Colours: `sel&1` → background `Skin_PLColors[3]` + `selbrush`; else `Skin_PLColors[2]` + `normbrush`;
    `sel&2` (the *currently playing* row) → foreground `Skin_PLColors[1]`, else `[0]`.
  - The **time** (`" m:ss "`, with a leading and trailing space) is drawn right-aligned and *subtracted from
    the text's rect*, so a long title ellipsises around the time.
  - After the text, a `Rectangle()` fills from the end of the text to the right edge with the row brush —
    that is why skins' row backgrounds only appear where text didn't reach, and why a 1 px seam can appear.
  - The first row's top strip (`y 20..23`) and the last row's bottom strip are filled with `normbrush` to
    close the list frame.
  - Text uses `DT_END_ELLIPSIS` (…), never clipping; RTL is supported via `config_pe_direction`.
  - **Bitmap-font mode** (`config_bifont=1`) uses a completely separate branch that draws 5 × 6 cells and
    the time in a 10-char buffer, with column positions computed from `5 * char index` — the two modes
    differ by 1 px vertically (hence the `ypos = 4 : 2`).
- **Port plan:** MacAMP's playlist rows are simpler (fixed columns). Port the time right-alignment with
  rect subtraction and the ellipsis rule; skip the `Rectangle` fill trick (a full-row fill is visually
  identical in a vector renderer provided the inset matches).
- **Verdict:** `PORT-ADAPT`.
- **GD spec.** Row height = font height (13 px default); 12 px left inset, 20 px right inset; selected row
  `#00C6FF` background with near-black text; playing row keeps the selection background but switches text
  to `Skin_PLColors[1]` (default white); alternating rows are *not* used in classic PL.

### F-PL-5 — Bottom bar (38 px) and the button strip

- **Source:** `draw_pe.cpp:644-700` (`draw_pl`), `:188-246` (`draw_pe_addbut`/`rembut`/`selbut`/`miscbut`),
  `Pledit.cpp:144-183` (hit regions).
- **Behaviour:** bottom bar is **38 px**: `125 × 38` from `(0,72)` (contains ADD/REM/SEL/MISC sprites at
  `x = 14, 43, 72, 101`, each 22 × 18, y = `h-30`) → alternating `25 × 38` tiles from `(179,0)` → optional
  `75 × 38` mini-vis panel from `(205,0)` (only when `width >= 350`) → `150 × 38` right block from
  `(126,72)` (contains the time and the LIST button at `x = w-44`).
  Add/Rem/Sel/Misc are **dropdown buttons**: click opens the menu, it does not cycle.
- **Port plan:** MacAMP's `pl_panel` has add/remove buttons; restructure into the 38 px bar with the 4
  dropdowns + LIST, and add the mini-vis.
- **Verdict:** `PORT`.
- **GD spec.** 38 px bar; 5 buttons 22 × 18 at `y = h-30`; button face `#BFCDD3` with `#4E586E` shadow;
  the 75 × 38 mini-vis frame is a recessed black well with a 1 px `#798A9E` border.

### F-PL-6 — Scrollbar

- **Source:** `draw_pe.cpp:207-246` (`draw_pe_vslide`), `Pledit.bmp`.
- **Behaviour:** custom scrollbar at `x = w-15`, **8 px wide**, track from `y=20` to `y=h-58`, thumb
  **8 × 18** from `(52,53)` up / `(61,53)` pressed, groove tiled 8 × 29 from `(36,42)`
  (`draw_pe.cpp:207-245`). It is flanked by side strips: 5 px at `w-20` and 7 px at `w-7`
  (`draw_pe.cpp:660-668`), so the **right gutter is 20 px = 5 + 8 + 7**. Up/down arrows are hit zones at the
  ends of the groove (`Pledit.cpp`), not separate bitmaps in this build. Clicking the groove pages by a
  screenful (`ID_PE_SCROLLUP/DOWN`).
- **Port plan:** MacAMP's `ui.blood:274 paint_vscrollbar` exists; align to 8 px width, 18 px thumb, 5 px
  arrows.
- **Verdict:** `PORT`.
- **GD spec.** 8 px wide; thumb 8 × 18 with a 1 px bevel; arrows 8 × 5; groove `#798A9E`/`#000000` dither.

### F-PL-7 — Mini-visualiser panel

- **Source:** `draw_pe.cpp:692` (`75 × 38` from `(205,0)`), `Pledit.cpp:153-158` (right-click opens
  `g_submenus_vis`).
- **Behaviour:** when the window is ≥ 350 px wide, a 75 × 38 visualiser sits in the bottom bar, left of the
  right block; it renders the same analyser data as F-MW-17 at low resolution. Right-clicking it opens the
  visualisation options submenu.
- **Port plan:** port; it is a lovely detail and cheap (`spectrum.blood` can render at 75 × 38).
- **Verdict:** `PORT`.
- **GD spec.** 75 × 38 recessed well; bars 1 px wide with 1 px gaps in a 37-column grid; same `viscolor`
  ramp; no labels.

### F-PL-8 — Playlist windowshade (14 px)

- **Source:** `draw_pe.cpp:247-253` (pos<0 branch), `config_pe_height == 14`.
- **Behaviour:** collapses to 14 px; the bar shows the **uppercased current title** at `x=4, y=2`, the time
  at the right, the caption tiles, close + shade buttons, and the resize grip. Unlike the main window, the
  PL **does** show a marquee in shade mode.
- **Port plan:** implement with F-SH-3.
- **Verdict:** `PORT`.
- **GD spec.** 14 px tall; title 2 px from top, 4 px from left, uppercase, ellipsis; time 5 × 6 bitmap
  digits at the right. No visual change on focus except the caption row swap.

### F-PL-9 — Playlist context menus and row interactions

- **Source:** `Pledit.cpp:144-345` (`PE_OnRButtonUp`), `:346-433` (LButtonUp/Down/DblClk/MouseMove),
  `:381-433` (`PE_OnLButtonDblClk`).
- **Behaviour:** right-click selects the row under the cursor (unless Ctrl, which toggles), forces a
  repaint, then opens the row menu (Play / Queue / File info / Rating / Remove / Sort / …). Right-click on
  the four bottom-bar buttons opens the *same* menus as their left-click dropdowns. Double-click plays the
  row. Ctrl+click extends selection; Shift+click extends a range; dragging rows reorders them.
- **Port plan:** port the select-then-menu ordering (it is why the menu acts on the row you right-clicked).
- **Verdict:** `PORT`.
- **GD spec.** N/A (native menu), but: the menu must appear at the cursor, flipped when near the bottom
  edge (`ensureInScreen`, `menuv5.cpp:538`).

### F-PL-10 — List-of-playlists dropdown

- **Source:** `menuv5.cpp:490-513` (`V5_PE_ListOfPlaylists_Menu`).
- **Behaviour:** the LIST button opens a menu of all `.m3u`/`.pls` in the playlist directory, plus
  Save/Load/New. This is the 5.5+ "multiple playlists" feature surfaced in the classic UI.
- **Port plan:** `DEFER` (needs the library/playlist-file subsystem, doc 02).
- **Verdict:** `DEFER`.

---

## 7. Video window

### F-VW-1 — Frame and sizing

- **Source:** `draw_vw.cpp:116-162` (`draw_vw`), `:59-115` (`draw_vw_tbar`), `video.bmp` 234 × 119.
- **Behaviour:** caption 20 px (same tiling scheme as the PL: 25 / 100 centre / 25, `state = active?0:21`);
  left border **11 px** (`(127,42)`), right border **8 px** (`(139,42)`), bottom bar **38 px**
  (`125 × 38` from `(0,42)`, tiles from `(127,81)`, right block from `(0,81)`); video content area is
  therefore `(11,20) … (w-8, h-38)`. Any window size is legal — the borders are tiled and `StretchBlt`ed for
  remainders, so a 640 × 480 video window is just a lot of tiles. Minimum size **275 × 116**
  (`videoui.cpp:181-182`: `x < 275 → 275`, `y < 20+38+29+29 → 116`); unless free-size is on, the size is
  quantised to `x += 24; x -= x%25; y += 28; y -= y%29` (`videoui.cpp:175-180`).
- **Port plan:** MacAMP has no video window. If/when video lands, reuse the PL chrome code (identical tiling)
  — that is exactly what Winamp does.
- **Verdict:** `DEFER` (no video pipeline yet), but the *chrome* is free once F-PL-2 exists.
- **GD spec.** Caption 20 px; borders 11/8 px; bottom 38 px; the video is inset into a black well with a
  1 px `#000000` frame.

### F-VW-2 — Mini buttons (5) and info string

- **Source:** `draw_vw.cpp:34-58` (`draw_vw_mbuts`), `:163-204` (`draw_vw_info`), `videoui.cpp:21-98`.
- **Behaviour:** five 15 × 18 buttons at `x = 9 + 15*i`, `y = h-29`, hit zone `x 9..89`, sprites
  `(9+15*i, 51)` up / `(158+15*i, 42)` down (`videoui.cpp:99-141`): **0 = fullscreen**, **1 = zoom 100 %**,
  **2 = zoom 200 %**, **3 = TV/always-on-top toggle**, **4 = plugin context menu** (`WM_RBUTTONUP` to the
  video plugin). The caption has **only a close button** (`videoui.cpp:72-97`); fullscreen is otherwise
  reached by double-clicking the video area and by `Alt+Enter`. Resize grip is the bottom-right 20 × 20
  corner (`videoui.cpp:146-…`: `w-x + h-y <= 30`). The info string ("Title - Artist", codec info) is drawn
  at `(92, h-27) … (w-25, h-13)` in `Skin_PLColors[4]` on `[5]`.
- **Port plan:** `DEFER` with F-VW-1.
- **Verdict:** `DEFER`.
- **GD spec.** 15 × 18 buttons, 15 px pitch, 9 px inset from the left; info text 8 px, single line, clipped.

### F-VW-3 — Video OSD bar

- **Source:** `VideoOSD.cpp:92-520` — colours at `:10-21`, layout at `:283-470`, timer at `:252-256`,
  hit-test at `:134-227`.
- **Behaviour:** on mouse-over (or on state change) a translucent-looking bar appears **at the top** of the
  video area for **3000 ms**: a centred row of widgets — progress bar (hidden for live streams), elapsed /
  total text, rewind / ffwd 5 s, play state glyph (`Webdings` at `OSD_TEXT_SIZE`), volume meter. Colours:
  text `RGB(192,192,192)` with white highlight `RGB(255,255,255)`, volume bar `RGB(0,0,192)` on
  `RGB(0,0,64)`, black background fill. Widget widths are measured with `DrawText(DT_CALCRECT)` and centred.
- **Port plan:** `DEFER`. When built, keep 3 s timeout and the top placement, but drop the Webdings glyphs
  for SF Symbols.
- **Verdict:** `DEFER`.
- **GD spec.** Bar height = max widget height; background `#000000` at full opacity (not translucent — it is
  a plain fill), text `#C0C0C0`, active text `#FFFFFF`, volume fill `#0000C0` on `#000040`. No motion other
  than appear/disappear (no fade).

---

## 8. Generic / skinned plugin windows (`gen.bmp`, `genex.bmp`)

This is a *second, independent* skinning system inside the classic app, used for plugin windows, the media
library and dialogs. It is much more capable than the classic bitmap blits — it has real hit-testing,
resizing, and a proportional bitmap font.

### F-GW-1 — Border geometry and hit-test

- **Source:** `skinWindow.cpp:66-82` (constants), `:251-281` (`SkinWindow`), `:659-703`
  (`OnNcCalcSize`), `:733-803` (`OnNcHitTest`), `:545-649` (`DrawBorder`).
- **Behaviour:** a skinned window has `BORDERWIDTH_LEFT 11`, `TOP 20`, `BOTTOM 14`, right **8**
  (`skinWindow.cpp:66-69`), a 9 × 9 close button at `right - 11, top + 3`
  (`CLOSEBUTTON_OFFSET_X -11`, `:393-413`), and a **20 × 20 sizer grip** in the bottom-right
  (`SIZERGRIP_WIDTH/HEIGHT 20`, `:81-82`). Hit-test returns `HTCAPTION` for the caption, `HTCLOSE` for the
  button, `HTBOTTOMRIGHT` for the grip, and the eight resize edges for the borders — i.e. it behaves like a
  real window.
- **Port plan:** this is the best *architecture* in the classic codebase and should be the model for
  MacAMP's window layer, even though the art comes from `gen.bmp`.
- **Verdict:** `PORT-ADAPT` (architecture only).
- **GD spec.** Borders 11/20/8/14; close 9 × 9 at (−11,+3); grip 20 × 20.

### F-GW-2 — Caption composition with a proportional bitmap font

- **Source:** `skinWindow.cpp:282-392` (`GetTextWidth`, `DrawText`), `:414-544` (`DrawCaption`,
  `DrawCaptionEx`), `draw_embed.cpp:19-76` (`calcTBFontTextWidth`, `drawTBText`).
- **Behaviour:** caption is built from 25 × 20 cells at `gen.bmp x = 0` (left), `26` (left-of-centre),
  `78` (centre-fill), `104` (right-of-centre), `130` (right), rows `y = 0/20/40` for active/inactive/…
  Text is drawn with the `gen.bmp` bitmap font (7 px tall, per-glyph widths from
  `titlebar_font_widths[]`), centred when it fits, otherwise **clipped with a trailing ellipsis** and the
  cells re-composed (`DrawCaptionEx`). If the title is wider than the bar the middle cell is dropped
  entirely and only left/right cells remain.
- **Port plan:** needed only if MacAMP ever hosts plugin windows. `DEFER`.
- **Verdict:** `DEFER`.
- **GD spec.** Caption 20 px; glyph height 7 px; centred; 25 px cells.

### F-GW-3 — `genex.bmp` extensions

- **Source:** `skinWindow.cpp:1107-1243` (`OnUnskin`, `OnWinampIPC`, `OnSysCommand`),
  `draw_embed.cpp:163-241`.
- **Behaviour:** `genex.bmp` (130 × 75) supplies min/max/shade/close button pairs and scrollbar parts for
  generic windows; when absent those buttons are not drawn and only close works. `OnUnskin` tears the skin
  off a live window (the "unskin" IPC), reverting to a native frame.
- **Port plan:** `REJECT` for phase 1–3.
- **Verdict:** `DEFER`.

---

## 9. Docking and snapping  ← high value, low cost

### F-DK-1 — Snap tolerance and master switch

- **Source:** `config.h:100` `config_snap DEF_VAL(1)`, `config_snaplen DEF_VAL(10)`,
  `DOCK.cpp:114` `#define CLOSETO(x,t) INREG(x, t-config_snaplen, t+config_snaplen)`.
- **Behaviour:** master enable + a tolerance in **pixels, user-configurable 0..?? on the Classic Skins prefs
  page** (default 10). Applies to every edge of every window against every other window and against the
  screen/work-area edges.
- **Port plan:** `snap_distance = 10 * 4` device px in MacAMP (scale with the canvas).
- **Verdict:** `PORT`.
- **GD spec.** No visual affordance (no guide lines, no highlights) — Winamp snapping is *invisible* until
  the window lands. Resist adding snap guides; they would be an invention.

### F-DK-2 — The snap algorithm (four passes)

- **Source:** `DOCK.cpp:109-174` (`SnapWindowToWindow`).
- **Behaviour:** given `rcSrc` (the window being dragged) and `rcDest` (a candidate neighbour), four
  independent passes, each guarded by an overlap test on the perpendicular axis:

  1. If the two windows **overlap horizontally** (`IRR` on left/right): snap `rcSrc.top` to `rcDest.bottom`
     or `rcSrc.bottom` to `rcDest.top` when within tolerance → *vertical stacking*.
  2. If they **overlap vertically**: snap `rcSrc.left` to `rcDest.right` or `rcSrc.right` to `rcDest.left`
     → *horizontal side-by-side*.
  3. If they are **already exactly adjacent horizontally** (`right == left` or `left == right`): align
     `rcSrc.top` to `rcDest.top` or `rcSrc.bottom` to `rcDest.bottom` → *top/bottom alignment*.
  4. If they are **already exactly adjacent vertically**: align `rcSrc.left/right` to `rcDest.left/right`
     → *left/right alignment*.

  Note the asymmetry: passes 1–2 look at *edges*, passes 3–4 look at *corners*, and passes 3–4 only fire
  when the windows already touch — this is why Winamp's windows "slot" together rather than merely
  approach.
- **Port plan:** implement verbatim (≈60 lines). It is the single most recognisable interaction in the
  product.
- **Verdict:** `PORT`.
- **GD spec.** None.

### F-DK-3 — Sticky window groups (move-one-move-all)

- **Source:** `DOCK.cpp:89-108` (`IsWindowAttached`), `Ui.cpp:340-360` (drag), `:490-505`
  (embed/drag variant), `DOCK.cpp:175-204` (`AdjustSnap`), `DOCK.cpp:212-…` (`FixOverlaps`).
- **Behaviour:** `IsWindowAttached` returns bit 1 if an edge is exactly touching with perpendicular overlap,
  bit 2 for the other axis. While dragging a window, every attached window is moved by the same delta, then
  `AdjustSnap` *re-flows* the group: if two windows overlap on an axis (i.e. one is being pushed into
  another), the pushed window is repositioned to sit **flush** against the pusher's edge — so dragging a
  window "into" its neighbour pushes the neighbour along, and dragging "away" leaves it behind.
  `FixOverlaps` resolves remaining intersections by pushing the *other* window out.
  In `Ui.cpp:348-351` the main-window drag explicitly offers each other window as a snap destination
  (EQ, PL, video) unless that window is itself being dragged (the `do_titlebar_clicking` bitmask).
- **Port plan:** port as a `WindowGroup` model: adjacency graph recomputed on every drag frame, group move
  applies deltas in dependency order. This is the part that makes a multi-window port feel *right*.
- **Verdict:** `PORT`.
- **GD spec.** None. Behavioural note: the pushed window does **not** animate — it jumps with the pusher,
  one frame.

### F-DK-4 — Parent/owner semantics

- **Source:** `config.h:100` `config_parent DEF_VAL(1)`, `Set.cpp:917 set_aot`.
- **Behaviour:** by preference, EQ/PL/video are **owned windows** of the main window (`config_parent`), so
  they stay above it and minimise with it, but still move independently (unlike a child window).
- **Port plan:** macOS: `addChildWindow(_:ordered:)` gives exactly this for non-minimising children;
  `NSWindow.addChildWindow` also moves the child with the parent, which is *stronger* than Winamp — so
  implement ownership manually (level + z-order + hide-on-minimise) rather than using child windows.
- **Verdict:** `PORT-ADAPT`.
- **GD spec.** None.

### F-DK-5 — On-screen clamping and Litestep interop

- **Source:** `main_timer.cpp:38-44` (250 ms after `WM_DISPLAYCHANGE` → `set_aot(-1)`),
  `config.h:103` `config_keeponscreen DEF_VAL(1)`, `options_classic.cpp:120-133`, `Set.cpp:917`.
- **Behaviour:** after a resolution/monitor change Winamp re-runs `set_aot` which clamps every window back
  onto the visible desktop. `config_keeponscreen` additionally carries two **Litestep virtual-window-manager
  interop** bits, not general macOS-relevant flags: bit 0 = "Litestep VWM compatible mode (no screen snap)"
  (note: the checkbox is *inverted* in the UI) and bit 1 = "Always on Litestep Virtual Desktops", applied by
  stamping `GWLP_USERDATA = 0x49474541` ("IGEA") on each window so Litestep recognises it.
- **Port plan:** implement the *clamping* only (macOS:
  `NSApplication.didChangeScreenParametersNotification` + a drag-time clamp to `NSScreen.visibleFrame`).
  `REJECT` the Litestep bits — they are a Windows shell hack with no macOS analogue.
- **Verdict:** `PORT` (clamping) / `REJECT` (Litestep).
- **GD spec.** None.

---

---

## 10. Windowshade mode

`F-SH-1` **Main window shade (275 × 14)**

- **Source:** `draw_main.cpp:111-138`, `Ui.cpp:184-230` (shade hit map), `DOCK.cpp:11-24`
  (`FixMainWindowRect` forces height 14), `main_timer.cpp:117` (ticker suppressed).
- **Behaviour:** the window becomes 275 × 14. Contents: caption strip (inactive/active shade rows), the
  four window buttons, a 5 × 6-digit clock at `x 130..158, y 4..10`, a 17 × 7 seeker at `(226,4)` with a
  3 × 7 three-position thumb, and **static art** for the transport/volume decoration — the shade strip's
  mini transport glyphs are *baked into `titlebar.bmp`*, not drawn by code; only hit-testing is live
  (`Ui.cpp:184-230` maps `x 167..224` to prev/play/pause/stop/next/open). No clutterbar, **no ticker**.
- **Port plan:** new `ShadeBar` view per window, height 14 logical (56 device at 4×). Needs its own hit map
  and its own ticker decision (main = none; PL = yes).
- **Verdict:** `PORT`.
- **GD spec.** 275 × 14; caption art full-bleed; clock 5 × 6 cells with 4 px advance and a 3 px colon gap;
  seeker groove 17 × 7 with 1 px inner bevel; transport glyphs 7 × 9 at 10 px pitch starting x=168; buttons
  unchanged (9 × 9 at 244/254/264). Motion: none — shade enter/exit is an instant resize (no animation in
  the source; `Main_OnLButtonDblClk` even `Sleep(200)`s to let it settle).

`F-SH-2` **Equalizer shade (275 × 14, requires `eq_ex.bmp`)**

- **Source:** `draw_eq.cpp:140-165`, `:237-259`.
- **Behaviour:** as §5/F-EQ-7: strip + **volume and balance mini-thumbs** (3 × 7, three art positions) +
  shade/close buttons. If the skin has no `eq_ex.bmp`, the EQ has no shade button at all unless
  `enable_eq_windowshade_button` is set.
- **Verdict:** `PORT` (phase 2).
- **GD spec.** 275 × 14; volume thumb centre line at `y=7`, travel `x 63..157`; pan travel `x 166..205`.

`F-SH-3` **Playlist shade (14 px, width unchanged)**

- **Source:** `draw_pe.cpp:247-275` (title) + `draw_pe_tbar`, `Pledit.cpp:704-714`.
- **Behaviour:** only the *height* collapses; the PL keeps its width. Shows an **uppercased scrolling
  title** at `(4,2)` clipped to `w-29`, the clock at `w-86, h-15`, caption tiles, close + shade buttons.
  This is the one shade bar that scrolls text.
- **Verdict:** `PORT`.
- **GD spec.** 14 px tall; 20 px caption tiles re-sliced to 14; title 2 px from top; clock 5 × 6 bitmap
  digits right-aligned.

`F-SH-4` **Shade enter/exit mechanics**

- **Source:** `Ui.cpp:577-674` (shade button), `Main_OnLButtonDblClk` (`main_mouse.cpp:241-249`),
  `WINAMP_OPTIONS_WINDOWSHADE_GLOBAL` (`main_command.cpp:402-410`), `config_windowshade` / `config_eq_ws` /
  `config_pe_height==14`.
- **Behaviour:** three independent latches, plus a *global* command (`Ctrl+W`, "windowshade global") that
  shades whichever window has focus — not all of them. Entering shade **preserves the window's x/y** and
  restores the previous height on exit (`config_pe_height_ws` remembers the pre-shade height,
  `Pledit.cpp:709-714`). Double-clicking the main caption toggles shade; double-clicking the *time* does
  not (it passes through as a click, which toggles nothing).
- **Verdict:** `PORT`.
- **GD spec.** Instant transition; no cross-fade, no size animation. The window's *top-left stays fixed* —
  the bar grows downward, so a shaded window docks flush against its neighbour.

---

## 11. Window controls — the actual matrix

`F-WC-1` **Button availability per window** (this asymmetry is a real, testable spec)

| Window | Menu | Minimise | Shade | Close | Notes |
|---|---|---|---|---|---|
| Main | ✔ (6,3) | ✔ (244,3) | ✔ (254,3) | ✔ (264,3) | only window with a menu button and a minimise |
| Equalizer | ✘ | ✘ | ✔ (254,3, optional) | ✔ (264,3) | no minimise at all |
| Playlist | ✘ | ✘ | ✔ (w-20,3) | ✔ (w-11,3) | no minimise |
| Video | ✘ | ✘ | ✘ | ✔ (w-10,3) | caption is decoration + close only |
| Generic (`skinWindow`) | ✘ | via `genex` | via `genex` | ✔ (right-11,3) | depends on `genex.bmp` |

`F-WC-2` **Button state machine**

- **Source:** `draw_main.cpp:15-26`, `Ui.cpp:577-674`, `Equi.cpp:351-378`, `draw_pe.cpp:613-636`,
  `draw_vw.cpp:218-…`, `skinWindow.cpp:393-413`.
- **Behaviour:** two-state (up/pressed) for every button in every window; the *action fires on mouse-up
  inside the button* (`case -1` in `do_titlebuttons`, `do_shuffle`, `do_peeq`, `do_vw`, `do_titlebuttons_eq`),
  and dragging off the button cancels it (`title_buttons_active` is cleared when the cursor leaves). There is
  no press-on-down anywhere in the classic chrome — the press only changes art. No hover state, no focus
  ring, no disabled state (except the EQ close button's third art state).
- **Port plan:** implement press→art only, release→action, drag-off→cancel. MacAMP currently fires on click
  which is *nearly* right but must also handle drag-off cancel.
- **Verdict:** `PORT`.
- **GD spec.** 9 × 9; pressed = sprite swap (default skin darkens + shifts 1 px down). No animation.

`F-WC-3` **Double-click semantics**

- **Source:** `main_mouse.cpp:200-250` (`Main_OnLButtonDblClk`).
- **Behaviour, verbatim:**
  - Menu button `(6..16, 4..12)` → **closes Winamp** (kills the 666 timer and sends `WM_CLOSE`).
  - Caption `y < 15, x < 244` → **toggle windowshade** (then `UpdateWindow` + `Sleep(200)` + message flush,
    to swallow the queued clicks).
  - Ticker `x 117..266, y 24..35` → **Edit ID3 tags** of the current track.
  - Analyser `x 24..100, y 43..59` (shade `x 79..117, y 5..10`) → **cycle visualisation mode**
    (`config_sa = (config_sa+2) % 3`; in shade it only toggles spectrum/oscilloscope), stopping and
    restarting the vis.
  - Elsewhere → treated as a single click.
- **Port plan:** port all five. The "double-click caption = shade" and "double-click ticker = edit tags"
  are muscle memory; the "double-click menu = quit" is a trap users rely on and should be kept (with a
  confirmation-free quit, matching Winamp).
- **Verdict:** `PORT`.
- **GD spec.** None.

`F-WC-4` **Resize grip and free resizing**

- **Source:** `skinWindow.cpp:81-82`, `videoui.cpp:146-…`, `Pledit.cpp:660-720`,
  `config.h:137` `config_embedwnd_freesize`.
- **Behaviour:** PL and video resize from a bottom-right grip; PL snaps its height to 29 px rows unless
  "Enable smooth window resizing for resizeable skinned windows" is on. Main window and EQ are **not**
  resizable (their size is a skin constant) — only double-size changes them.
- **Port plan:** macOS resizable windows for PL/video only; main/EQ fixed. Hide the native resize control so
  the skin grip is the only affordance.
- **Verdict:** `PORT`.
- **GD spec.** Grip 20 × 20 (generic windows) / the PL's own corner art; cursor `PSize.cur` →
  `NSCursor.resizeUpDown`-ish diagonal.

`F-WC-5` **Focus / activity indication**

- **Source:** `config_hilite DEF_VAL(1)`, `draw_tbar(active,…)` call sites, `Set.cpp:917`,
  `skinWindow.cpp:858-882` (`OnNcActivate`).
- **Behaviour:** when a window is not focused, its caption is drawn from the *inactive* row — but **only if
  `config_hilite` is on** ("Dim window titlebars when not in focus"). With it off, every window always
  draws the active caption. There is no other focus affordance (no border highlight, no titlebar colour
  change beyond the art row).
- **Port plan:** implement the preference; default on.
- **Verdict:** `PORT`.
- **GD spec.** Inactive caption = a distinct art row (skins commonly desaturate it); never a programmatic
  tint — the *skin* decides.

---

## 12. Context menus

`F-CM-1` **The region → menu map for the main window**

- **Source:** `main_mouse.cpp:26-199` (`Main_OnRButtonUp`), menus built in `menuv5.cpp`.
- **Behaviour:** right-click anywhere dispatches by rectangle; **anything unmatched falls through to the
  full main menu** (`hmenu = main_menu`). Coordinates are divided by 2 in double-size mode
  (`ScaleMouseButtons`, `main_mouse.cpp:16-24`). The exact map:

| Region (non-shade) | Region (shade) | Menu |
|---|---|---|
| ticker `106..265 × 25..34` | — | Song submenu (rating 0-5, autoscroll toggle, "Send to…") |
| clock `36..95 × 26..38` | `129..156 × 3..8` | Elapsed / Remaining |
| analyser `27..98 × 40..60` | `78..115 × 4..10` | Visualisation submenu (`g_submenus_vis`) |
| prev `16..36 × 88..105` | `167..175 × 3..11` | Play ▸ |
| play `37..61` | `176..185` | Play ▸ (pause/stop entries) |
| pause `62..88` | `186..195` | Play ▸ |
| stop `89..106` | `196..205` | Play ▸ |
| next `107..129` | `206..215` | Play ▸ |
| eject `136..157 × 89..104` | `215..224 × 3..11` | Eject menu (CD drives, "UpdateAudioCDMenus") |
| seek `18..262 × 73..80` (only while playing & seekable) | — | Seek submenu |
| shuffle `164..210 × 89..103` | — | Shuffle submenu (+ check state) |
| repeat `211..238 × 89..103` | — | Repeat submenu (+ check, + manual-advance) |
| EQ toggle `219..241 × 58..69` | — | EQ submenu (+ check) |
| PL toggle `242..264 × 58..69` | — | PL submenu (+ check) |
| anything else | anything else | **full main menu** |

- **Port plan:** implement as a table of `(rect, menu_id)` evaluated in order; the fallback-to-main-menu is
  essential (it is how users reach Preferences from anywhere).
- **Verdict:** `PORT`.
- **GD spec.** Native menu; must open at the cursor and flip near screen edges (`ensureInScreen`,
  `menuv5.cpp:538`). Menu items get checkmarks reflecting live state (`CheckMenuItem`).

`F-CM-2` **Menu composition**

- **Source:** `menuv5.cpp:209-409` (`V5_File_Menu`, `V5_Play_Menu`, `V5_Options_Menu`, `V5_Windows_Menu`,
  `Help_Menu`, `V5_PE_*`), `:27-194` (`MergeMenu`, `getMenuItemPos`).
- **Behaviour:** submenus are **merged at runtime** from the base template plus plugin contributions
  (`MergeMenu` with position control) — e.g. the Play menu gains entries from DSP/vis plugins. The main
  menu is: File, Play, Options, Windows, Help.
- **Port plan:** MacAMP: build the menu model as data + a plugin-merge hook; skip for phase 1, but design
  the menu model so merging is possible later.
- **Verdict:** `PORT-ADAPT`.
- **GD spec.** N/A (native).

`F-CM-3` **Playlist and EQ context menus**

- **Source:** `Pledit.cpp:144-345` (`PE_OnRButtonUp`), `menuv5.cpp:346-409` (`V5_PE_File_Menu`,
  `V5_PE_Playlist_Menu`, `V5_PE_Sort_Menu`, `V5_PE_Help_Menu`), `Equi.cpp:145-166`.
- **Behaviour:** PL: row menu (Play/Queue/File info/Rating submenu/Remove/Sort/…); the four bottom buttons
  open their own dropdown menus on right-click too; the mini-vis opens the vis menu. EQ: presets button
  opens the presets menu; the whole EQ window otherwise has no context menu.
- **Verdict:** `PORT` (PL) / `PORT` (EQ presets).

---

## 13. Preferences (classic UI pages)

`F-PR-1` **Page: "Classic Skins"**

- **Source:** `options_classic.cpp:15-134` (`ClassicUIProc`), dialog template `Winamp.rc:550-585`.
- **Behaviour:** 13 controls, all of which change classic chrome behaviour:

| Control | Label (verbatim) | Config | Default |
|---|---|---|---|
| `IDC_HIGHLIGHT` | Dim window titlebars when not in focus | `config_hilite` | on |
| `IDC_SNAP` + `IDC_SNAPW` | Dock skinned windows at [__] pixels | `config_snap`, `config_snaplen` | on, 10 |
| `IDC_CHECK2` | Enable smooth window resizing for resizeable skinned windows | `config_embedwnd_freesize` | off |
| `IDC_TTIPS` | Display tooltips in Winamp's windows | `config_ttips` | on |
| `IDC_WA_CURSORS` | Use skinned mouse cursors | `config_usecursors` | on |
| `IDC_POS_IN_SONGTICKER` | Display playlist position in the song scroller | `config_dotitlenum` | off |
| `IDC_CLUTTERBAR` | Always show Winamp "Clutterbar" in main window | `config_ascb_new` | on |
| `IDC_EQDSIZE` | Use doublesize setting on equalizer as well as main window | `config_eqdsize` | on |
| `IDC_BIFONT` | Use skinned font for main window title display (no international title support) | `config_bifont` | off |
| `IDC_BIFONT_ALT` | Use alternative font style when 'Double size' is enabled | `config_bifont_alt` | off |
| `IDC_SPLB` | Oldschool playlist button behavior | `config_ospb` | off |
| `IDC_KEEPONSCREEN` | Litestep VWM compatible mode (no screen snap) | `config_keeponscreen` bit 0 | off |
| `IDC_AOVD` | Always on Litestep Virtual Desktops | `config_keeponscreen` bit 1 | off |

- **Port plan:** implement 9 of the 13 (everything except `BIFONT_ALT`, `SPLB`, and the two Litestep
  flags — `PORT`/`REJECT` below in the matrix). Put them in a "Classic" pane in MacAMP's preferences,
  grouped exactly as above so the muscle memory transfers.
- **Verdict:** `PORT` for HIGHLIGHT, SNAP+SNAPW, TIPS, CURSORS, CLUTTERBAR, EQDSIZE, POS_IN_SONGTICKER,
  BIFONT, CHECK2. `REJECT` for SPLB, KEEPONSCREEN, AOVD, BIFONT_ALT.
- **GD spec.** Native macOS preferences list; no skinned prefs dialog (Winamp's prefs are *not* skinned in
  classic mode either — they use the 24-colour `gen.bmp` palette at most).

`F-PR-2` **Page: "Classic Skins → Visualisation"**

- **Source:** `options_classic.cpp:135-258` (`ClassicVisProc`), `set_visopts` (`Set.cpp:1271`).
- **Behaviour:** analyser mode (spectrum / oscilloscope / off), peak dots on/off, falloff speed (5 steps),
  peak falloff (5 steps), "fire" style and its 4 sub-modes, "use Winamp's colours", and a button to open
  the vis plugin's own config.
- **Port plan:** `DEFER` to the visualisation doc (04), but *reserve the prefs pane*.
- **Verdict:** `DEFER`.

`F-PR-3` **Skin selection UI**

- **Source:** `options_skin.cpp` (682 lines), `Skins.cpp:877 Skin_Random`, `skin_browser`.
- **Behaviour:** a skin browser dialog with a list + preview (`.wsz` unpacking to a thumbnail), a
  "Set skins directory" button, an "Download skins" web link, and a *drag-anywhere* `.wsz` drop target.
  Alt+S cycles skins forward.
- **Port plan:** phase 3 with the `.wsz` importer; MacAMP needs a skin picker with preview regardless
  (it ships one skin).
- **Verdict:** `PORT-ADAPT`.

---

## 14. Keyboard shortcuts

`F-KB-1` **Four accelerator tables, dispatched by focus**

- **Source:** `Winamp.rc:1888-1935` (`IDR_ACCELERATOR_MAIN`), `:1937-2014` (`IDR_ACCELERATOR_PL`),
  `:2016-2065` (`IDR_ACCELERATOR_EQ`), `:2067-2095` (`IDR_ACCELERATOR_GLOBAL`).
- **Behaviour:** each top-level window installs its own table; the *global* table is active regardless. This
  is why `Left Arrow` seeks in the main window but pans left in the EQ window — the same key, different
  meaning, resolved by which window has focus.
- **Port plan:** in MacAMP, attach the key map to the *focused window*, not the app. Blood: a
  `keymap_for(window_id)` lookup before the global map.
- **Verdict:** `PORT`.

### Main window (`IDR_ACCELERATOR_MAIN`)

| Key | Command | Meaning |
|---|---|---|
| `Z` / `Num4` | `WINAMP_BUTTON1` | previous track |
| `Ctrl+Z` | `WINAMP_BUTTON1_CTRL` | restart current track |
| `Shift+Z` | `WINAMP_BUTTON1_SHIFT` | fade-out to previous |
| `X` / `Num5` | `WINAMP_BUTTON2` | play |
| `C` | `WINAMP_BUTTON3` | pause |
| `V` | `WINAMP_BUTTON4` | stop (+ `Ctrl+V` fade-out stop, `Shift+V` stop after current) |
| `B` / `Num6` | `WINAMP_BUTTON5` | next (+ `Ctrl+B` fade, `Shift+B` next album) |
| `→` / `Num9` | `WINAMP_FFWD5S` | seek +5 s |
| `←` / `Num7` | `WINAMP_REW5S` | seek −5 s |
| `↑` / `Num8` | `WINAMP_VOLUMEUP` | volume +1/28 |
| `↓` / `Num2` | `WINAMP_VOLUMEDOWN` | volume −1/28 |
| `L` / `Num0` | `WINAMP_FILE_PLAY` | open file(s) |
| `Shift+X` | `WINAMP_FILE_PLAY` | play URL |
| `Ctrl+L` / `Ctrl+X` / `Ctrl+Num0` | `WINAMP_FILE_LOC` | open location |
| `Shift+L` / `Insert` | `WINAMP_FILE_DIR` | add directory |
| `R` | `WINAMP_FILE_REPEAT` | toggle repeat |
| `S` | `WINAMP_FILE_SHUFFLE` | toggle shuffle |
| `Shift+R` | `WINAMP_FILE_MANUALPLADVANCE` | manual playlist advance |
| `J` / `Num.` | `WINAMP_JUMPFILE` | jump to file |
| `Num1` / `Num3` | `WINAMP_JUMP10BACK` / `JUMP10FWD` | ∓10 tracks |
| `Ctrl+A` | `WINAMP_OPTIONS_AOT` | always on top |
| `Ctrl+E` | `WINAMP_OPTIONS_EASYMOVE` | easy move |
| `Ctrl+F4` | `ID_PE_CLOSE` | close playlist |
| `F3` | `WINAMP_PE_SEARCH` | playlist search |
| `F5` | `WINAMP_REFRESHSKIN` | reload skin (the classic "F5 fixes the skin") |
| `Alt+3` | `WINAMP_EDIT_ID3` | file info |
| `Alt+S` | `WINAMP_SELSKIN` | next skin |
| `Ctrl+Alt+I` | `WINAMP_EDIT_BOOKMARKS` | bookmarks |

### Playlist editor (`IDR_ACCELERATOR_PL`)

| Key | Command | Meaning |
|---|---|---|
| `Home` / `End` | `ID_PE_TOP` / `ID_PE_BOTTOM` | first / last row |
| `↑` `↓` | `ID_PE_SCUP` / `ID_PE_SCDOWN` | move selection |
| `PgUp` `PgDn` | `ID_PE_SCROLLUP` / `SCROLLDOWN` | page |
| `Space` | `ID_PE_SHOWPLAYING` | scroll to playing |
| `Enter` | `IDC_PLAYLIST_PLAY` | play selected |
| `Delete` | `IDC_PLAYLIST_REMOVEMP3` | remove |
| `Insert` | `IDC_PLAYLIST_ADDDIR` | add dir |
| `L` / `Num0` | `IDC_PLAYLIST_ADDMP3` | add file |
| `Ctrl+N` | `ID_PE_CLEAR` | new (clear) playlist |
| `Ctrl+A` | `ID_PE_SELECTALL` | select all |
| `Ctrl+I` | `IDC_SELECTINV` | invert selection |
| `Ctrl+Delete` | `IDC_PLAYLIST_CROP` | crop to selection |
| `Ctrl+R` | `ID_PE_S_REV` | reverse sort |
| `Ctrl+F` | `ID_PE_FFOD` | sort by filename |
| `Ctrl+E` | `ID_PE_ENTRY` | edit selected entry |
| `Ctrl++` / `Ctrl+-` / `Ctrl+Enter` | `ID_PE_FONTBIGGER` / `FONTSMALLER` / `FONTRESET` | font size |
| `Alt+↓` / `Alt+↑` | `ID_PE_MOVEDOWN` / `MOVEUP` | reorder |
| `Alt+Delete` | `ID_PE_NONEXIST` | remove missing files |
| `Ctrl+Alt+E` | `ID_PE_EXTINFO` | extended info |
| `Ctrl+Alt+G` | `ID_PE_PRINT` | print playlist |
| `Ctrl+Alt+A` | `WINAMP_OPTIONS_AOT` | always on top |
| `Alt+3` / `Alt+I` | `ID_PE_ID3` / `ID_PE_BOOKMARK` | file info / bookmark |
| `Ctrl+1..3` (with Shift) | `ID_PE_S_TITLE` / `_S_FILENAME` / `_S_PATH` | sort by |
| `Ctrl+Shift+R` | `ID_PE_S_RANDOM` | randomise |
| `Ctrl+Shift+Delete` | `ID_PE_CLEAR` | clear |
| `Shift+E` | `ID_PE_EDIT_SEL` | edit selection |
| (also) all transport keys | | Z X C V B, arrows→seek, ↑↓→volume, J, F3, F5, Alt+S, R, S |

### Equalizer (`IDR_ACCELERATOR_EQ`)

| Key | Command | Meaning |
|---|---|---|
| `1`..`0` | `EQ_INC1..INC10` | raise band n by one step |
| `Q`..`O` | `EQ_DEC1..DEC10` | lower band n (`Q`=band 1 … `O`=band 9) |
| `~` (`VK_OEM_3`) / `Tab` | `EQ_INCPRE` / `EQ_DECPRE` | preamp ±1 |
| `N` | `EQ_ENABLE` | toggle EQ |
| `A` | `EQ_AUTO` | toggle auto-load |
| `S` | `EQ_PRESETS` | presets menu |
| `←` `→` | `EQ_PANLEFT` / `PANRIGHT` | balance |
| `↑` `↓` | volume | |
| `Ctrl+Alt+S` | `IDM_EQ_LOADPRE` | load preset |
| (also) transport & window keys | | Z X C V B, J, Ctrl+A, Ctrl+E, Ctrl+F4, Alt+Enter |

> Note the band mapping is **1..0 for bands 1..10** and **Q W E R T Y U I O for bands 1..9** — there is no
> key for band 10 down, because `0` is the *tenth* inc key. This asymmetry is real and should be preserved
> or fixed deliberately, not accidentally.

### Global (`IDR_ACCELERATOR_GLOBAL`)

| Key | Command | Meaning |
|---|---|---|
| `F1` | `ID_HELP_HELPTOPICS` / `WINAMP_HELP_ABOUT` | help / about |
| `Ctrl+J` | `WINAMP_JUMP` | jump to time |
| `Alt+W` | `WINAMP_MAIN_WINDOW` | show main window |
| `Alt+F` | `WINAMP_MAINMENU` | open main menu |
| `Alt+M` | `WINAMP_MINIMIZE` | minimise |
| `Alt+G` / `Alt+E` / `Alt+V` / `Alt+T` / `Alt+B` | `…OPTIONS_EQ` / `PLEDIT` / `VIDEO` / `MINIBROWSER` / `BROWSER_ID` | toggle EQ / PL / video / minibrowser / browser |
| `Ctrl+P` | `WINAMP_OPTIONS_PREFS` | preferences |
| `Ctrl+T` | `WINAMP_OPTIONS_TOGTIME` | elapsed / remaining |
| `Ctrl+D` | `WINAMP_OPTIONS_DSIZE` | double size |
| `Ctrl+W` | `WINAMP_OPTIONS_WINDOWSHADE_GLOBAL` | shade the focused window |
| `Ctrl+Tab` | `WINAMP_NEXT_WINDOW` | cycle windows |
| `Ctrl+K` / `Alt+O` | `WINAMP_PLGSETUP` | plugin setup |
| `Alt+K` | `WINAMP_VISCONF` | vis config |
| `Ctrl+Shift+K` | `WINAMP_VISPLUGIN` | vis plugin |
| `Ctrl+O` / `Ctrl+S` | `ID_PE_OPEN` / `ID_PE_SAVEAS` | open / save playlist |
| `Alt+F4` | `WINAMP_FILE_QUIT` | quit |
| `Ctrl+Alt+N` | `WINAMP_NEW_INSTANCE` | new instance |
| `Ctrl+Alt+B` | `WINAMP_MAKECURBOOKMARK` | bookmark current |
| `Alt+Enter` | `WINAMP_VIDEO_TOGGLE_FS` | fullscreen |

- **Port plan:** phase 2. Split into (a) global map — always active; (b) per-window map — active for the
  focused classic window. macOS conflicts to resolve deliberately: `Ctrl+Tab`/`Ctrl+W`/`Ctrl+F4` are
  system-ish; recommend keeping Winamp's bindings since they are the point, but expose a key-map editor
  later. `REJECT` nothing here — these keys *are* the product.
- **Verdict:** `PORT`.
- **GD spec.** N/A.

`F-KB-2` **Typed-key easter egg**

- **Source:** `main.cpp:1477-1493` (see F-MW-21).
- **Verdict:** `DEFER`.

`F-KB-3` **Not-accelerator keyboard behaviour**

- **Source:** `Pledit.cpp:508-…` (`PE_WndProc` key handling for type-ahead search), `Ui.cpp:1213`
  (`ui_handlecursor`).
- **Behaviour:** in the playlist, typing letters jumps to the first matching entry (a *search-as-you-type*
  buffer with a timeout, not a dialog); `F3` opens the real search (in 5.x, the JTFE plugin). In the main
  window, no text input exists except the easter egg.
- **Port plan:** implement type-ahead in the PL (this is what users actually use); `DEFER` the F3 search
  dialog.
- **Verdict:** `PORT` (type-ahead) / `DEFER` (F3 search).

---

## 15. Tooltips

`F-TT-1` **Fixed rectangle tables, per window**

- **Source:** `Set.cpp:840-916` (`set_main_wnd_tooltip`), `:517-640` (`set_eq_wnd_tooltip`),
  `:701-839` (`set_pl_wnd_tooltip`), `:641-700` (`set_vid_wnd_tooltip`), tooltip creation/`TTM_ADDTOOL`
  in `Set.cpp`, strings in `Winamp.rc` `IDS_TOOLTIPS`.
- **Behaviour:** rect counts are **main 33** (25 normal + 8 shade), **EQ 18** (11 sliders computed in a loop
  + shade/close/EQ/AUTO/PRESETS/shade-volume/shade-pan), **PL 18**, **video 6**. Text comes from a single
  `|`-separated resource string split at startup, so a language pack translates tooltips for free; a plugin
  can override any entry via `IPC_CB_GETTOOLTIP`. Tooltips appear after the standard Win32 delay with the
  OS's own styling — they are **not skinned**. `config_ttips` disables them entirely.
- **Port plan:** implement a `HoverHint` model with `(rect, string_key)` per window, 500 ms delay, native
  macOS tooltip styling. Port the *rects* from this table, not just the strings.
- **Verdict:** `PORT`.
- **GD spec.** Native macOS tooltip (rounded, vibrancy) — classic Winamp uses the OS tooltip too, so this
  is faithful *and* native. Position: below-right of the cursor, offset (0, 20).

`F-TT-2` **Main-window tooltip rects (measured)**

- **Source:** `Set.cpp:840-916`.
- **Behaviour:** the 33 entries cover: menu, minimise, shade, close, clutterbar cells (5), volume, balance,
  seek, shuffle, repeat, an orphan rect at `(253,91,265,105)` with no visible control, eject, the five
  transport buttons, ticker, clock — plus 8 shade-mode entries: seeker `(226,4,243,11)`, open
  `(216,2,224,11)`, prev `(168,2,176,11)`, play `(177,2,186,11)`, pause `(187,2,195,11)`,
  stop `(196,2,204,11)`, next `(205,2,215,11)`, clock `(125,4,157,10)`.
- **Note the 1 px skew:** the shade click zones in `Ui.cpp:184` start at 167/176/186/195/204/215 while the
  tooltip rects start at 168/177/187/196/205/216 — hover and click disagree by one pixel. Preserve or
  correct deliberately; **recommend correcting in MacAMP** and documenting it as a fix.
- **Verdict:** `PORT` (with the skew fixed).

---

---

## 16. Motion & timing catalogue

Every animated thing in the classic UI, with its source of truth. This is the complete list — if a motion
is not here, Winamp does not have it.

| ID | What | Period | Source |
|---|---|---|---|
| `F-FX-1` | Clock / position / bitrate refresh (`UPDATE_DISPLAY_TIMER = 38`) | **100 ms** | `Play.cpp:92`, `Main.h:49` |
| `F-FX-2` | Ticker advance `+5 px` per tick (**25 px/s**) | **200 ms** | `main_command.cpp:382`, `Ui.cpp:1160` |
| `F-FX-3` | Ticker hold after a transient message (`hold = 1`, or 5 for `songlen == -2`) | 1 s / 5 s | `draw_main.cpp:512-518` |
| `F-FX-4` | Ticker resume delay after a drag (`ui_songposition_tts = 10` ticks) | 2 s | `Ui.cpp:1161,1177` |
| `F-FX-5` | Paused clock re-draw (so baked-in bezel blink is visible) | 1 s | `main_timer.cpp:79-87` |
| `F-FX-6` | Play-icon "lost sync" lamp refresh | 1 s | `draw_main.cpp:527-528` |
| `F-FX-7` | Title re-read from the decoder | 1 s | `main_command.cpp` / `draw_main.cpp:526` |
| `F-FX-8` | Video OSD auto-hide | **3000 ms** | `VideoOSD.cpp:247` |
| `F-FX-9` | Always-on-top restore after a fullscreen app settles | 250 ms | `main_timer.cpp:13-30` |
| `F-FX-10` | On-screen re-clamp after a display change | 250 ms | `main_timer.cpp:38-44` |
| `F-FX-11` | Deferred window show | 200 ms | `main_timer.cpp:45-60` |
| `F-FX-12` | Shade toggle settle (a literal `Sleep(200)` + message flush) | 200 ms | `main_mouse.cpp:243-250` |
| `F-FX-13` | Skin re-load (`F5`) | immediate + full repaint | `draw_kill`/`draw_init` |
| `F-FX-14` | Menu tracking (blocking `TrackPopupMenu`) — the UI freezes while a menu is open | n/a | `Ui.cpp:1274 DoTrackPopup` |

**Rules for MacAMP.** (a) All of the above are *stepped*, not eased — do not add interpolation. (b) The
100 ms clock tick is visible on the seek thumb; keep it. (c) The only "animation" in the classic skin is
the ticker and the analyser; everything else is state swaps.

---

## 17. Feature matrix by window

`✔` = present, `◑` = conditional/optional (skin or preference), `✘` = absent by design.

| Capability | Main | EQ | Playlist | Video | Generic (`gen`) |
|---|---|---|---|---|---|
| Skinnable chrome | ✔ `main.bmp` | ✔ `eqmain.bmp` | ✔ `pledit.bmp` | ✔ `video.bmp` | ✔ `gen.bmp` |
| Fixed size | ✔ 275×116 | ✔ 275×315 | ✘ (min 275×116, 29 px rows) | ✘ | ✘ |
| Windowshade | ✔ 275×14 | ◑ needs `eq_ex.bmp` | ✔ 14 px | ✘ | ◑ `genex.bmp` |
| Minimise | ✔ | ✘ | ✘ | ✘ | ◑ `genex` |
| Menu button | ✔ | ✘ | ✘ | ✘ | ✘ |
| Close button | ✔ | ✔ | ✔ | ✔ | ✔ |
| Resize grip | ✘ | ✘ | ✔ | ✔ | ✔ 20×20 |
| Ticker / marquee | ✔ (not in shade) | ✘ | ✔ (incl. shade) | ✘ | ✔ caption only |
| Clock | ✔ (mirrored into PL) | ✘ | ✔ | ✘ | ✘ |
| Transport buttons | ✔ 5 + eject | ✘ | ✘ | ✔ 5 mini | ✘ |
| Seek bar | ✔ + shade seeker | ✘ | ✘ | ✔ OSD progress | ✘ |
| Volume / balance | ✔ | ◑ shade only | ✘ | ✘ | ✘ |
| Analyser | ✔ 76×16 | ◑ graph curve | ◑ 75×38 mini | ✘ | ✘ |
| Context menu | ✔ per-region | ◑ presets | ✔ row + buttons | ◑ plugin | ✘ |
| Tooltips | ✔ 33 rects | ✔ 18 | ✔ 18 | ✔ 6 | ✘ |
| Skinned cursors | ✔ 9 | ✔ 4 | ✔ 10 | ✘ | ✘ |
| Snap / dock | ✔ | ✔ | ✔ | ✔ | ✔ |
| Always on top | ✔ | ✔ | ✔ | ✔ | ✔ |
| Region shaping | ✔ | ✔ | ✔ | ✘ | ✘ |
| Double size | ✔ | ◑ `config_eqdsize` | ✘ | ✘ | ✘ |
| Keyboard table | ✔ own | ✔ own | ✔ own | ✘ | ✘ |
| Drag & drop target | ✔ | ✘ | ✔ (insert at row) | ✔ (files → play) | ✘ |

---

## 18. Not covered (explicitly out of scope or not found)

- **`Src/resources/skins/*.wal`** — modern (Wasabi/XML) skins. Different engine (`Wasabi2`), different
  renderer, not the classic bitmap path. Out of scope for MacAMP's classic track.
- **`Src/resources/SDK`** — plugin SDK headers for third-party vis/DSP/input plugins. Relevant only as an
  ABI reference.
- **`Src/resources/data`** — installer/runtime data blobs (genre lists, default playlists). No classic UI.
- **`Src/omBrowser`** — the embedded minibrowser (IE/CEF host). Not part of the classic skin; `mb.bmp` is
  its frame but only in modern-era skins.
- **`Src/Plugins/General`** — general-purpose plugins (JTFE, etc.). They *inject* menus and hooks
  (`MergeMenu`, `menufucker` in `main_mouse.cpp:100-140`) but the UI code is per-plugin; out of scope.
- **`Src/config`** — the config file layer (`.ini` persistence, `CONFIG_EXT` macros). MacAMP's persistence
  is its own; the only item worth mining is the default values (quoted throughout this document).
- **`metrics.cpp`** — despite the name, it is **telemetry/stats** (`Stats::TIME_RUNNING` …), not UI metrics.
- **Splash screen / About box** (`SPLASH.cpp`, `team.bmp`, `djegg.bmp`) — branding, not chrome. Not ported.
- **`omBrowser`, `Wasabi`, `WAT`, `Agave`, `Elevator`, `Mastering`, codec trees** — out of scope.
- **Media Library window** — Wasabi-based, no classic skin. Its only classic interaction is
  `WINAMP_OPTIONS_MINIBROWSER` / `Alt+T` and the "Send to" menu entries.
- **Localisation** — `lang/` string packs; MacAMP should use `LocalizedString` keys but that is a separate
  doc.

---

## 19. MacAMP port plan

### 19.0 Where MacAMP stands today (verified)

- `app/main.blood` (274 lines) — app entry, window boot.
- `app/ui.blood` (861) — the classic renderer: `paint_chrome`, `paint_titlebar`, `paint_lcd`,
  `paint_hslider`, `paint_eq_slider`, `paint_eq_graph`, `paint_vscrollbar`, `paint_stereo_meter`,
  `classic_button`, `classic_lcd`, `draw`.
- `app/skin_main.blood` (49) — `draw_main`: one window, caption + LCD + controls.
- `app/skin_controls.blood` (335) — `draw_titlebar`, `draw_lcd`, `draw_ticker`, `draw_readouts`,
  `draw_sliders`, `draw_position`, `draw_transport_hits`, `vector_toggle`, `hit_button`, `passive_hit`.
- `app/skin_vector.blood` (208) — vector primitives: `paint_led_time`, `paint_play_state`,
  `paint_visualizer`, `paint_slider`, `paint_seek`, `paint_toggle_led`, `thumb_ratio`.
- `app/panels.blood` (586) — `eq_panel`, `pl_panel`, `path_panel`, `help_panel`, `error_panel` — **in-window
  overlays**, not windows.
- `app/playlist.blood` (278) — playlist model + `PLAYLIST_VISIBLE_ROWS = 3` (fixed).
- `app/spectrum.blood` (224), `app/visuals.blood` (430) — analyser / visualiser.
- `assets/skin/vector/main.svg` — the single skin.
- Canvas: 275 × 116 logical @ 4× (1100 × 464 device).

**Gap summary:** MacAMP has one window and no EQ/PL windows, no shade mode, no docking, no per-window
context menus or tooltips, no `.wsz` support, no skinned cursors, and hard-codes 3 playlist rows. The
*rendering* of the main window is already close; the *window system* is the missing half.

### 19.1 Phase 1 — Window host + main-window truth (the unblocker)

Goal: four real windows exist, the main window matches the geometry table, shade works on the main window.

1. **`app/window_host.blood` (new).** A `ClassicWindow` type: `{id, kind, rect, shade, visible, art_row,
   hit_map, ticker}`. Kinds: `Main`, `Eq`, `Playlist`, `Video`, `Generic`. Owns:
   - `move_by_group(delta)` implementing F-DK-3 (`adjust_snap` re-flow),
   - `snap_to(neighbour)` implementing F-DK-2's four passes,
   - `set_shade(on)` preserving height (F-SH-4),
   - `hit_test(x,y) -> Hit` built from the exact rect tables in §4/§5/§6.
2. **`app/skin_main.blood`** — replace the monolithic `draw_main` with per-element draws matching §4's
   table (F-MW-1…F-MW-16). Add the clutterbar (F-MW-4) and the buffer lamp (F-MW-6); fix the transport
   pitch to 23 px with the detached eject at `(136,89)`; fix the seek thumb to 29 × 10 at `(16,72)`.
3. **`app/shade.blood` (new)** — the three 14 px bars (F-SH-1/2/3), one renderer parameterised by window.
   Main shade: clock + seeker + buttons, **no ticker**.
4. **`app/main.blood`** — create the EQ and PL windows hidden, wire the toggles (`F-MW-16`) to window
   visibility, wire `Ctrl+W`/double-click-caption to shade.

**Acceptance:** a 275 × 116 main window whose every widget lands on the §20 numbers at 4×; shade toggles to
275 × 56 device px; EQ/PL open as separate windows in the right default positions
(`EstEQWindowRect`/`EstPLWindowRect`, `DOCK.cpp:33-48`).

### 19.2 Phase 2 — Docking, second window, keyboard, tooltips

1. `DOCK.blood` — port `SnapWindowToWindow` and `AdjustSnap` **literally** (they are 60 lines of integer
   math; do not "improve" them).
2. Move `eq_panel` → `app/eq_window.blood` and `pl_panel` → `app/playlist_window.blood`, keeping the
   existing widget code but giving them real chrome, real hit maps, and the exact geometry from §5/§6.
3. `app/keys.blood` — four key maps (Main/PL/EQ/Global) selected by focus, transcribed from §14.
4. `app/hints.blood` — tooltip rect tables (§15) + 500 ms delay + native tooltip style.
5. `app/menus.blood` — per-region context menus (§12) with the fallback to the full main menu.

**Acceptance:** drag the EQ near the main window and it clicks flush at 10 px; drag it flush and the main
window follows; `←` seeks when the main window is focused and pans when the EQ is focused; right-clicking
the ticker opens the Song menu and right-clicking bare chrome opens the main menu.

### 19.3 Phase 3 — Skin engine

1. `app/wsz.blood` — ZIP reader (Blood has `std` file APIs; if no inflate is available, shell out to a
   pure-Blood inflate or vendor a small one), case-insensitive entry lookup, atomic swap.
2. `classic_skin.blood` — parse `pledit.txt`, `region.txt`, `viscolor.txt`; sample the sprite grids from
   §3.3 into the same `SkinAssets` table the SVG skin uses; map the 24 `gen.bmp` palette slots.
3. `cursors.blood` — the 29-entry table (§3.8) with mode segmentation (shade variants).
4. Preferences pane "Classic" with the 9 ported toggles (§13/F-PR-1).

**Acceptance:** dropping a real `.wsz` (e.g. a 2.x skin) reproduces its main window, cursor set, playlist
colours and window shape without any per-skin code.

### 19.4 Phase 4 — Delight

Video window chrome (F-VW-1), generic windows (F-GW), the NULLSOFT egg (F-MW-21), the PL mini-vis
(F-PL-7), double-size as a "Chunky" skin variant (F-MW-18).

### 19.5 Design tokens (normative for all phases)

Derived from the shipped default classic bitmaps (PIL sampling, `Src/Winamp/resource/`).

| Token | Value | Provenance |
|---|---|---|
| `chrome.bg` | `#39395A` | `main.bmp`, `titlebar.bmp` dominant |
| `chrome.bg.deep` | `#181829` | `main.bmp` shadow rows |
| `chrome.line.hi` | `#EFFFFF` | `cbuttons.bmp` top bevel |
| `chrome.line.mid` | `#BDCED6` | `cbuttons.bmp` face |
| `chrome.line.lo` | `#4A5A6B` | `cbuttons.bmp` bottom bevel |
| `groove.bg` | `#31314D` | `posbar.bmp` trough |
| `groove.bg.deep` | `#1F1F31` | `posbar.bmp` trough shadow |
| `gold.hi` / `gold` / `gold.lo` | `#F4EAC7` / `#AF9861` / `#090202` | slider thumbs |
| `led.green` | `#00F800` | `numbers.bmp` |
| `led.green.bright` | `#00FF00` | `monoster.bmp`, ticker text |
| `accent.cyan` | `#00C6FF` | `gen.bmp` / `video.bmp` / PL selection |
| `pl.text` / `pl.bg` | `#FFFFFF` / `#2F374D` | `Pledit.bmp` |
| `pl.sel.bg` | `#00C6FF` | `Pledit.bmp` selected row |
| `pl.gutter` | `#798A9E` | `Pledit.bmp` scrollbar |

**Bevel rule:** raised = 1 px `hi` on top/left, 1 px `lo` on bottom/right, face `mid`. Recessed = the
inverse, with `groove.bg.deep` inside. At 4× each line becomes a 4 px hard-edged rectangle. **Never**
anti-alias a bevel, a border, or a groove.

**Type scale:** bitmap font 5 × 6 (advance 5); clock digits 9 × 13 (advance 12/18); `gen.bmp` caption font
7 px (proportional); TrueType ticker/playlist 12 pt measured (row height derived, never assumed).

**Shadow rule:** the classic skin has **no drop shadows and no gradients in chrome**. Depth is expressed
only by the 1 px bevel and by pre-shaded art inside the bitmaps. MacAMP must not add inner shadows, glows,
or rounded corners to classic chrome.

**Motion rule:** only the ticker (25 px/s, stepped 200 ms) and the analyser move; windows reposition
instantly; shade toggles instantly.

---

## 20. Appendix — measured geometry tables

### 20.1 Main window (275 × 116) — draw rect / source rect

| Element | Dest rect | Sprite (file, x, y, w, h) | Source |
|---|---|---|---|
| background | `0,0,275,116` | `main.bmp 0,0` | `draw_main.cpp:41` |
| caption (4 states) | `0,0,275,14` | `titlebar.bmp 27,{0,15,29,42}` | `:111` |
| menu button | `6,3,9,9` | `titlebar.bmp 0, b1*9` | `:15` |
| minimise | `244,3,9,9` | `titlebar.bmp 9, b2*9` | `:15` |
| shade toggle | `254,3,9,9` | `titlebar.bmp b4*9, shade?27:18` | `:15` |
| close | `264,3,9,9` | `titlebar.bmp 18, b3*9` | `:15` |
| clutterbar column | `10,22,8,43` | `titlebar.bmp {304,312},0` | `draw.cpp:550` |
| clutter AOT overlay | `11,33,7,8` | `titlebar.bmp {305,313},{11,55}` | `draw.cpp:568` |
| clutter dsize overlay | `11,49,7,6` | `titlebar.bmp {305,329},{27,71}` | `draw.cpp:578` |
| clock digits | `{48,60,78,90},26,9,13` | `numbers.bmp {0..9}*9,0` | `:195` |
| clock hundreds | `36,26,9,13` | `numbers.bmp d*9,0` | `:195` |
| play icon | `26,28,9,9` | `playpaus.bmp {0,9,18,27},0` | `:318` |
| buffer lamp | `24,28,3,3` | `playpaus.bmp {36,39,27},0` | `:318` |
| bitrate | `111..126,43,5,6` ×3 | `text.bmp d*5,6` | `:380` |
| samplerate | `156..166,43,5,6` ×2 | `text.bmp d*5,6` | `:380` |
| mono lamp | `212,41,28,12` | `monoster.bmp 29,{0,12}` | `:473` |
| stereo lamp | `239,41,29,12` | `monoster.bmp 0,{0,12}` | `:473` |
| ticker (TTF) | `111,23,154,~13` | — | `:178` |
| ticker (bitmap) | `112..265,27,5,6` | `text.bmp` per glyph | `:139` |
| volume trough | `107,57,68,13` | `volume.bmp 0, ((v*27)/255)*15` | `:659` |
| volume thumb | `107+x,58,14,11` | `volume.bmp {0,15},422` | `:659` |
| balance trough | `177,57,38,13` | `balance.bmp 9, ((|v|*27)/127)*15` | `:577` |
| balance thumb | `177+x,58,14,11` | `balance.bmp {0,15},422` | `:577` |
| seek trough | `16,72,248,10` | `posbar.bmp` 3-way | `:431` |
| seek thumb | `16+pos,72,29,10` | `posbar.bmp {248,278},0` | `:431` |
| transport | `16,88,114,18` | `cbuttons.bmp {0,23,46,69,92}, {0,18}` | `:356` |
| eject | `136,89,22,16` | `cbuttons.bmp 114,{0,16}` | `:27` |
| shuffle | `164,89,47,15` | `shufrep.bmp 28, {0,15,30,45}` | `:601` |
| repeat | `210,89,28,15` | `shufrep.bmp 0, {0,15,30,45}` | `:615` |
| EQ toggle | `219,58,23,12` | `shufrep.bmp {0,46}, 61+(on?12:0)` | `:680` |
| PL toggle | `242,58,23,12` | `shufrep.bmp {23,69}, 61+(on?12:0)` | `:680` |
| analyser | `24,43,76,16` | `specData` (vis plugin) | `draw_sa.cpp:16` |

### 20.2 Main window — shade (275 × 14)

| Element | Rect | Notes |
|---|---|---|
| caption | `0,0,275,14` | `titlebar.bmp 27,{29,42}` |
| clock | `130..157,4,5,6` | text.bmp row 6 |
| seeker groove | `226,4,17,7` | `titlebar.bmp 0,36` |
| seeker thumb | `226+op,4,3,7` | `titlebar.bmp 17+a*3,36`, `op 1..13`, `a 0..2` |
| transport (static art) | `~168..236,2..12` | baked into `titlebar.bmp` |
| buttons | `6,244,254,264 @ y=3` | same sprites, shade rows |

### 20.3 Equalizer (275 × 315)

| Element | Rect | Sprite |
|---|---|---|
| caption | `0,0,275,14` | `eqmain.bmp 0,{134,149}` |
| presets | `217,18,44,12` | `224,{164,176}` |
| ON / AUTO | `14,18,25,12` / `39,18,33,12` | `x=10+(p?118:0)+(on?59:0), y=119` |
| graph | `86,17,113,19` | `0,294` + line `0,314` |
| quick-set (3) | `42,{33,65,92},25,9` | hit only |
| preamp slider | `21,38,14,63` + thumb `22,38+h-12-…,11,11` | track `13+n*15,{164,229}`; thumb `0,{164,176}` |
| band sliders (10) | `78+18*(n-1),38,14,63` | same |
| close | `264,3,9,9` | `0,116+b3*9` |
| shade | `254,3,9,9` | `254,137` or `eq_ex 1,{38,47}` |

Shade EQ (`eq_ex.bmp`): strip `0,{0,15}` 275 × 14; volume thumb `63+94*v/255,4,3,7` from
`xx*3+1,30`; pan thumb `166+39*(p+128)/255,4,3,7` from `xx*3+11,30`; close `264,3` from `11,38+b3*9`;
unshade `254,3` from `1,47`.

### 20.4 Playlist (variable, min 275 × 116)

| Band | Height | Contents |
|---|---|---|
| caption | 20 | tiles 25 / 100 centre / 25, strips at `y={0,21}` |
| list | `h-58` | rows from `y=20`, `x 12..w-20`, pitch = font height |
| bottom bar | 38 | `125` panel + 25 px tiles + optional `75` mini-vis + `150` right block |
| scrollbar | `h-58` | at `x=w-15`, 8 px wide, thumb 8 × 18 |

Row internals: time right-aligned in the row, subtracted from the text rect; ellipsis truncation; selection
colours from `pledit.txt`; the currently playing row uses `Skin_PLColors[1]` for text.

### 20.5 Window defaults & positions

| Window | Default size | Default position | Shade |
|---|---|---|---|
| Main | 275 × 116 | **(26, 29)** (`config.h:108`) | 275 × 14 |
| EQ | 275 × 315 | **(26, 145)** (`config.h:119`), open by default | 275 × 14 |
| Playlist | 275 × 116 | **(26, 261)** (`config.h:120`), open by default | width × 14 |
| Video | 275 × 232 | (26, 145) (`config.h:147-149`), closed by default | none |

So the **out-of-box layout is a vertical stack at x=26**: main (29..145), EQ (145..460), PL (261..377)
overlapping the EQ by design — Winamp's first run puts the playlist on top of the lower half of the EQ
because the EQ is 315 px tall and the PL was positioned for a 116 px main window. It is a genuine
first-run bug in the shipping defaults that users have stared at for 20 years; MacAMP should reproduce the
stack (main → EQ below) but **fix** the playlist default to `26, 460`.

Snap tolerance default **10 px**; snap master **on**; easy-move **on**; highlight **on**; tooltips **on**;
skinned cursors **on**; bitmap font **off**; EQ double-size **on**; free-size resize **off**.

---

## 21. Open questions / verification gaps

These are places where the source alone does not settle the question; flagging rather than guessing:

1. **Shade-mode main-window transport art.** The mini transport glyphs in the shade bar are baked into
   `titlebar.bmp` (verified by pixel inspection of the shipped file), yet `Ui.cpp:184` hit-tests them at
   `x 167..224`. Whether every classic skin places its art at exactly those x positions (i.e. whether the hit
   zones are a skin *contract* or a coincidence of the default skin) cannot be determined from code — it
   would need a survey of real `.wsz` files. Treat the zones as canonical.
2. **`config_ospb` ("Oldschool playlist button behavior")** changes playlist button interaction but its exact
   effect is spread across `draw_pe_*` and not isolated in one branch; not characterised here.
3. **`IDC_SPLB` vs `IDC_POS_IN_SONGTICKER`** both relate to the ticker; the first is the button behaviour,
   the second the track-number prefix (`config_dotitlenum`). Verified by the config they write, not by a
   label.
4. **Orphan tooltip rect** `(253,91,265,105)` in the main window has no drawn control in the default skin;
   assumed legacy.
5. **Video window minimum size** is enforced by `videoui.cpp:146 do_size` but the clamp value is not a named
   constant; not quoted here.
6. **`eq_ex.bmp` vs `eqmain.bmp` sprite parity** — the shade EQ draws from `eq_ex.bmp` exclusively; a skin
   that ships one but not the other gets a mismatched shade bar. Not a port concern, but a skin-authoring
   trap worth documenting.

---

*End of document. Cross-references: 01-core-audio.md (decoder/playback), 02-library-playlist.md (§2.4 covers
playlist *semantics*; this document covers playlist *chrome*), 04-visualization-graphics.md (analyser internals and
`viscolor.txt`), 05-plugins-platform.md (plugin/ABI surface).*
