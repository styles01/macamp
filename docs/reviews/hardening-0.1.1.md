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

