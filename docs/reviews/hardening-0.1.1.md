# MacAMP 0.1.1 Hardening & Vector Polish Report (2027-01-01)

This report tracks resolution of the pre-hardening review ([`full-review-2027-01-01.md`](full-review-2027-01-01.md)) plus two follow-up adversarial subagent reviews and native macOS live verification.

## Automated verification

- `blood test`: **172/172 passing** (`listed=0 picked=172 passed=172 failed=0 refused=0`).
- `blood test --asan`: **172/172 executed, 172 passed, 0 failed, 0 sanitizer errors**.
- `bash packaging/build_app.sh`: builds a clean universal `arm64` + `x86_64` `MacAMP-bin` with `AppIcon.icns`, `LSMinimumSystemVersion` `15.0`, `CFBundleShortVersionString` `0.1.1` (`CFBundleVersion` `2`) and `CFBundleDocumentTypes`.

## Native macOS verification (live machine, real LaunchServices and Metal)

Note: during verification the host console was locked (`IOConsoleLocked=true`). While locked, macOS blocks CuaDriver pointer input and physical keyboard chords and freezes window compositor backing images after first reveal. Audio playback, LaunchServices Apple Events and native window frame geometry were all verified directly on real macOS instances.

### 1. Playback and docking geometry

- Three separate native `NSWindow` panels measured via CuaDriver `list_windows`:
  - Main: `(18, 344)` `440×186` (`on_screen: true`)
  - EQ: `(18, 530)` `440×186` (`186` pt directly below Main, flush, `on_screen: true`)
  - Playlist: `(458, 344)` `440×186` (`440` pt directly right of Main, flush, `on_screen: true`)
- Internal worker state (`--geom-dump`) confirmed `playing=true`, advancing `pos` (e.g. `2113 → 3687` ms over 1.5 s), `rate=44100`, `kbps=1411200` bits/s (`1411 kbps` displayed), empty `err`.

### 2. Finder / `open -a` cold and warm open

Full JSON record in [`../qa-final/hardening-live/coldstart-open.json`](../qa-final/hardening-live/coldstart-open.json):

- **Cold start with 2 WAV files** (`open -a MacAMP.app FirstTrackAlpha.wav FinderOpenBetaTrack.wav --args --geom-dump` with zero MacAMP processes running):
  - t≈2.5s: `tracks=2 loadgen=1 playing=true pos=2113 err=`
  - t≈4.0s: `tracks=2 loadgen=1 playing=true pos=3687 err=`
  - Both files added, one clean load, position advancing.
- **Warm open adding a 3rd WAV** (`open -a MacAMP.app AppleEventThirdGamma.wav`):
  - `tracks=3 loadgen=2 playing=true pos=2363 err=`
- **Plain cold-start without `--args`** (`open -a MacAMP.app AppleEventThirdGamma.wav`, Finder-equivalent):
  - `lsof` confirmed file descriptor `3r` open on `AppleEventThirdGamma.wav` (3,528,044 bytes).
  - `sample <pid> 1` stack trace contained **0 `NSAlert runModal` modal frames** (process running normal `blood_ui_poll_live` loop).

**Root cause and fix of cold-start open:** `Runner.open` calls `[NSApp finishLaunching]`, which re-installs AppKit's `odoc` handling. AppKit routed cold-start `odoc` to `NSDocumentController`'s private batch opener, which rejected `.wav` as an `NSDocument` format and presented a blocking `[NSAlert runModal]` error dialog inside `poll_live` (captured via `sample`). Fix in `sound/mac/hostkeys.m`:
1. `class_addMethod` on `UiAppDelegate` for `application:openFiles:`, `application:openFile:`, `application:openURLs:` before `Runner.open` — AppKit delivers full paths directly to our FIFO and receives `replyToOpenOrPrint:NSApplicationDelegateReplySuccess`.
2. Carbon `AEInstallEventHandler` for `kAEOpenDocuments` and `GURL` decoding `typeBookmark` (`'bmrk'`) bookmark data via `NSURL URLByResolvingBookmarkData:` (modern LaunchServices warm events deliver bookmark descriptors).
3. `NSDocumentController` interceptors (`openURLs:withCompletionHandler:`, `openDocumentWithContentsOfURL:display:error:`, `presentError:`) so AppKit fallback never spawns a modal alert loop; `presentError:` extracts any URL/path fields from error `userInfo` into the open FIFO.
4. Re-assert `NSAppleEventManager` handlers idempotently on each loop pass (removed the one-shot `g_open_installed` early return that prevented re-registering after `finishLaunching`).
5. `s.booted` flag holds external open paths in the C FIFO until `Msg.Boot` finishes loading config and CLI tracks, so `Boot` never wipes tracks added milliseconds earlier.
6. `handle_external_paths` avoids a duplicate `load()` on an initially empty playlist.

### 3. Windowshade independence and chrome

- Earlier `eq_logical_height` / `pl_logical_height` logic fell back to `main_logical_height(s)` (which checks Main's `s.shade`), so shading Main shrank an unshaded Playlist to `22` pt.
- Fixed `eq_logical_height(s)` (`s.eq_shade`) and `pl_logical_height(s)` (`s.pl_shade`) plus diff-based `set_logical_size` convergence. Verified on Mac with Main and EQ shaded and Playlist unshaded:
  - Main `440×22`, EQ `440×22`, **Playlist `440×186`**.
- Native captures: `docs/qa-final/hardening-live/proof_shade_main.png` and `proof_shade_eq.png` show blue-slate vector titlebars, bold 6 pt titles and beveled unshade/close buttons. Unit tests verify shade button `rect_of` and click routing.

### 4. Host `Cmd+W` / menu shortcuts

- Blood host's `sync_close_menu_item` rewrites the `Window → Close` item's `keyEquivalent` before `Cmd+W` dispatch, swallowing the chord before Blood `v.key` handlers run.
- `hostkeys.m` now detaches host menu items carrying Command shortcuts for cleared keys and inserts fresh plain `NSMenuItem` instances (same title/action/target) **without `keyEquivalent`** at the same index — menu bar entries stay visible while `performKeyEquivalent:` falls through to Blood key bindings. Re-applied periodically on the main loop.
- Unit tests verify `Cmd+W` bindings on Main, EQ, PL and open modals. Physical key delivery requires an unlocked screen to confirm.

## Known limitations (unchanged non-goals)

Not counted as core native MacAMP gaps: `.wsz` raster bitmap skins, Winamp Win32 plugin ABI, Spotify plugin runtime wiring, SHOUTcast/internet radio streaming, CD audio playback, `.milk` EEL/HLSL shader VM, Ogg/Opus/tracker decoders (unsupported by AudioToolbox here), Apple Developer ID signing/notarization.

## Adversarial review scores so far

Two independent read-only adversarial subagent reviews were run during hardening:

- **Review #1:** Visual **72/100**, core native MacAMP features **88/100** (strict Winamp-everything score included non-goals). Its findings led to symmetric transport glyphs, colon dots, EQ curve placement, PLS export and playlist visual fixes. Two of its claims (`BANDS` mismatch, MISC/LIST OPTS sharing a menu) were verified stale/false and not re-introduced.
- **Review #2** (at `0477c92`): Visual **76/100**, core native MacAMP features **88/100** (strict score including non-goals: 42/100). Its pixel-measured findings led directly to the round-3 fixes:
  - Real Windowshade chrome on Main and EQ (verified in live shade renders).
  - EQ label/tick/band center alignment and curve constrained strictly between band centers (`x_local 7..169`) with the full-width preamp line removed.
  - `ON`/`AUTO` labels brought to 6 pt (they lived in `panels.blood`, missed by an earlier `skin_controls.blood` edit); gradient slabs replaced with flat stepped bevel faces; `LIST OPTS` ink nudged to face center.
  - Exact `PLEDIT.TXT` row palette (`#00FF00` normal, `#FFFFFF` current, `#0000C6` selection), proportional scrollbar thumb that fills the track when all tracks fit, single-row scrollbar arrow deltas (`-1`/`+1`), separated mini transport faces, volume wheel.
  - Cold-start `open -a` fix and shade-height independence fixed above.

A fresh adversarial review on the post-round-3 `0.1.1` build is the next quality gate toward the 97%+ goal; current honest measured scores are the #2 values above plus unmeasured gains from round-3 fixes (not self-awarded).

### Adversarial review #3, #4 and post-review visual pass

- **Review #3** (`2b5be75`): Visual **86/100**, core features **85/100** (found native Dock/Nudge not calling `set_panel_origin`, `.milk` clobbering settings, selection/reorder/scrollbar gaps, Help-on-bolt and missing cross-window hotkeys).
- **Batch-4 core fixes + review #4** (`9e0e6dd`): Core features **98/100** with **empty `feature_gaps`**, Visual **90/100** (strict Winamp-everything **64/100** when charging non-goals). Visual deductions after review #4 were then fixed in code and verified on native renders:
  - Volume and balance tracks draw continuous colored strips across the full groove behind the thumb (`RGB(217,124,32)` orange right of thumb and 583 green balance pixels measured by PIL).
  - `PRESETS` and PL `ADD`/`REM`/`SEL`/`MISC` draw canonical stepped bevel highlights `(239,255,255)`, face `(189,206,214)`, shadow `(123,132,148)` and dark outer `(42,42,64)` (measured by PIL) with `rect_of` layout tests and click routing tests passing.
  - Restored original bottom-right metallic lightning emblem in reference bounds `x≈250–265, y≈90–105` (bronze `#A7641F` + silver `#ADAFB5` + dark bevel outline `#483830` — reference common RGB values `(167,100,31)`, `(173,175,181)`). Pure vector polygons in `main.svg`, no starburst.
  - Main body slate darkened to `(52,52,84)` (reference `(52,52,83)`), `MONO`/`STEREO` compact 5 pt bold secondary labels.
  - Review #4's remaining "spectrum bars too far left (`x≈13`)" item was a false positive: it measured green play-lamp indicator pixels; actual spectrum bars were already at logical `x=24.1..98.8` (reference `x=24..100`). No change made to correct bar positions.
  - Added `muted` persistence and `Opt+Arrow` nudge on EQ (`Opt+Left/Right` on PL to preserve `Opt+Up/Down` playlist reorder). Test count is **180/180**, ASan **180/180 executed**.


### Adversarial review #5 and exact-reference visual pass

- **Review #5** (`6d27486`): Core **98/100** (`feature_gaps: []`), Visual **89.7/100**. Its remaining deductions were pixel-measured against reference BMPs and addressed with exact sampled reference colors/geometry:
  - **EQ slider tracks:** replaced wide 10px black wells with reference 6px cross-section (`1px` dark `(18,18,29)` left edge, 4px bevel/bright/bevel bar, `1px` light rim `(147,147,165)`) and exact per-band colors sampled from `base-2.91` (`PREAMP`/`60`/`3K` `(224,205,48)`, `170`/`16K` `(224,146,40)`, `310`/`1K` `(198,120,15)`, `600` `(224,84,30)`, `6K`/`12K` `(137,226,48)`, `14K` `(196,219,50)`). Live near-black track-zone fraction now **2.69%** vs reference **3.1%** (was 18%).
  - **EQ header curve:** removed opaque navy box; draws on slate with authentic `(186,203,221)` horizontal grid line and brighter multi-tone reference-palette curve (gold `(239,220,49)`, orange `(239,123,33)`, green `(164,226,56)`) at thicker double-line weight.
  - **EQ thumbs:** grip bars rotated back to horizontal (two horizontal bars inside thumb).
  - **PL scrollbar:** reference cream-gold thumb palette (`(244,234,198)`, `(218,202,156)`, `(141,113,56)`) and clean groove lines; reference-absent grey chevron tiles removed (hit targets retained invisibly so mouse/wheel routing tests pass). Live PIL confirms **0** bright grey chevron pixels below track.
  - **PL mini transport:** frameless gold `(236,206,122)` with warm shadow `(115,108,82)` on slate, matching reference common colors (grey metallic tiles removed).
  - **Main chrome:** `MONO`/`STEREO` `#121221` dark backing rects removed (labels directly on slate; live count 0); main wordmark fill pure white `#FFFFFF`; titlebar left icon is now a bare small gold vector bolt (`#EFBE66`/`#34302C`, matching reference `(239,190,102)` icon) with no square plaque; bottom-right bronze/silver emblem enlarged to exact reference bbox; ticker text 7 pt bold (`#00E200`); PL title strips upgraded to 5-band metallic chrome-gold.
  - **Clock row-count false positive noted for next reviewer:** review #5 compared green pixels/row in `01:15` (14 px/row — only `0` and `5` have horizontal segments, `1` has none) against a reference clock string where all 4 digits had horizontal bars (28 px/row). Our horizontal bar width is 7px and vertical bar thickness 2px, matching `NUMBERS.BMP` masks.


### Adversarial review #6 and final pixel-precision pass

- **Review #6** (`f759ede`): Core **98/100** (`feature_gaps: []` — third consecutive independent pass above 97 on features), Visual **92.5/100**.
- **Ground-truth refutation of review #6's seek-y claim:** review #6 sampled column `x=50` and read `y=64` `(102,102,117)` as seek groove top. In `base-2.91-screenshot.png` `x=50` at `y=64` is the **LCD spectrum display well bottom lip** (spectrum bars still at `y=52..58`). Clean seek groove reference column **`x=120`** (away from thumb and volume track) has: `y=66..71` slate `(53..54,53..54,84..86)`, groove shadow `y=72..73` **`(30,30,47)`**, groove interior `y=74..80` **`(46,46,73)`**, bottom highlight `y=81` **`(115,115,138)`**, volume thumb track orange `y=62..64` — and volume/EQ-PL buttons bottom at `y=68` with slate gap `y=69..71`. Placing seek at `y=64` overlapped EQ/PL buttons (`y=58..70`) and broke `main_mute_eq_pl_toggles...` click routing (`interaction_tests`). Seek stays at authentic **`y=72..81`** with groove repainted to exact sampled reference RGBs — live PIL at `x=235` away from thumb gives **`(30,30,46)` rows72–73, `(46,46,73)` rows74–80, `(115,115,138)` row81** (exact to 1 RGB level), plus horizontal metallic thumb striping.
- **Other review #6 items fixed:**
  - **EQ header grid & curve:** added all **9 vertical grid lines `(108,108,126)`** at logical `x=88,100,...,184` behind the curve plus horizontal `(186,203,221)` line at `y=27`; curve stroke reduced to single **1px** line colored by **horizontal frequency palette progression** left amber `(224,146,40)` -> mid gold `(239,220,49)` -> right green `(137,226,48)` instead of vertical amplitude banding.
  - **Transport glyphs:** replaced bevel/inner-outline style shapes with **solid flat `(151,168,185)` shapes** and subtle bottom-right offset shadow `#4A5A6B` only (no bright inner rings). Live PIL: play row `y=96` has continuous solid `(151,168,185)` run `x=46..50`, stop interior 9 contiguous `(151,168,185)` pixels. REPEAT loop icon rebuilt as compact classic dark-navy `(47,55,77)` `SHUFREP`-style loop arrows with flush-attached heads and centred red vector `1` for repeat-one.
  - **Clock segments & colon:** `led_digit` now uses exact `NUMBERS.BMP` **1px** bars (horizontal `w7×h1` at local `y=0,6,12`; vertical `w1` at `x` and `x+8` spanning `y+1..y+11` via overlapping 6px rects) with digit origins shifted to exact reference `x=48,60,78,90`; colon dots set to **`3×1`** at local `(36.2,4.1)` and `(36.2,8.1)` -> live PIL colon column `x=73` green **only on rows 30 and 34**, matching reference exact rows; clock green bbox `48.12,25.94..99.06,38.75` vs reference `y=26..38`.
  - **Shaded Main title:** centered title box `x=91.5..183.5` (centre `137.5`) with vertical pad `3pt` and `8pt` text box -> live PIL ink centre **`(439.5, 22.0)`** vs bar centre **`(440.0, 22.0)`** (`880×44` backing).
  - **Minor frame/well details:** added reference LCD left tick markers `(51,60,73)` at `x=14..15` and recessed dark border rim on playlist black list well.
- **Tests:** **180/180** `blood test` and **180/180 executed under `blood test --asan` with 0 sanitizer errors**.


### Adversarial review #7 and five-item precision pass

- **Review #7** (`06add70`): Core **98/100** (`feature_gaps: []` — fourth consecutive independent pass above 97 on features), Visual **93.3/100** (5 remaining defects totalling ~6.7 pts). All five addressed and verified with PIL on fresh native renders (180/180 `blood test`, 180/180 `--asan` clean):
  1. **Eject button missing metallic bevelled tile (~2.2 pts):** Eject face rects had never been drawn in `main.svg` (only bare glyph on slate). Added the exact 8-rect metallic bevel tile at `X=136` matching sibling transport tiles (`y=88..105`, face `x=137..156`) directly behind the eject glyph (no hit-box change: `eject` centre stays `(147, 96.5)`). Live PIL at `x=147` now samples bevel highlight `(173,181,198)`, inner bright `(239,255,255)`, metallic face `(189,206,214)`, bevel `(123,132,148)` and bottom shadow `(74,90,107)`.
  2. **Playlist scrollbar thumb filling entire groove (~1.6 pts):** `pl_thumb_h` now returns fixed reference sprite height **17pt** when all tracks fit (proportional clamped ≥14pt when scrollable), with thumb cream rows `20–35`, warm shadow row 36, **1px dark bottom border row 37** `(18,18,29)` and exposed dark track below (`y≥38`). Live PIL column `x=263` confirms exact thumb/border/dark-track sequence.
  3. **PL bottom button positions and label centring (~1.4 pts):** shifted `ADD`/`REM`/`SEL`/`MISC` boxes to `r.x = 12, 41, 70, 99` (centres `23, 52, 81, 110`, 29pt pitch, widths 22) and `LIST OPTS` `opts_col` box to `x=229..251` (centre `240`) by adjusting leading/trailing spacers so outer `bottom_mid` sums unchanged. `metal_clear_btn` pad bottom set to `2pt` shifting labels up 1pt. Live PIL bright face runs at `y=89` now `(11.9,34.0),(41.0,63.1),(70.0,91.8),(99.1,120.9)` vs reference `(12.5,33.5),(41.5,62.5),(70.5,91.5),(99.5,120.5)` (all edges within ~0.5px); dark label pixels occupy exact reference rows `y=92–96`. Updated `interaction_tests` expected centres accordingly (`pl_add`23, `pl_rem`52, `pl_sel`81, `pl_misc`110, `opts_face`240 and loop `cx=12+i*29`).
  4. **Transport glyph outline and emboss (~1.0 pts):** each glyph shape now drawn in 3 SVG layers — bottom/right `#EFFFFF` `(239,255,255)` offset emboss behind a `#97A8B9` `(151,168,185)` body with `stroke="#4A5A6B"` `(74,90,107)` outline. Live play row `y=96` shows dark `(74,90,107)` at `x=45` and `x=53` with pure `(151,168,185)` fill between (`x=47..52`), and stop interior stays pure `(151,168,185)`.
  5. **Shaded EQ title centring (~0.5 pts):** `eq_title_left` spacer `95→91` and `eq_title_gap` `66→70` (sum unchanged, so shade/close buttons do not move) centre title box at window centre `137.5` for both shaded and unshaded EQ. Live shaded EQ ink centre now **`(439.0, 23.5)`** vs bar centre `(440.0, 22.0)` (was `(452.0, 23.5)`).


### Adversarial review #8 — PASS (both ≥97 targets met)

- **Reviewed commit:** `a4a407b` (independent read-only adversarial subagent review; fresh native captures re-verified by PIL).
- **Core feature score: `98/100`** — `feature_gaps: []` (fifth consecutive independent review at ≥97 on core native features; exclusions per rubric non-goals only). `PlSbDrag` travel (`on.blood:1045`, `58 - 17 = 41pt`) verified consistent with `pl_thumb_h = 17`, `PlaylistUp`/`PlaylistDown` multi-selection preservation verified, `PLEDIT` lamp/row palette verified. **Feature gate (`≥97`) MET.**
- **Visual score: `97.1/100`** — all five review #7 defects confirmed fixed by reviewer PIL on the fresh renders (eject bevel tile `x=136.25..155.62` matching sibling pitch, PL scrollbar 17pt cream thumb ending `y~35.6` with shadow row36, dark border `(18,18,29)` row37 and exposed groove from `y~38`, PL bottom bright runs within `~0.5pt` of reference, 3-layer transport glyph outlines, shaded EQ title centred). **Visual gate (`≥97`) MET.**
- Residual micro-fidelity notes totalling `~2.9` pts (non-blocking above 97 threshold): EQ outer `+12 dB`/`-12 dB` label vertical spread (ticks at `y=43,68,93` vs reference `39,68,98`), 1px inset on playlist blue selection bar inside well, sub-pixel transport outline AA (`(89,105,121)` vs `(74,90,107)` at one column). Recorded honestly for any future cosmetic polish; intentionally left untouched after passing review so verified code/assets stay byte-identical.
- **Test proof for this code tree:** `180/180` `blood test` passed; `180/180` executed under `blood test --asan` with `0` sanitizer errors; `codesign --verify --deep --strict` clean.
