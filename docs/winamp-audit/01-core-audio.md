# 01 — Core audio: Winamp 5.x source audit → MacAMP port plan

Audit target: `/Volumes/1TBSSDClawd/winamp-source` (Nullsoft Winamp 5.8-era community source, read-only).
Port target: MacAMP, native macOS player in Blood 0.0.25 at `/Users/clawdio/workspace/macamp`
(`sound/` workspace package over AudioToolbox, `app/` UI).
Scope: core playback, decoding, output, DSP, EQ math, metadata, streaming/CD/file input.
Out of scope for this document: skins/rendering engine, media library UI, video rendering, visualisation *plugins*, Gracenote/online services, burning, installer.

---

## 0. Conventions

**Refs.** `Src/…:line` or `Src/…:line-line` is the path relative to the source root and the line range in the file as it exists in this checkout. A ref always points at the definition or the exact statement being described — never at "around here". Where a behaviour is spread over several files, every load-bearing file is cited.

**Verdicts.**
- `PORT` — implement in MacAMP (this phase or a named later phase).
- `DEFER` — real feature, correct for MacAMP eventually, not now; reason given.
- `REJECT` — deliberately not ported; reason given (platform, licensing, or contradicts MacAMP's design).

**MacAMP baseline assumed by every plan** (verified in this workspace, not guessed):
- `app/state.blood:1-32` — `Order`/`Told` message enums; `Told` carries `Position{ms,rate,kbps}`, `Channels`, `Duration`, `Levels{levels:[f64;20]}`, `Wave{[f64;78]}`, `Ended`, `Error`.
- `app/state.blood:36-79` — `Rig` (one open `sound.File`, one `sound.Speaker`, one `sound.Eq`, `origin`, `have`/`sent` frame accounting) and `play_on` worker loop.
- `sound/files/files.blood:22-71` — `File.open/read/seek/position/length/rate/channels/bits/bit_rate/format`. Decoding is always **stereo, 44.1 kHz, f32** (`sound/mac/files.c:105-150`: native rate is resampled by `AudioConverter`, channels are mixed down by `plan_mix`).
- `sound/speaker/speaker.blood:16-123` — `Speaker.open/write/volume/pause/resume/flush/finish/heard/pull`.
- `sound/eq/eq.blood:143-227` — `Eq.new/set_band/band/set_preamp/preamp/set_preset/set_curve/settle/is_flat/process`; one octave bells, Q=1.414, glide, 0.95 ceiling limiter, `MAX_DB = 12`.
- `sound/eq/presets.blood:6-74` — `Curve{preamp,bands[10]}`, 12 `Preset` variants.
- `sound/files/tags.blood:90-139` — `read_tags`, `parse_lrc`, `Format` enum.
- `app/on.blood` — UI-side drain of `Told`; `app/panels.blood`, `app/spectrum.blood`, `app/playlist.blood` render.

**Blood 0.0.25 constraints that shape the plans.** No Winamp-style C-ABI plugin loading: anything ported becomes either a workspace member behind `plugins/registry.blood` (BRIEF "Channel and plugin contract") or code inside `sound/`. The audio worker is a single task on bounded channels (`Order` capacity 64, `Told` 256). There is exactly one output device per `Speaker`, opened at 44.1 kHz stereo. `sound.File` exposes no decoder delay/padding and no per-frame bit reservoir, so Winamp's sample-exact gapless cannot be reproduced without new FFI.

---

## 1. Architecture of Winamp's core audio

### 1.1 Layer map

```
Winamp.exe
├── Play.cpp            transport: Play/Stop/Pause, EOF retry, playlist hand-off
├── In.cpp              input-plugin host: discovery, selection, EQ/ReplayGain/DSP insertion,
│                       setinfo (bitrate/rate/channels), volume/pan forwarding
├── dsp.cpp             DSP-plugin host (single selected module)
├── eq10dsp.cpp         default 10-band EQ engine (4Front EQ10)
├── benskiQ/            alternate "constant Q" EQ engine
├── Eq.cpp / Equi.cpp   EQ window, preset files (.EQF), autoload
├── PlayList.cpp        list, shuffle table, next/previous prediction
├── tagz.cpp + Src/tagz advanced title formatting
├── giofile.cpp (in_mp3) HTTP/ICY reader with buffer, seek, VBR
├── DecodeThread.cpp (in_mp3) decode loop, prebuffer, EndCutter gapless trim
├── IN2.H / OUT.H / DSP.H   the three plugin contracts
└── Plugins/Input|Output|DSP|Encoder   implementations
```

Data path for one local MP3, in call order:

1. `Play()` (`Play.cpp:22`) → `in_open()` (`In.cpp:483`) → `in_setmod()` (`In.cpp:352`) picks an input plugin and binds an output plugin → `InW_Play()`.
2. Input's `Play()` starts its decode thread (`in_mp3/main.cpp:126-155`).
3. Decode thread opens `CGioFile` (`giofile.cpp:591`), opens the decoder, then `mod.outMod->Open()` (`DecodeThread.cpp:258`).
4. Loop: `Decode()` → `SetInfo()` (bitrate/rate/ch), `mod.dsp_dosamples()` (which is `In.cpp:1282 eq_dosamples` → EQ → `dsp_dosamples`), `Viz()`, `endCutter.Write()` → `outMod->Write()` (`DecodeThread.cpp:748-773`).
5. UI reads `in_getouttime()` / `in_getlength()` on a 100 ms timer (`main_timer.cpp:59-116`).
6. EOF: input posts `WM_WA_MPEG_EOF`; `Play()` sees the retry counter and either skips to the next item or stops (`Play.cpp:63-77`).

### 1.2 The three plugin contracts (the shape MacAMP must answer for)

| Contract | File | Key fields |
|---|---|---|
| Input | `Src/Winamp/IN2.H:56-154` | `FileExtensions` (double-NUL list `ext\0desc\0`), `is_seekable`, `UsesOutputPlug` flags, `Play/Pause/UnPause/Stop/GetLength/GetOutputTime/SetOutputTime/SetVolume/SetPan`, `SAVSAInit/SAAdd*`, `dsp_isactive/dsp_dosamples`, `EQSet`, `SetInfo`, `outMod` |
| Output | `Src/Winamp/OUT.H:17-74` | `Open(sr,nch,bps,bufferlenms,prebufferms)→maxlatency`, `Write/CanWrite/IsPlaying/Pause/SetVolume/SetPan/Flush/GetOutputTime/GetWrittenTime` |
| DSP | `Src/Winamp/DSP.H:5-30` | `ModifySamples(samples,numsamples,bps,nch,srate)` returning 0.5×–2× the input count |

Three properties in `IN2.H` matter downstream and are easy to miss:
- `IN_MODULE_FLAG_EQ` (`IN2.H:48`) — the input plugin has its own EQ, so Winamp's EQ must not run.
- `IN_MODULE_FLAG_REPLAYGAIN` / `…_PREAMP` (`IN2.H:52-55`) — the plugin already applied RG; the host must not apply it again, and must not apply the "non-RG" fallback gain either.
- EQ data is **not dB**: `EQSet(int on, char data[10], int preamp)`, "0-64 each, 31 is +0, 0 is +12, 63 is -12" (`IN2.H:141`).

### 1.3 Threads, clocks and timers

- Decode thread per track, priority from config (`in_mp3/main.cpp:152`, default `THREAD_PRIORITY_HIGHEST` = `WinampAttributes.cpp:40`).
- Output thread (out_ds `ds2.cpp:349 ThreadFunc`; out_wave `waveout.cpp:65`).
- UI timer `UPDATE_DISPLAY_TIMER` at 100 ms starting on play (`Play.cpp:92`), used for time digits, bitrate field and title refresh; a second 1 s timer drives the marquee (`draw_main.cpp:527-529`).
- Position is *not* the output clock alone: `getoutputtime()` = `decode_pos_ms + (GetOutputTime() - GetWrittenTime())` (`in_mp3/main.cpp:209-222`) so tempo-changing DSP does not desync the readout.
- The output contract carries both clocks precisely for this reason (`OUT.H:71-72`).

---

## 2. Feature inventory

Each entry: refs → behaviour → dependencies/edge cases → MacAMP plan → verdict → `GD:` for UI-visible parts.

### 2.1 Transport and playback control

#### CORE-01 Track start (`Play`)
- **Refs:** `Src/Winamp/Play.cpp:22-128`; `Src/Winamp/In.cpp:483-497,352-401`.
- **Behaviour:** guards re-entry (`in_play`), resets video-track state, applies shuffle pick, `eq_autoload()` for the file, calls `in_open()`; on success sets `playing=1`, starts the 100 ms timer, draws the title, force-starts the vis and initialises the DSP chain if inactive (`Play.cpp:92-99`). Notifies the world via `IPC_PLAYING_FILE(W)` and a broadcast `songChangeBroadcastMessage` (`Play.cpp:105-114`), skipping the notification for hidden items / ad curtains (`Play.cpp:108`).
- **Deps/edge:** if `in_open` fails with `-31337` (no output device, `In.cpp:377`) it stops instead of skipping; other errors decrement a retry counter `a` and post `WM_WA_MPEG_EOF` to advance (`Play.cpp:63-77`). A tag update that removed the file from the playlist re-inserts it at position 0 and restores it after play (`Play.cpp:28-36,102-103`).
- **MacAMP:** already structurally present — `app/on.blood:70 load()` sends `Order.Load`, `macamp.Told.State` flips `s.playing`. Add: (a) failure classification (`sound.Error.Missing` vs `NotSound` vs `Damaged{code}`) surfaced as `Told.Error{msg}` with the same three-word UI text as `path_error`; (b) the "restore item at index 0" behaviour for a tag-updated current file is **not** applicable (MacAMP has no in-place tag writing yet) — `REJECT` with reason.
- **Verdict:** `PORT` (Phase 1, mostly exists).

#### CORE-02 Input plugin / format selection
- **Refs:** `Src/Winamp/In.cpp:47-72` (preload order), `252-350` (`in_setmod_noplay`), `74-197` (load + version/safe-mode checks).
- **Behaviour:** two-pass match — first every plugin's `IsOurFile()` (scheme handlers such as `icy://`, `cda://`, `linein://`), then a case-insensitive extension compare against the plugin's `;`-separated `FileExtensions` string. If nothing matches, a URL with `?` is retried with the query stripped (`In.cpp:320-332`), then the configured default extension (`config_defext`, default `mp3`) is used as a last resort (`In.cpp:334-346`).
- **Deps/edge:** preload order decides which plugin wins for shared extensions (in_mp3 first, then container plugins, `in_wave`/`in_midi`/`in_mod` last because they carry huge extension lists). Extension strings are NUL-separated pairs `ext\0description\0` (`IN2.H:64`).
- **MacAMP:** replace with a table in Blood: scheme → handler (`m3u`, `pls`, `http`), extension → format gate. Today `app/on.blood:156 supported_path` + `sound.is_sound_name` gate only. Plan: new `app/formats.blood` with `fn format_for(path) -> Option<Format>` mirroring `sound.Format`, plus `fn scheme_for(path)`; keep `sound.is_sound_name` as the fallback so an unknown-but-decodable extension still plays. Do **not** port the "strip query" hack as-is; instead parse URLs properly (CORE-67).
- **Verdict:** `PORT` (Phase 1, small).

#### CORE-03 Output plugin selection and binding
- **Refs:** `Src/Winamp/Out.cpp:15-20` (preload order `out_ds`, `out_wave`, `out_disk`), `22-67` (load, `OUT_VER`/`OUT_VER_U` version gate, safe-mode id whitelist `1471482036/426119909/203968848`), `69-88` (scan `OUT_*.DLL`), `98-106` (`winampGetOutModeChange` notification); binding in `In.cpp:352-401`.
- **Behaviour:** a single process-wide active output module; each input module gets `outMod` assigned at play time, with `OUT_SET|OUT_PLAYBACK` / `OUT_UNSET|OUT_PLAYBACK` notifications so a plugin can release exclusive devices when it loses selection. If the configured output is missing it falls back to `out_ds` then `out_wave`, else refuses to play with `IDS_NOOUTPUT` (`In.cpp:360-379`).
- **Deps/edge:** output modules are never `FreeLibrary`'d ("might be subclassing", `Out.cpp:116`) and `out_ds` keeps several `DS2` instances alive for fades (`ds2.cpp:189-201`).
- **MacAMP:** collapse to one output: `sound.Speaker`. Port only the *fallback semantics*: if `Speaker.open` fails, report `Told.Error` with the same text the UI uses today and do not silently play to nowhere. The `OUT_SET/UNSET` notification has no analogue and is `REJECT`ed (single device). Add an explicit "device changed" recovery: on `speaker.c` error, reopen at the current `origin` (see CORE-32).
- **Verdict:** `PORT` (fallback + device-loss recovery, Phase 1–2); multi-output plugin model `REJECT`.

#### CORE-04 Stop
- **Refs:** `Src/Winamp/Play.cpp:211-249` (`StopPlaying`), `162-209` (`ClassicSkin_OnStop`), `In.cpp:499-511` (`in_close`).
- **Behaviour:** captures the stop position *before* closing (unless the stop is an EOF-driven full stop, `g_fullstop`), pauses output, `in_close()` → plugin `Stop()` → output `Close()`, frees the EQ state, redraws the whole main window to the stopped state (time cleared, mono/stereo off, clutterbar off, play icon "stopped", shuffle/repeat/volume/pan redrawn, `last_brate = -1`), then fires `IPC_STOPPLAYING` with `{g_fullstop,last_time}`.
- **Deps/edge:** `in_play` re-entry guard prevents `Stop` during `Play`; stopping at EOF keeps the position for "resume where it ended" bookkeeping.
- **MacAMP:** `Order.Stop` already closes the file and speaker (`app/state.blood:57-72 Rig.clear`). Add `Told.State{playing:false}` + `Told.Position{ms: last_ms}` emitted *before* teardown so the readout freezes at the stop point. UI side: `app/on.blood` drain currently zeroes metadata through `clear_metadata` only on error/end.
- **Verdict:** `PORT` (Phase 1).

#### CORE-05 Pause / unpause
- **Refs:** `Src/Winamp/Play.cpp:268-308`; `in_mp3/main.cpp:158-175`.
- **Behaviour:** host latches `paused`, calls plugin `Pause()` which calls `outMod->Pause(1)`; the decode thread keeps running unless the decoder blocks (in_mp3 keeps decoding into its buffer and the output stops accepting). Caption changes to "… - Winamp [Paused]"-style string and the play icon switches to the paused frame (`draw_playicon(4)`).
- **Deps/edge:** pause does not flush and does not stop the decode thread: the thread keeps decoding until the output buffer is full, at which point `Write` returns 0 and the loop stalls (`DecodeThread.cpp:289` re-issues `Pause(1)` if the output is opened while paused). The position freezes because the output clock freezes, not because decoding stopped — which is why resume is instant. Paused time display blinks the colon (see GD-TIME).
- **MacAMP:** `Order.Pause` → `Speaker.pause/resume` + stop feeding (`sound/speaker/speaker.blood:81-84`). Keep the decode/file cursor untouched so resume is instant. Add `Told.State{playing:false}` on pause with a distinct flag, or a new `Told.Paused{on:bool}` — recommended: extend `Told.State` to `State{playing:bool, paused:bool}`; the UI needs it for the paused blink.
- **Verdict:** `PORT` (Phase 1; needs the `paused` bit in `Told`).

#### CORE-06 Seek
- **Refs:** `Src/Winamp/In.cpp:473-479`; `in_mp3/main.cpp:229-238`; `in_mp3/DecodeThread.cpp:503-527`; `giofile.cpp:2316-2354`.
- **Behaviour:** `SetOutputTime(ms)` only records `seek_needed`; the decode thread performs it: sets `decode_pos_ms`, flushes the EndCutter and the decoder, computes a byte offset from the VBR TOC (or `ms*bitrate/8` for CBR, or the TOC seekpoint for VBR with frames), then `outMod->Flush(ms)` so the output clock restarts at the seek point. Streams: if the server advertised a length and is seekable, the connection is dropped and re-opened with a byte offset (`giofile.cpp:2336-2349`).
- **Deps/edge:** seeking inside the encoder-delay region resets the pre-cut (`DecodeThread.cpp:79-82`); `seek_needed` also aborts the decode loop (`DecodeThread.cpp:354`); non-seekable streams ignore seeks (`in_mp3/main.cpp:233`).
- **MacAMP:** `Order.Seek{ms}` → `File.seek(frame_at(ms))` + `Speaker.flush()`; `app/state.blood:75-77 frame_at()` already converts 44.1 kHz frames. Two gaps to close: (a) `File.seek` clamps internally but MacAMP does not re-prime the pipe (Winamp flushes decoder state) — after seek, drop any partially-consumed block (`Rig.have` must be reset, `state.blood:51-55`); (b) for VBR sources AudioToolbox seeks by packet, which is fine, but the position readout must be re-based (`origin` = new frame) or it will jump.
- **Verdict:** `PORT` (Phase 1; fix `Rig.reset_feed` on seek).

#### CORE-07 Position reporting
- **Refs:** `in_mp3/main.cpp:209-222`; `DecodeThread.cpp:776-779`; `OUT.H:71-72`.
- **Behaviour:** reported ms = decoded position + (played − written) so the number tracks what is audible, with a 1 s cache (`last_decode_pos_ms`) to limit UI churn.
- **Deps/edge:** during prebuffer it returns 0 (`g_bufferstat` path returns the buffering timestamp instead, `main.cpp:211-212`); right after a seek it returns the seek target until the decoder catches up (`main.cpp:217-218`).
- **MacAMP:** `Told.Position{ms,rate,kbps}` exists. Port the two edge rules: emit `Position{ms: seek_target}` immediately on seek, and emit `Position{ms:0}` while buffering so the LCD does not show stale time.
- **Verdict:** `PORT` (Phase 1).

#### CORE-08 Length reporting
- **Refs:** `In.cpp:417-429`; `DecodeThread.cpp:384,693-698`; `giofile.cpp:2255-2262`.
- **Behaviour:** CBR length = `content_length*8/bitrate`; VBR-with-frames length = `m_vbr_ms` from the Xing/LAME header; values below 1 s are clamped to 1 s, `-1` means unknown.
- **Deps/edge:** for live streams length is `-1` (UI shows no total, position only). `GetLength()` is also used as the marquee's "length" argument (`main_timer.cpp:93`).
- **MacAMP:** `Told.Duration{ms}` → `File.length()` (44.1 kHz frames) / 44.1. Show `-1` case as blank in the LCD rather than `0:00`.
- **Verdict:** `PORT` (Phase 1).

#### CORE-09 End of track and auto-advance
- **Refs:** `Play.cpp:63-77` (retry/skip), `in_mp3/DecodeThread.cpp:716-728` (EOF after buffers drain), `main_command.cpp:535`.
- **Behaviour:** the input plugin waits until the output is no longer playing, then posts `WM_WA_MPEG_EOF`. The host treats it as "next", with a retry counter so one bad file does not stall the list.
- **Deps/edge:** `done==2` means "all decoded, waiting for output to drain" (`DecodeThread.cpp:716`); the `CanWrite()` call in that state exists only to keep some drivers alive (`:718-719`).
- **MacAMP:** `Rig` detects `read()==0` and sends `Told.Ended` (`app/on.blood:49-63` handles it and advances the playlist). Add: do not emit `Ended` until `Speaker.heard()` has consumed the last queued frame, otherwise the tail is cut — this is the port of "wait for output to drain".
- **Verdict:** `PORT` (Phase 1; drain fix).

#### CORE-10 Next / previous / shuffle / repeat / manual advance
- **Refs:** `Src/Winamp/PlayList.cpp:1585-1637` (`PlayList_getNextPosition`), `1639-1676` (`PlayList_advance`, incl. `HIDDEN_TRAP` multi-item entries and per-entry `repeatCount`), `1826-1897` (`PlayList_randpos`, shuffle table + morph), `config.h:88,102,111` (`config_shuffle_morph_rate=50`, `config_pladv=1`, `config_shuffle/repeat=0`).
- **Behaviour:** next-position is *predicted* for the UI (so the playlist highlight can pre-move) and then committed by `randpos`/`advance`. Shuffle builds a permutation table; on wrap with repeat, it re-shuffles within a sliding window of `max(len*morph/100, 2)` so repeats are spaced (morph 0 = minimal change, 50 = at least half the list between repeats). "Manual playlist advance" (`config_pladv=0`) freezes auto-advance but keeps repeat-track.
- **Deps/edge:** list edits invalidate the table (`rnd_listmodified`); the entry at the current position is pinned to slot 0 on the first run after startup (`:1855-1861`) so the last session's track plays first. `repeatCount`/`curitems` support a playlist entry that expands into several files (e.g. a container).
- **MacAMP:** playlist lives in `app/playlist.blood` (278 lines) with shuffle/repeat already in the UI. Port the *distribution*, not the table: (a) a `ShuffleBag` struct in `app/playlist.blood` holding a permutation and a `window` reshuffle on wrap using `morph = 50`; (b) pin the boot track to slot 0; (c) `Told.Ended` → `playlist.next()` (exists, `app/on.blood:49-63`). Multi-item entries and per-entry repeat: `DEFER` (no container playlist entries in MacAMP yet).
- **Verdict:** `PORT` (Phase 1 for bag; Phase 2 for morph UI setting).

#### CORE-11 Volume and pan
- **Refs:** `In.cpp:442-471`; `main_command.cpp:724-735` (keyboard ±4 of 255, commented "~2%"); `config.h:112-113` (default volume 200/255, pan 0); `OUT.H:66-67` (0–255, −128…128).
- **Behaviour:** host keeps one integer volume and forwards to the output plugin; the plugin maps it to device gain (CORE-36). Keyboard steps are 4 units (≈1.6 %). Pan is a signed byte.
- **Deps/edge:** volume is *output*-side, so it also scales silence/fades; in_mp3 forwards `setvolume` straight to `outMod` (`main.cpp:242`).
- **MacAMP:** `Order.Volume{v:0..1}` → `Speaker.volume` (hardware/software per `speaker.c`). Add pan: new `Order.Pan{p:-1..1}` and a stereo width/balance stage in the worker (Blood-side sample scaling is cheap; `speaker.c` has no pan). Keep MacAMP's 5 % keyboard step (BRIEF), not Winamp's 4/255.
- **Verdict:** `PORT` volume (exists); pan `PORT` in Phase 2.

#### CORE-12 Playback thread priority and "stop after current"
- **Refs:** `in_mp3/main.cpp:151-152`; `WinampAttributes.cpp:40`; `Play.cpp:43-45` (`g_stopaftercur`, menu check state); volume steps `main_command.cpp:724-735`.
- **Behaviour:** decode thread priority is user-configurable (default highest); "stop after current" is a sticky flag cleared on `Play` and checked at EOF.
- **MacAMP:** `std.tasks.Tasks` gives no priority knob → `REJECT` priority. "Stop after current": `PORT` as a boolean in `State` consumed in the `Ended` branch (`app/on.blood:49`), Phase 2.

### 2.2 Input layer and file formats

#### CORE-13 in_mp3 — MPEG audio and AAC/MP4 input
- **Refs:** `Src/Plugins/Input/in_mp3/main.cpp:294-333` (module table), `113-120` (`isourfile`: `uvox://`, `icy://`, `sc://`, `shoutcast://`), `getfileextensions()` in same dir; `adts_mp2.cpp`, `adts_vlb.cpp`, `AACFrame.cpp`, `mp4.cpp`, `uvox_3901/3902.cpp`.
- **Behaviour:** one plugin covers MPEG-1/2 Layer I–III, raw ADTS AAC, VLB (aacPlus via `ADTS_VLB`), `.apl`, AAC-in-MP4, and encrypted `uvox://` streams. Extension list is double-NUL (`mp3\0MP3\0mp2\0…`), and the plugin sets `UsesOutputPlug |= 2` at init so the host's EQ path is used unless layer rules say otherwise (`DecodeThread.cpp:654-660`).
- **Deps/edge:** layer 1/2 vs 3 decides EQ ownership through `config_eqmode` bits 4/8; AAC path swaps the decoder to the aacdec service (`DecodeThread.cpp:532-556`).
- **MacAMP:** AudioToolbox decodes MP1/2/3 and AAC/MP4 natively (`.mp3 .m4a .m4b .aac` are already in the picker list, `app/on.blood:107`). `PORT` the *format gate*; `REJECT` MP4/UVOX special cases (UVOX is DRM, MP4 is a video container — CORE-21).
- **Verdict:** `PORT` (already, via `sound.File`).

#### CORE-14 in_wave — WAV/AIFF/CAF and friends via libsndfile
- **Refs:** `Src/Plugins/Input/in_wave/main.cpp:64-91` (`SoundFile` wrapper), `163-203` (`GetFileInfo`: length = `frames*1000/rate`, title from `SF_STR_TITLE`), `231-238` (`Play` posts an APC to the audio thread); `AudioThread.cpp:124-158` (`APCStart`, URL virtual IO, float scaling `SFC_SET_SCALE_FLOAT_INT_READ`), `101-111` (`APCSeek` → `sf_seek` + output `Flush`), `60-98` (`CalcBitRate` incl. ADPCM/G72x families); `config.cpp:6` (`config_upsample8bit`).
- **Behaviour:** libsndfile format matrix — PCM 8/16/24/32, float/double, µ-law/A-law, IMA/MS/VOX ADPCM, G721/G723, DWVW. Output bit depth is user-selectable 16 or 32 (`config.cpp` preference list). HTTP URLs are read through a virtual IO layer (`AudioThread.cpp:130-135`).
- **Deps/edge:** 8-bit WAV is unsigned; the code comments that signed-8 is excluded for that reason (`AudioThread.cpp:51-53`). 8-bit can be optionally upsampled.
- **MacAMP:** `sound.File.open` covers WAV/AIFF/CAF natively at f32 44.1 k. `PORT` extension list + duration; `REJECT` the "output 16 vs 32 bit" choice (MacAMP is float end-to-end until `speaker.c`); `REJECT` G72x/ADPCM (AudioToolbox does not decode those) and say so in the error text.
- **Verdict:** `PORT` (core), subset `REJECT`.

#### CORE-15 in_vorbis — Ogg Vorbis
- **Refs:** `Src/Plugins/Input/in_vorbis/decoder.cpp:47-120` (ReplayGain block), `389-396` (16-bit dither `Shaper(sr,nch,…,DITHER_TRIANGLE,0)`), `shaper.h:7-12` (`DITHER_RECTANGLE/TRIANGLE/GAUSSIAN`), `chainedstream_parse.cpp` (chained Ogg), `http.cpp` (streaming).
- **Behaviour:** libvorbisfile decode; when the output is 16-bit a noise-shaping dither (`Shaper`, lifted from SSRC) is applied; RG read from Vorbis comments with the same 4-mode logic as MP3; chained streams are followed by re-opening the logical stream.
- **Deps/edge:** chained-stream length is the sum of links; comments are per-link, so RG/artist can change mid-file (the title bar is refreshed at the chain boundary).
- **MacAMP:** AudioToolbox has **no** Ogg Vorbis decoder. `DEFER`: either vendor libvorbis through `sound/mac/*.c` FFI, or accept "Ogg unsupported". Recommendation: defer to Phase 4 and, if done, decode to f32 44.1 k stereo through the same `File` API so nothing downstream changes. Dither `REJECT` (float path, no 16-bit bottleneck).
- **Verdict:** `DEFER` (decode), `REJECT` (dither shaper).

#### CORE-16 in_flac — FLAC
- **Refs:** `Src/Plugins/Input/in_flac/DecodeThread.cpp:340-347` (`GetBits`: keep >16-bit only when RG is on), `349-433` (`GetGain`, 4 RG modes), `Stopper.cpp:49` (reopen+reseeek "for gaplessness"), `StreamFileWin32.cpp`, `mkv_flac_decoder.cpp`.
- **Behaviour:** libFLAC stream decoder; supports 16/24-bit, RG from Vorbis comments, seektable-based seeking, and an MKV-embedded variant.
- **Deps/edge:** `GetBits` shows a real trade-off — RG is applied in float, so >16-bit output is only kept if RG is enabled; otherwise it truncates to the configured depth.
- **MacAMP:** AudioToolbox decodes FLAC (and ALAC) natively, `bits` exposed via `File.bits()` (`sound/mac/files.c:158-162` handles ALAC/FLAC depth). `PORT` nothing new; add a "lossless" badge? No — `REJECT` (not a Winamp feature).
- **Verdict:** `PORT` (already).

#### CORE-17 in_cdda — CD-DA playback
- **Refs:** `Src/Plugins/Input/in_cdda/Main.cpp:127-180` (`play`: DAE first, MCI fallback), `280-345` (`getfileinfo`, `cda://` length via MCI TMSF), `421` (`eq_set`), `DAEPlay.cpp`, `WindacPlay.cpp`, `VeritasPlay.cpp`, `CDText.cpp`, `CDDB.Cpp`, `discid.cpp`, `nde_cd.cpp`.
- **Behaviour:** three extraction back-ends (own ASPI/SPTI DAE, WinDAC, Veritas) with MCI as the low-quality fallback; CD-TEXT reading; FreeDB/CDDB lookup keyed by disc ID; track naming `cda://<drive>,<track>`; jitter/read-speed options; per-track EQ.
- **Deps/edge:** DAE needs raw device access (exclusive), which is why the output plugin gets `OUT_UNSET` notifications; `getfileinfo` derives length from MCI when DAE is unavailable.
- **MacAMP:** macOS has no CD-DA through AudioToolbox; needs `IOKit`/`DiscRecording` or AVFoundation capture. `DEFER` to a later phase; when done, model it as a **virtual `File`** whose frames come from a reader task, so the rest of the pipeline is unchanged. CD-TEXT/CDDB `DEFER` (needs a network service; MacAMP has none).
- **Verdict:** `DEFER` (whole area).

#### CORE-18 in_linein — line input capture
- **Refs:** `Src/Plugins/Input/in_linein/in_linein.cpp:70-85` (`linein://`, `isourfile`), `143` (`eq_set` is a no-op), `audio.cpp`/`LineIn.cpp` (waveIn capture loop).
- **Behaviour:** opens the default recording device, reports `is_seekable=0`, streams what it captures to the output plugin. No EQ of its own; the host EQ still applies (input did not set `IN_MODULE_FLAG_EQ`).
- **Deps/edge:** no length; position is free-running; stop is the only way out.
- **MacAMP:** `REJECT` for now (no capture path in `sound`, and MacAMP is a player). If ever added: an `AVAudioEngine` input tap feeding the same `Speaker`, Phase 6+.
- **Verdict:** `REJECT`.

#### CORE-19 in_mod — tracker modules
- **Refs:** `Src/Plugins/Input/in_mod/*` (MikMod-derived `mikamp/`), `fir_proc.cpp:17` (FIR interpolation), extension list includes `mod;s3m;xm;it;mtm;…`.
- **Behaviour:** software synth for module formats, with selectable interpolation (FIR/linear/none), panning separation, and per-voice mixing.
- **Deps/edge:** sample rate is chosen by the plugin, not the file; "length" is computed by rendering; looping modules report infinite length.
- **MacAMP:** `REJECT` (needs a full tracker engine; no AudioToolbox support; enormous surface for a player whose scope is MP3/AAC/FLAC/WAV).
- **Verdict:** `REJECT`.

#### CORE-20 in_midi — MIDI via DirectMusic
- **Refs:** `Src/Plugins/Input/in_midi/` (`dmplugin.h`, `dmusicc.h`, `seq.cpp`, `utils.cpp:280` XG reset, `main.h:204` `cfg_reverb/cfg_chorus/cfg_nosysex`, `fakedsound.cpp`).
- **Behaviour:** renders MIDI through the Windows DirectMusic synth (GM/GS/XG), with reverb/chorus sends, GS/XG reset sysex, soundfont/DLS selection and a fallback software wavetable.
- **Deps/edge:** output depends entirely on the OS synth; volume/pan are MIDI CCs, not samples, so host volume is applied twice unless the plugin routes through `outMod`.
- **MacAMP:** `REJECT` for the DirectMusic path. A future equivalent would be `AVAudioUnitSampler`/`AUMIDISynth` + a DLS bank, i.e. a new input backend — `DEFER` as a separate feature if ever requested.
- **Verdict:** `REJECT` (DirectMusic), `DEFER` (CoreMIDI synth idea).

#### CORE-21 Container and video inputs with audio tracks
- **Refs:** `Src/Plugins/Input/in_avi`, `in_mkv`, `in_nsv`, `in_mp4`, `in_flv`, `in_swf`, `in_dshow`, `in_wmvdrm`; demuxers `Src/nsavi/*` (`read.h:10-40` RIFF chunk reader + parse states, `demuxer.h:10-14` `GetNextMovieChunk`, `seektable.cpp`, `duration.cpp`).
- **Behaviour:** each container demuxes its audio stream and hands PCM to the same pipeline; `in_dshow` wraps DirectShow for everything else; `in_nsv` is Nullsoft's streaming container (video + MP3/AAC audio).
- **Deps/edge:** `nsavi` is a resumable RIFF parser designed to survive aborted network reads (`read.h:26-30` `PARSE_RESYNC`), and `GetNextMovieChunk` filters by stream number so audio-only playback can skip video payload.
- **MacAMP:** MacAMP is audio-only. `REJECT` video containers, but `PORT` the *idea* of audio-only demux for MP4/M4A (AudioToolbox does this for `.m4a`). NSV: `REJECT` (dead format, needs the NSV video stack).
- **Verdict:** `REJECT` (containers), `PORT` (M4A audio, already via `sound.File`).

#### CORE-22 Extension registry and file-dialog filters
- **Refs:** `In.cpp:586-667` (`in_getfltstr`), `710-812` (`in_getfltstrW`), `814-901` (`in_getextlist`), `903-989` (`in_getextlistW`); `add` order hack that defers `in_mod`/`in_wave` (`In.cpp:604-619`).
- **Behaviour:** builds the "All supported types" filter string from every plugin's extension list, dedupes, upper-cases for display, and appends `*.*`. Playlist extensions get their own filter group.
- **Deps/edge:** the buffer is a fixed 256 KB with `MAX_PATH` truncation guards; `in_mod`/`in_wave` are appended last because their lists would otherwise crowd out everything else.
- **MacAMP:** `app/on.blood:107` already passes an explicit `allowed_extensions` array to the native picker. `PORT` the *derivation*: build that array from a single `sound`-owned table so adding a decoder extends the picker automatically. `REJECT` the string-building hack.
- **Verdict:** `PORT` (small refactor), `REJECT` (filter-string generation).

#### CORE-23 Per-input EQ and ReplayGain ownership flags
- **Refs:** `IN2.H:42-55`; consumers `In.cpp:1152,1183,1201` (EQ and RG skip), `1082-1090` (`eq_isactive`), `benskiQ.cpp:196,216,222`.
- **Behaviour:** the flags decide whether the host's EQ stage and RG gains run at all. `eq_isactive()` returns 1 for DSP, 1 for RG-only work, 2 for EQ-only, 0 for nothing — and that value is what the input plugin uses to decide whether it must allocate a double-size sample buffer (`DecodeThread.cpp:731`).
- **Deps/edge:** returning "active" for RG-only makes the decode loop double its buffer even though sample count does not change; it is conservative, not correct-by-construction.
- **MacAMP:** MacAMP owns both stages, so the flags collapse into one worker-side `Chain` decision. `PORT` the semantics as explicit booleans in the worker state: `eq_on`, `rg_on` — and skip both when flat/no-tag (see CORE-49, CORE-72). `REJECT` the four-valued `eq_isactive`.
- **Verdict:** `PORT` (semantics).

#### CORE-24 Unicode/ANSI input shim
- **Refs:** `Src/Winamp/InW.cpp:14-51`.
- **Behaviour:** converts `wchar_t*` paths to the plugin's expected `char*` when the plugin did not advertise `IN_UNICODE`, round-tripping titles back to wide.
- **MacAMP:** all strings are UTF-8 `str` in Blood → `REJECT` (no analogue needed).
- **Verdict:** `REJECT`.

### 2.3 Decoder libraries

#### CORE-25 mpg123 MP3 decoder adapter
- **Refs:** `Src/mp3-mpg123/adts_mpg123.cpp:7-27` (ctor/dtor), `29-49` (`Initialize`: forceMono, reverseStereo, allowSurround, maxBits, allowRG, float, CRC; **`MPG123_RVA_OFF`** at `:46` so RG is not double-applied), `91-99` (`CalculateFrameSize`, layer-1 special case), `106-114` (`GetCurrentBitrate` from `mpg123_frameinfo`), `116-137` (`GetDecoderDelay`), `139-161` (`_Read` → `mpg123_feed`, mapping `MPG123_NEED_MORE`→`NEEDMOREDATA`), `200-260` (`Decode` with per-frame gain), plus `mp3_in_mp4.cpp`, `avi_mp3_decoder.cpp`, `mkv_mp3_decoder.cpp`, `flv_mp3_decoder.cpp`, `nsvmain.cpp`.
- **Behaviour:** streaming-feed API (not file-based), float decode then convert, mono/dual/stereo/surround matrixing, CRC check option, and a `gain` multiplier applied per frame (used for RG).
- **Deps/edge:** because it is feed-based it can decode from any container; `adts::NEEDMOREDATA` is the normal state for streams and drives prebuffering.
- **MacAMP:** AudioToolbox replaces this. `PORT` the *options* that have user-visible meaning: mono downmix (CORE-11/36), surround→stereo matrixing (already in `plan_mix`, `files.c:60-103`), CRC check (no analogue → `REJECT`). Do not port the feed API.
- **Verdict:** `PORT` (options), `REJECT` (feed architecture).

#### CORE-26 AAC decoder adapters
- **Refs:** `Src/aacdec/ADTSAACDecoder.cpp:66-115` (open), `116-140` (decoder delay), `253-347` (sync), `348-…` (decode); `AVIAACDecoder.cpp`, `FLVAACDecoder.cpp`, `MKVAACDecoder.cpp`, `MP4AACDecoder.cpp`, `NSVAACDecoder.cpp`; `incs/mp4AudioDecIfc.h`.
- **Behaviour:** one AAC core with per-container framing adapters; reports decoder delay for gapless trimming.
- **Deps/edge:** ADTS has no reliable delay signalling, so `GetDecoderDelay` returns a codec constant; MP4 gets real `edts`/`iTunSMPB` data.
- **MacAMP:** AudioToolbox handles AAC in ADTS and MP4. `PORT` nothing; `REJECT` the adapters.
- **Verdict:** `PORT` (via platform), `REJECT` (adapters).

#### CORE-27 aacPlus external decoder (`api_aacplusdecoder`)
- **Refs:** `Src/aacPlus/api_aacplusdecoder.h:10-50` (dispatch codes and `EasyOpen/StreamFeed/StreamDecode/FrameDecode`), `aacplusdectypes.h`.
- **Behaviour:** proprietary Fraunhofer/3GPP aacPlus decoder behind a COM-ish dispatch interface, loaded as a service; used for `.aac` HE/HEv2 streams through `ADTS_VLB` (`DecodeThread.cpp:536-546`).
- **Deps/edge:** binary-only, licence-bound; bitrate reporting is unreliable until after the first frames (`DecodeThread.cpp:649` TODO).
- **MacAMP:** `REJECT` — no licence, and AudioToolbox decodes AAC-LC/HE where the OS supports it.
- **Verdict:** `REJECT`.

#### CORE-28 PCM / ADPCM / ALAC container decoders
- **Refs:** `Src/pcm/avi_pcm_decoder.cpp`, `avi_alaw_decoder.cpp`, `avi_ulaw_decoder.cpp`, `mp4_ulaw_decoder.cpp`; `Src/adpcm/avi_adpcm_decoder.cpp`, `avi_ima_adpcm_decoder.cpp`, `flv_adpcm_decoder.cpp`; `Src/alac/ALACMP4Decoder.cpp`.
- **Behaviour:** container-bound linear/companded PCM and IMA/MS ADPCM decoders; ALAC for MP4.
- **MacAMP:** ALAC is native in AudioToolbox. `PORT` ALAC (already). µPCM/A-law: `REJECT` unless a real user file appears — AudioToolbox can do µ-law/A-law in WAV containers, so partial support comes free.
- **Verdict:** `PORT` (ALAC, µ/A-law via platform), `REJECT` (ADPCM).

#### CORE-29 Demuxers: AVI (nsavi), MP4, NSV
- **Refs:** `Src/nsavi/read.h:10-40`, `demuxer.h:10-14`, `file_avi_reader.cpp`, `seektable.cpp`, `duration.cpp`, `metadata.cpp`; `in_mp3/mp4.cpp`; `Src/nsv/nsvlib.cpp`.
- **Behaviour:** RIFF/AVI parsing with resumable state, chunk skipping for unneeded streams, seektable building, duration estimation from index or bitrate; NSV is a simple headerless stream format with per-frame headers.
- **MacAMP:** `REJECT` (no video containers, no NSV). The *lesson* to keep: audio-only streams should be skippable without decoding video — irrelevant for MacAMP's format set.
- **Verdict:** `REJECT`.

#### CORE-30 MPEG frame/header parsing (`MP3Info`, `mpegutil`, VBRI, OFL)
- **Refs:** `in_mp3/MP3Info.cpp`, `mpegutil.cpp`, `CVbriHeader.cpp` (Fraunhofer VBRI), `OFL.cpp` (original-file-length + gaps), `LAMEinfo.cpp:286-398`.
- **Behaviour:** parses frame headers (bitrate/sample-rate/padding/mode, `LAMEinfo.cpp:79-140`), reads Xing/Info and VBRI VBR headers, extracts LAME tag fields — encoder delay/padding (`LAMEinfo.cpp:393-395`), ReplayGain words (`:370-388`), encoding method — and OFL gaps (`giofile.cpp:956-969`, with the −529/+529 sample correction for the decoder's own flush).
- **Deps/edge:** the −529/+529 adjustment exists because the MP3 decoder emits 529 samples of its own priming; getting this wrong shifts every gapless join.
- **MacAMP:** AudioToolbox does its own priming handling but exposes no numbers. `DEFER` (needs FFI to read `kAudioFilePropertyPacketSizeUpperBound`-style metadata, or a Blood-side bitstream parse). Consequence: MacAMP gapless is approximate (CORE-34).
- **Verdict:** `DEFER`.

#### CORE-31 Decoder delay reporting to the trimmer
- **Refs:** `in_mp3/DecodeThread.cpp:299-306`; `giofile.cpp:878-879,966-967,2454-2466` (prepad/postpad sources: LAME tag, OFL gaps, iTunes `pregap`/`postgap`).
- **Behaviour:** three sources of gap data in priority order, then `EndCutter.SetSize(delay, pre, post)`; pre-cut is skipped after a seek to 0 and the post-cut fills with silence so the last block is not truncated (`DecodeThread.cpp:57-77`).
- **Deps/edge:** `EndCutter::Write` holds back `cutSize` bytes of tail and interleaves them with the next write, so the cut point lands on a block boundary without dropping audio (`:105-127`).
- **MacAMP:** `DEFER` with CORE-30; the `EndCutter` *algorithm* is worth porting to Blood even without delay data (it is the correct way to trim a tail), but with zero gap values it is a no-op.
- **Verdict:** `DEFER`.

### 2.4 Output layer

#### CORE-32 Device open, format negotiation and max latency
- **Refs:** `OUT.H:41-52`; `out_wave/out_wave.cpp:152-260`; `out_ds/ds2.cpp:636-860`; `out_wasapi/main.cpp:113-190`.
- **Behaviour:** `Open(sr,nch,bps,bufferlenms,prebufferms)` returns the achieved latency in ms, which the input plugin feeds to the visualisation system (`SAVSAInit(maxlatency,srate)`), because the analyser must lag the sound by exactly that much. `bufferlenms == -666` is a sentinel meaning "the output clock will sync video" and disables silence-eating (`OUT.H:49-50`).
- **Deps/edge:** formats are re-negotiated per track; out_wave compares `sr/nch/bps` and either does a gapless hand-off (same format) or drains and recreates (`out_wave.cpp:162-191`). A failure to open is fatal for the track, not the app.
- **MacAMP:** `Speaker.open(room)` (`sound/speaker/speaker.blood:54-70`) hides the format (fixed 44.1 k stereo f32). `PORT` the *latency contract*: `speaker.c` must report its buffer depth in ms so `Told.Levels`/`Told.Wave` can be delayed by that much relative to `Told.Position`. Today the analyzer is not delay-compensated.
- **Verdict:** `PORT` (latency compensation), `REJECT` (per-track format negotiation).

#### CORE-33 Buffering and prebuffer
- **Refs:** `out_wave/out_wave.cpp:28` (`cfg_buf_ms=2000`, `cfg_prebuf=200`, `cfg_trackhack=200`); `out_wave/waveout.cpp:65-168` (double-buffer writer thread, `memcpy` wrap at `:144`), `464-471` (`CanWrite`); `out_ds/ds2.cpp:543-547` ("done prebuffering" when `data_written + BlockList.DataSize() >= prebuf`), `:765-768` (`prebuf = ms2bytes(cfg->preb)`, clamped to buffer size), `:847` (prebuf at least 1.5× the clear size); `out_ds/cnv_ds2.cpp:51` (`cfg_prebuf`, default and 0–20000 ms bound); `out_wasapi/main.cpp:148-149,223-229` (shared-mode buffer, `GetCurrentPadding`).
- **Behaviour:** playback starts only when `prebuf` bytes are queued, which is why a track begins with a deliberate delay. Underruns are detected as `data_buffered <= silence_buffered` (`ds2.cpp:612`) and stop the device rather than glitch.
- **Deps/edge:** prebuffer must be ≥ the output buffer's clear region or the device underruns immediately; `CanWrite` may legitimately never be as large as one frame, which is why the decode loop has a TODO about partial writes (`DecodeThread.cpp:732-733`).
- **MacAMP:** `Rig` already tracks `have/sent` and retries partially accepted blocks (`app/state.blood:36-45`). `PORT` the start gate: require N ms queued (recommend 200 ms, matching out_wave) before the first `Speaker.write`, and emit `Told.Position{ms:0}` while gated. Underrun policy: on `Speaker.heard()` stalling, pause and re-gate rather than skipping.
- **Verdict:** `PORT` (Phase 1–2; today MacAMP starts on the first block).

#### CORE-34 Gapless track change
- **Refs:** `out_wave/out_wave.cpp:157-191` (reuse device when format matches), `338-360` (`Close` keeps the device open when `gapless_stop`), `387-414` (`IsPlaying` arms `gapless_stop` only when the remaining latency is ≤ `cfg_trackhack`, 200 ms, and explicitly clears it otherwise); `out_ds/ds2.cpp:1181-1209` (`KillEndGap` trims trailing silence using `last_nonsil`), `136-187` (`test_silence`), `SoundBlockList.cpp` (block list keeps tail data addressable); `in_mp3/DecodeThread.cpp:48-135` (`EndCutter`), `361-362` (`config_gapless && endCut`), `674-675` (`CalculateCodecDelay`).
- **Behaviour:** three cooperating mechanisms: (1) decoder trims encoder delay/padding; (2) output trims trailing digital silence at track end (`silence_delta` from `cfg_sil_db`) so a silent tail does not create a gap; (3) the device is not closed between tracks of identical format, so there is no re-open latency.
- **Deps/edge:** silence trimming only when the tail is *digitally* silent and only above the configured threshold; `KillEndGap` refuses if `last_nonsil < 0` (the whole buffer was silent). `out_ds` disables silence-eating when the video clock sentinel was passed (`OUT.H:50`).
- **MacAMP:** `Speaker` opens once per track today (`Rig.clear` closes it). `PORT`: keep the speaker open across `Ended`→next `Load` when the format is unchanged (it always is: 44.1 k stereo), and trim a digitally-silent tail before `finish`. Sample-exact gapless needs CORE-30/31 data → `DEFER`. Net effect after the port: gap drops from "device reopen" (~30–100 ms) to "decoder padding only" (~26 ms MP3 typical).
- **Verdict:** `PORT` (device reuse + tail trim, Phase 2), `DEFER` (sample-exact).

#### CORE-35 Fades and crossfade
- **Refs:** `out_ds/ds2.cpp:1091-1097` (`Fade`), `1098-1119` (`FadeAndForget`), `1120-1133` (`FadeX`), `1134-1168` (`FadePause`), `552-569` (the `wait` instance hand-off when its latency drops below `waitfade`), `cnv_ds2.cpp:60` (`cfg_wait` "Full fadeout when exiting Winamp"), `:610` (`waitfade = cfg_dofades ? 50 : 0`).
- **Behaviour:** a *new* `DS2` object is created for the incoming track while the old one keeps playing its tail; when the old one's remaining latency ≤ `waitfade` it is faded out and destroyed. Fade-pause fades to zero, pauses, and fades back on resume. Fades are logarithmic in volume (`VolCtrl` mode-dependent, CORE-36).
- **Deps/edge:** fades require the volume control to be sample-accurate in time (`SetTime`/`SetFade` with byte-domain time), which is why `DsVolCtrl` works in bytes, not ms (`VolCtrl.cpp:107-132,181-184`).
- **MacAMP:** `DEFER`. A true crossfade needs two decoders and two output taps; MacAMP has one `Speaker`. Cheap approximation worth doing in Phase 3: fade-out over the last 250 ms of a track and fade-in over the first 250 ms (gain ramp in the worker, no second decoder), exposed as a setting. `FadePause` `PORT` early (it is one gain ramp on pause, and it is what makes pause feel right).
- **Verdict:** `PORT` (fade-pause, Phase 2), `DEFER` (crossfade), `REJECT` (dual-device `DS2` instance model).

#### CORE-36 Volume/pan curves and application point
- **Refs:** `out_ds/VolCtrl.cpp:4-24` (`lin2log_vol`, `log2lin_vol`, `lin2log_pan`, `log2lin_pan`), `26-84` (`MapVol`, three modes), `107-132` (fade scheduling), `134-174` (`Apply` → `IDirectSoundBuffer::SetVolume(CurVol*100)`), `181-184` (`RelFade`), `186-194` (`Stat_GetVolLeft/Right`); `out_wave/waveout.cpp:404-433` (hardware volume when available), `555-610` (`do_altvol`: software volume when the device has no volume control).
- **Behaviour:** three volume laws. Mode 0: linear→dB (`20*log10(v)`, floor −100 dB) with pan as `20*log10(1−|p|)` on the attenuated side. Mode 1: `LogVolMin*(v−1)` dB plus constant-power pan `sqrt(0.5∓0.5p)`. Mode 2: `100*(v^0.25−1)` dB — the squashed curve that makes Winamp's slider feel linear to the ear at the top and steep at the bottom — plus the same constant-power pan.
- **Deps/edge:** pan is applied as *separate* left/right gains, not as a balance on one gain, so panning at low volume does not lose level. `Apply` writes only on change (`CurVol != LastVol`) to avoid device spam. `do_altvol` exists because many waveOut devices ignore `waveOutSetVolume`.
- **MacAMP:** `Speaker.volume` is a single scalar (mode 0-ish). `PORT` mode 2 as the slider law, computed in the UI (`app/panels.blood`) so the handle position matches Winamp's feel, and send the *linear* result to `Speaker.volume`. Pan: compute per-channel gains in the worker (constant power, `sqrt(0.5∓0.5p)`).
- **Verdict:** `PORT` (Phase 2).

#### CORE-37 Resampling
- **Refs:** `Src/Winamp/Resampler.cpp:25-65` (WAVEFORMATEXTENSIBLE builders), `67-103` (ctor: `acmStreamOpen(..., ACM_STREAMOPENF_NONREALTIME)`; **`sizeFactor` computed as a product, see §7-D2**), `136-164` (`Convert`, `ACM_STREAMCONVERTF_BLOCKALIGN` vs `…_END`), `Src/Winamp/ResamplingReader.cpp`; `out_wave/out_wave.cpp:45-50` (`SSRC_create(...)` with dither/pdf/fast options), `211-232` (only resample when the requested rate/depth differs).
- **Behaviour:** two independent resamplers — ACM (Media Foundation/DirectSound ACM codecs) for the decode-file path, and the bundled SSRC (Shinji's SRC) in out_wave for real-time output with optional dither and PDF shaping.
- **Deps/edge:** the ACM path streams through an internal buffer that can hold leftover bytes between calls (`Resampler::UseInternalBuffer`, `:114-129`), which the reader must respect or it will duplicate audio.
- **MacAMP:** already handled inside `sound/mac/files.c:126-135` (`AudioConverterNew` with `kAudioConverterQuality_Max`) — i.e. the SSRC equivalent is AudioConverter. `PORT` nothing mechanically; `REJECT` ACM and SSRC. One improvement to `PORT`: expose whether resampling happened, so the LCD can show the *file's* rate (Winamp shows source rate, not output rate) — `File.rate()` already returns the native rate, so just use it in `Told.Position`.
- **Verdict:** `PORT` (rate readout), `REJECT` (resampler implementations).

#### CORE-38 WASAPI output specifics
- **Refs:** `out_wasapi/main.cpp:25-29` (COM interfaces), `113-190` (`Open`: shared mode, `GetBufferSize`), `223-229` (`CanWrite` from padding), `236-260` (`Write` → `GetBuffer`/`ReleaseBuffer`), `284-314` (volume/pan via `ISimpleAudioVolume`-style call), `316-328` (`Flush`), `329-353` (`GetOutputTime`/`GetWrittenTime` from `IAudioClock`).
- **Behaviour:** shared-mode event-driven render with the OS mixer; latency from the shared buffer; position from the audio clock rather than a counter.
- **Deps/edge:** shared mode means the OS may resample again; the plugin's rate is a *request*, not a guarantee — the same trap as MacAMP's fixed 44.1 k.
- **MacAMP:** `sound/mac/speaker.c` is the analogue (AudioQueue/CoreAudio). `PORT` the clock discipline: derive `Told.Position` from frames actually heard (`Speaker.heard()`) plus the file origin, not from frames written. That is exactly the WASAPI `IAudioClock` idea.
- **Verdict:** `PORT` (clock discipline).

#### CORE-39 Disk writer (out_disk)
- **Refs:** `out_disk/main.cpp:47-53` (modes AUTO/WAV/RAW), `54` (filename templates `%title%`, `%filename%`, `%title%_%extension%`, `%filename%_%extension%`), `61` (single-file path), `571-610` (`WAVEFORMATEX`, extension choice), `693-725` (header patch: `RIFF`/`WAVE` rewrite on close), `1202` lines total incl. config UI.
- **Behaviour:** a "null" output that writes PCM to disk, one file per track or one long file, with a WAV header patched at close; RAW mode writes headerless PCM for encoders.
- **Deps/edge:** `Open` returns latency 0 — the decode loop then runs uncoupled and must be throttled by disk speed; failure to open a file aborts that track.
- **MacAMP:** `DEFER` (a "record what you play" feature). If added: a second `Speaker`-shaped sink writing to `.wav` via `std.sys.Fs`, fed by the same worker, gated behind a setting. Not Phase 1–3.
- **Verdict:** `DEFER`.

#### CORE-40 Output mode-change notifications
- **Refs:** `Out.cpp:98-106`; `OUT.H:119-130` (`OUT_UNSET`, `OUT_SET`, `OUT_PLAYBACK`).
- **Behaviour:** the active output is told when it gains/loses the role, and again at playback start, so it can release exclusive resources (WASAPI exclusive, ASIO-style drivers).
- **MacAMP:** single output → `REJECT`.
- **Verdict:** `REJECT`.

#### CORE-41 Silence handling / "silence eating"
- **Refs:** `out_ds/ds2.cpp:131-134` (`calc_silence` from dB + bit depth), `136-187` (`test_silence` scans interleaved frames for first/last non-silent sample), `612-620` (underrun), `cnv_ds2.cpp` (`cfg_sil_db` threshold), `OUT.H:49-50` (`-666` disables).
- **Behaviour:** the output distinguishes "buffer drained" from "buffer contains only silence" so a silent tail neither underruns nor produces a click; the last non-silent byte is remembered for `KillEndGap`.
- **Deps/edge:** threshold is in −0.1 dB units scaled by bit depth, so the same setting behaves the same at 8/16/24/32 bit.
- **MacAMP:** `PORT` the concept in the worker: track `last_nonsil` frame while writing; at EOF, `Speaker.finish` after the last non-silent frame plus a short guard (5 ms) instead of after the whole buffer. Small, high-value.
- **Verdict:** `PORT` (Phase 2, with CORE-34).

#### CORE-42 Clock model: written vs played
- **Refs:** `OUT.H:71-72`; `out_wave/out_wave.cpp:466-491`; `out_wasapi/main.cpp:345-353`; `in_mp3/main.cpp:220-221`.
- **Behaviour:** `GetOutputTime` = audible position, `GetWrittenTime` = end of queued data. Their difference is the buffered lead, and subtracting it converts the decoder's write position into a display position. This single formula is what keeps the LCD honest across seeks, fades and variable latency.
- **MacAMP:** `Speaker.state()` gives `heard` and queue depth (`speaker.blood:100-120`). `PORT` the formula into `Told.Position` (see CORE-38) and use the same value for the seek-bar thumb.
- **Verdict:** `PORT`.

#### CORE-43 Output plugin identity and safe mode
- **Refs:** `Out.cpp:39` (`OUT_VER`/`OUT_VER_U`), `44-51` (`g_safeMode` id whitelist), `OUT.H:21-30` (module ids: waveout 32, gapless 64, xfade 63, disk 33, dsound 38, NULL 65, mm2 69, wasapi 70).
- **Behaviour:** only known-good modules load in safe mode; ids exist so the host can reason about capabilities without string compares.
- **MacAMP:** `REJECT` (no third-party outputs).
- **Verdict:** `REJECT`.

#### CORE-44 Multiple output instances
- **Refs:** `out_ds/ds2.cpp:97` (`ds2s` list), `189-201` (ctor links into list), `515-522` (`g_quitting_waiting` destroys instances as they drain), `952-980` (`CanWrite` sums across instances).
- **Behaviour:** several `DS2` objects coexist so an outgoing track can finish while the next starts; global volume/pan are applied to all (`SetVolume` propagates to `wait`, `:1043-1063`).
- **MacAMP:** `REJECT` (one speaker). Note for the future: crossfade would need this pattern, which is why CORE-35 is deferred rather than rejected outright.
- **Verdict:** `REJECT` (for now).

### 2.5 DSP

#### CORE-45 DSP plugin chain
- **Refs:** `Src/Winamp/DSP.cpp:8-40` (`dsp_init`: safe-mode skip, `winampDSPGetHeader2`, version window check `>= DSP_HDRVER && < DSP_HDRVER+0x10`, `getModule(num)`), `42-69` (`dsp_quit`, SEH-guarded `Quit`), `71-74` (`dsp_isactive`), `76-85` (`dsp_dosamples`); `DSP.H:14-17` (sample count contract).
- **Behaviour:** exactly **one** DSP module is active at a time; the host calls `ModifySamples` in place on the decoded block, and the return value (0.5×…2×) tells the caller how many samples to write. `bps/nch/srate` are passed through so the plugin can convert.
- **Deps/edge:** the decode loop must reserve room for 2× the block (`DecodeThread.cpp:731`) and re-derive `g_samplebuf_used` from the returned count (`:761`). A DSP that returns 0 silently drops audio.
- **MacAMP:** MacAMP has no plugin DSP stage. `PORT` the *slot*, not the plugin ABI: a `dsp` stage in the worker between decode and EQ with signature `fn run(mut block: [f32], rate: u64) -> u64`, compiled from `plugins/`. Reserve 2× block capacity as the contract does. Phase 4 (with the plugin registry).
- **Verdict:** `PORT` (slot, Phase 4), `REJECT` (DLL ABI).

#### CORE-46 DSP selection, safe mode and activity signalling
- **Refs:** `DSP.cpp:10-11,18-19` (safe-mode return; no plugin configured → return); `In.cpp:1082-1090` (`eq_isactive` returns 1 when DSP active); `options_dsp.cpp` (UI).
- **Behaviour:** the DSP is chosen by name+index in config, loaded lazily at play, and unloaded on change; its presence changes buffer sizing decisions in the input plugin.
- **MacAMP:** `REJECT` selection UI for now; the slot from CORE-45 covers it later.
- **Verdict:** `REJECT` (now).

#### CORE-47 Signal Processing Studio (dsp_sps) — scriptable DSP
- **Refs:** `Src/Plugins/DSP/dsp_sps/dsp_sps.cpp:44-66` (header + `getModule`), `:68-79` (module struct); `sps_common.cpp:31-53` (context, `NSEEL_VM_alloc`), `144-190` (variable registration and three compiled code blocks), `sps_common.h:16-61` (`SPSEffectContext`, `sliderpos[4]`, `triggers[4]`, `SPS_process_samples`); `sps_configdlg.h` (editor UI), `constant.bin`/`function.bin`/`operator.bin` (syntax tables for the editor).
- **Behaviour:** an embedded EEL2 compiler with three script slots (init / per-sample / per-slider), exposing `spl0`, `spl1`, `skip`, `repeat`, `nch`, `srate`, `slider1..4`, `trig1..4`. Users write sample-accurate DSP in a text box; the plugin recompiles on edit and on slider moves.
- **Deps/edge:** `skip`/`repeat` let a script resample or hold samples, which breaks the "same count out" assumption — hence the 0.5×–2× contract.
- **MacAMP:** `REJECT` (would mean porting an EEL VM and a script editor; enormous for the payoff). If scripting is ever wanted, a Blood-native plugin with a typed gain/filter API is the right shape, not EEL.
- **Verdict:** `REJECT`.

#### CORE-48 SHOUTcast Source DSP (dsp_sc)
- **Refs:** `Src/Plugins/DSP/dsp_sc/main.cpp:10-14` (name/version), `31-37` (encoder includes), `430-461` (per-encoder config and `SHOUTCAST_OUTPUT Encoder[NUM_ENCODERS]`), `650-700` (encode + output pump, `OM_ENCODE`/`OM_OUTPUT|OM_OTHER`); `sc2srclib/shoutcast_output.cpp`, `sc2srclib/Encoders/c_encoder_*.cpp`, `crossfader/c_crossfader.cpp`.
- **Behaviour:** captures the pipeline (or a soundcard), encodes to MP3/AAC/AAC+/NSV at a chosen bitrate, and pushes to a SHOUTcast v1/v2 DNAS server with title updates and a crossfader between tracks.
- **Deps/edge:** needs the DNAS protocol (`uvAuth21` auth), an encoder for every output format, and a second copy of the audio (it is a tap, not a transform).
- **MacAMP:** `REJECT` (broadcasting is out of scope; the `dsp_sc` UI alone is bigger than MacAMP's whole window).
- **Verdict:** `REJECT`.

### 2.6 EQ

#### CORE-49 EQ enable, flat bypass and "top band" tracking
- **Refs:** `Src/Winamp/In.cpp:1253-1280` (`eq_set`), `1264-1273` (flat detection), `1274` (`preamp_val` lookup), `1152-1222` (`eq_dosamples_4front` guard: `filter_enabled && !(UsesOutputPlug & IN_MODULE_FLAG_EQ)`).
- **Behaviour:** `eq_set(on, data[10], preamp)` decides whether the EQ runs at all: if `on` is false, or every band is 31 (0 dB) and preamp is 31, `filter_enabled = 0` and samples pass untouched. It also computes `filter_top2` (highest non-flat band) and `preamp_val` from the 64-entry table. The DSP plugin always runs after the EQ even when the EQ is bypassed (`:1221`).
- **Deps/edge:** a *cut-only* EQ still runs (it is not "flat" unless everything is 31); the preamp alone can enable the chain. Input plugins with their own EQ (`IN_MODULE_FLAG_EQ`) skip the host EQ but still get RG and DSP.
- **MacAMP:** `sound.Eq.is_flat()` (`eq.blood:221-225`) is the analogue. `PORT` the *precise* flat test: Winamp requires preamp 0 dB **and** all ten bands 0 dB; MacAMP should also require `!eq_settling()` so a gliding band does not click back to bypass.
- **Verdict:** `PORT` (Phase 2).

#### CORE-50 10-band EQ engine (4Front EQ10)
- **Refs:** `Src/Winamp/eq10dsp.cpp:36-66` (`eq10_bsetup2`: RBJ-style bandpass coefficients), `68-77` (`eq10_bsetup`: two coefficient sets per band — `Q*0.5` for cut, `Q*2.0` for boost), `79-96` (`eq10_setup`), `98-206` (`eq10_processf`), `208-216` (`db2gain` = `10^(dB/20) − 1`, i.e. *excess* gain, so 0 dB is a true bypass), `219-231` (`eq10_setgain`); `eq10dsp.h:35-41` (`EQ10_TRIM_CODE 0.930`, `TRIM_RELEASE 0.700`, `EQ10_NOFBANDS 10`, `EQ10_Q 1.41`), `:53-70` (band state: `ua0/ub1/ub2` boost, `da0/db1/db2` cut, `x1/x2/y1/y2`).
- **Behaviour:** per channel, ten cascaded bands. Each band is a *bandpass* whose output is added back to the input (`out = y0 + in`, `:162`), which is how the peaking response is formed without a separate numerator. `eq10_bsetup2(int u,…)` selects the destination set by sign (`eq10dsp.cpp:48-58`): the call order in `eq10_bsetup` is `bsetup2(-1,…,Q*0.5)` then `bsetup2(1,…,Q*2.0)` (`:72-73`), so **cut is broader** (Q 0.705) and **boost is narrower** (Q 2.82) — the opposite of the usual symmetric design, and the reason the Winamp EQ sounds musical rather than phasey. State is `double` with a `+1e-30` denormal guard (`:143-149`).
- **Deps/edge:** one `eq10_t` per channel (`calloc(g_nch, sizeof(eq10_t))`, `In.cpp:1019`), reallocated when the channel count changes; coefficients are recomputed only on rate change (`filter_srate != srate`, `In.cpp:1154`); the processor supports striding (`idx`,`step`) so it can run on interleaved stereo in place with a separate output buffer (`In.cpp:1176-1180`).
- **MacAMP:** MacAMP's `Bell` (`sound/eq/eq.blood:56-100`) is a **single** RBJ peaking SVF with `Q = 1.414`, which is close in spirit but not identical in response. `PORT` the two-coefficient-set idea: add `boost_q: f64 = 0.707`, `cut_q: f64 = 2.83` to `Bell`, choose by sign of `db`, keep the existing glide and limiter. This is a contained change in `sound/eq/eq.blood` and a `eq_tests.blood` case comparing the magnitude response at 1 kHz for +6 dB and −6 dB against the Winamp numbers. Do **not** port the `+1e-30` hack (f64 in Blood is not hitting denormals the same way; measure first).
- **Verdict:** `PORT` (Phase 2).

#### CORE-51 Band frequency tables
- **Refs:** `eq10dsp.cpp:28-29` (`{70,180,320,600,1000,3000,6000,12000,14000,16000}` "winamp style" vs `{31,62,125,250,500,1000,2000,4000,8000,16000}` ISO); `benskiQ/benskiQ.cpp:16-17` (same two tables, ISO uses 31.5/63); `WinampAttributes.h:29-30` (`EQ_FREQUENCIES_WINAMP=0` default); `Equi.cpp:242-253` (label strings for both tables).
- **Behaviour:** user-selectable band layout. The default (Winamp) table is *not* octave-spaced: 70/180/320/600 then a 1 k anchor, then 3 k/6 k/12 k/14 k/16 k crowded at the top.
- **Deps/edge:** the visual labels and the DSP frequencies must come from the same table or the panel lies. `Equi.cpp:242-253` is the single source for labels; `eq10_setup` for coefficients.
- **MacAMP:** the BRIEF already records a *proposed index mapping* of the classic 60/170/…/16k labels onto MacAMP's octave bands (31.25…16 k) and marks it as awaiting approval. `PORT` both tables as data (`sound/eq/bands.blood`: `WINAMP_BANDS`, `ISO_BANDS`) and make `Eq.set_layout(layout)` reselect; keep MacAMP's octave table as the default until James approves, per BRIEF. Labels must come from the same array.
- **Verdict:** `PORT` (data + setter, Phase 2).

#### CORE-52 Preamp
- **Refs:** `In.cpp:1092-1106` (`eq_lookup1[64]` table, index 31 = 1.0), `1274` (`preamp_val = eq_lookup1[preamp]`), `1175` (applied as a *sample-domain* multiply before the EQ); `benskiQ.cpp:44-47` (`VALTOGAIN`); `config.h:128` (`config_preamp` default 31); `draw_eq.cpp:204` (preamp line in the response curve).
- **Behaviour:** preamp is not a dB value at the API; it is an index 0…64 (well, 0…63 used) into a hand-built gain table that is *asymmetric*: 0…30 map to +12…0 dB, 31 is unity, 32…63 map to −12…0 dB. The table is not a pure exponential — it is a perceptual curve (4.0 down to 0.25).
- **Deps/edge:** preamp is applied **before** the EQ bands and therefore also scales the signal that the limiter sees; a big preamp boost with a boosting EQ is what the limiter exists for.
- **MacAMP:** `Eq.set_preamp(db)` with `MAX_DB = 12`, linear in dB. `PORT` the asymmetric index mapping (a 64-entry table in Blood generated from `eq_lookup1`'s values) so the slider and the sound match Winamp for the same pixel; or, if James prefers a dB slider, keep the dB model and accept the difference. Recommend: keep dB internally, but *map the UI slider through the Winamp curve* so mid-position is exactly 0 dB.
- **Verdict:** `PORT` (Phase 2; UI mapping mandatory, DSP mapping optional).

#### CORE-53 EQ limiter (trimmer)
- **Refs:** `eq10dsp.cpp:177-199`; `eq10dsp.h:32-36` (`EQ10_TRIM_CODE 0.930` = −0.6 dB, `EQ10_TRIM_RELEASE 0.700` s); `eq10dsp.cpp:92-95` (`detectdecay = pow(0.001, 1/(rate*release))`); `WinampAttributes.cpp:46` (`config_eq_limiter` default true); `EQConfigGroup.cpp:19-20` (exposed as `limiter`).
- **Behaviour:** a **sample-by-sample** peak follower over the *post-EQ* signal (`eq10dsp.cpp:181-193`): if `|x| > detect` then `detect = |x|`; if `detect > 0.93` the sample is scaled by `0.93/detect`; then `detect *= detectdecay` on every sample. It is a look-back limiter with no look-ahead, so the first sample of a transient is untouched and the gain reduction then eases off over the 700 ms release.
- **Deps/edge:** the detector is per-channel (each `eq10_t` has its own `detect`), so hard-panned material is limited per side. The `+1e-30` after each update is a denormal guard, not part of the algorithm.
- **MacAMP:** `sound/eq/eq.blood` has a limiter with `CEILING = 0.95`, `HOLD = 1100` frames and a soft knee. `PORT` the Winamp numbers as an option (`ceiling 0.93`, release 700 ms, no knee) and keep MacAMP's softer default — or adopt 0.93/700 ms outright if fidelity wins. Recommendation: adopt 0.93 and a 700 ms release; keep the soft knee (it prevents the "limiter click" the Winamp original can produce).
- **Verdict:** `PORT` (Phase 2, parameter change + test).

#### CORE-54 Alternate EQ engine (benskiQ, constant-Q)
- **Refs:** `Src/Winamp/benskiQ/benskiQ.cpp:16-27` (`benskiQ_freqs`, `BENSKIQ_Q 1.41`, `benskiQ_init`), `30-47` (`VALTODB`, `VALTOGAIN`), `49-61` (`benskiQ_eq_set`), `160-176` (`benskiQ_reset`: sets rate/channels and `filter_top` from Nyquist), `194-231` (`benskiQ_eq_dosamples`, note `bps != 32` guard); `EqBand.cpp:35-58` (s-domain `{1, 1/Q, 1}` / `{1, gain/Q, 1}`, `bypass` when `|gain−1| < 0.02`), `60-72` (`process` skips bypassed bands); `Biquad.cpp:30-61` (bilinear `s→z` with `k = 1/tan(π f0/fs)`), `63-134` (2-sample unrolled block), `145-159` (single sample).
- **Behaviour:** a mathematically cleaner EQ: true peaking biquads in the s-domain, transformed with the bilinear transform, one per band, gain as a *linear multiplier* on the numerator's middle coefficient. Bands whose gain is within ¼ dB of unity are skipped entirely (`bypass`).
- **Deps/edge:** `filter_top` is capped by Nyquist (`f*2 <= srate`), so at 22.05 kHz only the lower bands run — a real, audible behaviour the 4Front engine does not have (it silently zeroes coefficients instead, `eq10dsp.cpp:44`). Processing is float-per-channel with a `float**` layout, and 32-bit input is refused.
- **MacAMP:** this is *closest* to what `sound.Eq` already does (RBJ peaking bells, per-band skip when flat). `PORT` the Nyquist cap (`filter_top`) — cheap and correct. `REJECT` the s-domain/bilinear detour (the RBJ form is the same filter computed directly). Keep MacAMP's `is_flat` short-circuit as the equivalent of `bypass`.
- **Verdict:** `PORT` (Nyquist cap), `REJECT` (second engine).

#### CORE-55 EQ value encoding (0…63 ↔ dB) and centre snap
- **Refs:** `In.cpp:1224-1236` (`VALTODB`: `v−31`, clamp −31…32, positive → `−12·v/32`, negative → `−12·v/31`); `benskiQ.cpp:30-42` (identical); `Equi.cpp:216-227` (pixel ↔ value: `p = 63−12−((63−v)*52)/64`, `d = ((y−click_yoffs−top)*64)/52`, clamp 0…63, **snap to 31 within ±1 unless Shift**, `Equi.cpp:227`); `Equi.cpp:254-258` (tooltip dB = `(v−31.5)/31.5·−12`, zeroed inside ±0.32).
- **Behaviour:** the byte value is asymmetric about 31 so that +12 dB and −12 dB are both reachable but with different step counts (31 steps down, 32 up). Dragging near the centre snaps to exactly 0 dB unless Shift is held (a 5.66 change).
- **Deps/edge:** the snap is in *value* space, so it applies to keyboard and programmatic changes too; presets are stored as raw bytes so they carry the asymmetry.
- **MacAMP:** `Order.Band{ix, db}` takes dB directly. `PORT` the mapping in the UI layer only: slider pixel → Winamp byte → dB, so the handle positions and readouts match; keep `Band{db}` in dB on the wire. Snap-with-Shift `PORT` (it is a nice touch and cheap).
- **Verdict:** `PORT` (UI mapping).

#### CORE-56 EQ presets, .EQF files and per-track autoload
- **Refs:** `Src/Winamp/Eq.cpp:40` (`sig = "Winamp EQ library file v1.1\x1A!--"`), `901-935` (`writeEQfile`), `937-967` (`readEQfile`), `969-1002` (`deleteEQfile`: read-modify-write via `.TMP` + `MoveFile`), `1004-1030` (`addEQtolistbox`), `42-51` (`eq_autoload`: per-folder preset named after the *file*, falling back to `Default`); `Equi.cpp:182,273,296-298` (`eq_set` on every change).
- **Behaviour:** presets are a flat binary file: the 30-byte signature then repeated records of `filename[_MAX_FNAME+1] · bands[10] · preamp[1]`. Two libraries: the global one (`EQDIR1`, has `Default`) and a per-folder one (`EQDIR2`) used by autoload when "autoload preset on play" is on (`config_autoload_eq`, default off, `config.h:106`).
- **Deps/edge:** autoload is keyed by the *file name* inside the folder, so a preset travels with a ripped album. There is no record count in the file: reading stops at the first short read, and a name that appears twice resolves to the first occurrence. The signature is checked only on the first `lstrlenA(sig)` bytes (`Eq.cpp:943-948`); a file whose *first* record does not match is not rejected, it is simply never found, and `writeEQfile` truncates the whole file when the header is wrong (`Eq.cpp:907-913`), so a corrupt preset library is destroyed rather than repaired — see §7-D3.
- **MacAMP:** has 12 built-in `Preset` curves (`sound/eq/presets.blood:12-74`), no files. `PORT`: (a) EQF read/write in Blood (`app/eqfile.blood`) with the *correct* signature check, so Winamp preset files import; (b) per-track autoload keyed by file stem in the track's folder, then `Default`; (c) the preset list UI (GD-EQ3). Phase 3.
- **Verdict:** `PORT` (Phase 3).

#### CORE-57 EQ band limiting by sample rate
- **Refs:** `benskiQ.cpp:168-175` (`for (x=0; x<10 && freq[x]*2 <= srate; x++); filter_top = min(x, filter_top2)`), `209` (`for (x=0; x < filter_top; x++)`); `eq10dsp.cpp:41-44` (rate clamped 4 k…384 k; `freq >= rate*0.499` → zeroed coefficients).
- **Behaviour:** bands above Nyquist are dropped (benskiQ) or made no-ops (EQ10). At 44.1 kHz all ten bands run; at 22.05 kHz the 12 k/14 k/16 k bands stop.
- **Deps/edge:** dropping bands also drops their UI handles' effect but not their stored values — switching rate must not clear the preset.
- **MacAMP:** playback is always 44.1 kHz (`files.c:126`), so all ten bands always run. `PORT` the guard anyway (cheap, and correct if the fixed rate ever changes): skip bands with `hz > rate*0.499`.
- **Verdict:** `PORT` (guard only).

#### CORE-58 EQ/DSP/ReplayGain ordering and input-flag interaction
- **Refs:** `In.cpp:1146-1222` (order: `FillFloat(samples → float, preamp*nonRG*RGpreamp)` → per-channel `eq10_processf` → `FillSamples` → `dsp_dosamples`); `In.cpp:1082-1090`; `benskiQ.cpp:196-230` (same order).
- **Behaviour:** the chain is **ReplayGain + preamp (gain) → EQ → DSP**. Volume is *after* all of it, in the output plugin. ReplayGain is folded into the same float conversion as the preamp, i.e. one multiply.
- **Deps/edge:** because RG is applied before the EQ, an EQ boost can still clip even with RG on — that is exactly what the EQ limiter catches. Conversely the DSP sees post-EQ samples, so a DSP's own limiter is the last line of defence.
- **MacAMP:** worker today: `File.read` → `Eq.process` → `Speaker.write` with `Speaker.volume`. `PORT` the order explicitly and document it in `sound/README.md`; insert RG as a gain before `Eq.process` in Phase 3 (CORE-72). Do not move volume into the chain — keep it at the speaker so it also scales fades.
- **Verdict:** `PORT` (documented order).

### 2.7 Metadata and title formatting

#### CORE-59 Tag reading: ID3v1/v2, APEv2, Lyrics3
- **Refs:** `in_mp3/ID3v1.cpp`, `ID3v2.cpp` (653 lines), `apev2.cpp`, `Lyrics3.cpp`, `id3.cpp` (555 lines, dispatcher), `ExtendedRead.cpp`, `WasabiMetadata.cpp`; library code `Src/id3v2/*` (field/frame/header parsing, unsync, UTF-16), `Src/apev2/*` (header/tag/item).
- **Behaviour:** layered read: ID3v2 (any version, unsynchronised, UTF-16 with BOM), then APEv2 (footer-based, at end), then Lyrics3v2, then ID3v1 as last resort; each layer can override or supply individual fields. Writes go to the highest-priority layer the file already has.
- **Deps/edge:** ID3v2.4 sizes are syncsafe, 2.3 are not; APE items may be binary; a file can carry contradictory tags in two layers, in which case field-level priority wins, not whole-tag.
- **MacAMP:** `sound.files.read_tags` (`tags.blood:90-137`) reads tags through AudioToolbox metadata, which covers ID3v2 (and ID3v1 in most cases), but **not** APEv2 or Lyrics3. `PORT` the field-priority *policy* (title/artist/album/track/year/genre, empty string means absent, never overwrite with a filename when a tag exists) — and add a fallback to the filename stem via `sound.files.Song.title`. `DEFER` APEv2 support (needs a Blood-side parser; only matters for older rips).
- **Verdict:** `PORT` (policy), `DEFER` (APEv2/Lyrics3).

#### CORE-60 VBR headers: Xing/Info, VBRI, LAME tag
- **Refs:** `in_mp3/CVbriHeader.cpp`, `MP3Info.cpp`, `LAMEinfo.cpp:286-398`, `OFL.cpp`; consumption `giofile.cpp:860-890,950-972`.
- **Behaviour:** reads the first frame's ancillary data to get frame count, byte count, 100-point TOC, encoder delay/padding, ReplayGain words and the encoding method; falls back to OFL for original length and gaps; falls back to CBR size/bitrate if none present.
- **Deps/edge:** a "Xing" header in a CBR file (lame writes "Info") must not be treated as VBR for seeking; TOC entries of 0 mean "not set" and are skipped (`giofile.cpp:886-890`).
- **MacAMP:** not available. `DEFER` (same as CORE-30). Note the practical consequence: MacAMP cannot distinguish CBR from VBR for the bitrate readout — `File.bit_rate()` gives an average, which is the right thing to show anyway.
- **Verdict:** `DEFER`.

#### CORE-61 Advanced title formatting (ATF / tagz)
- **Refs:** `Src/Winamp/tagz.cpp:91-127` (`FormatTitle` — spec override, `WINAMP5_API_TAGZ->format`, CR/LF → space via `CleanupTitle`), `129-148` (`FormatTitleExtended`), `150-178` (`FormatTitle(waHookTitleStructW*)` — asks the input plugin for `length`/`type` first), `183-220` (`GetTag`: `filename`, `folder`); `Src/tagz/functions.cpp:1143-1206` (function table: `if`, `if2`, `upper`, `lower`, `pad`, `cut`, `left`, `right`, `abbr`, `filepart`, `num`/`dec`, `len`, `replace`, …); `Winamp/config.h:84` (default spec `[%artist% - ]$if2(%title%,$filepart(%filename%))`).
- **Behaviour:** a small template language over tag fields: `%field%` substitution with `[...]` conditional groups, `$function(args)` calls, `$if2(a,b)` for first-non-empty, and pseudo-fields `filename`/`folder`. The default spec yields "Artist - Title", falling back to the file name.
- **Deps/edge:** unknown `%field%` expands to empty, so `[%artist% - ]` disappears cleanly; length is fetched from the input plugin and formatted `(m:ss)` by the *marquee*, not by ATF; `$num(x,digits)` zero-pads track numbers.
- **MacAMP:** the playlist shows file names today. `PORT` a *subset* in Blood (`app/titlefmt.blood`): `%artist% %title% %album% %track% %year% %genre% %filename% %folder%`, `[ ]` groups, and `$if2`, `$upper`, `$lower`, `$num`, `$filepart`, `$len`, `$left`, `$right`. Reject the rest of the function table. Default spec: identical string to Winamp's. Phase 2. Tests: empty artist, missing title, UTF-8 artist, track number padding.
- **Verdict:** `PORT` (subset).

#### CORE-62 Extended file info service and caching
- **Refs:** `Src/Winamp/Metadata.cpp:24-38` (service forwards to `in_get_extended_fileinfoW`), `Src/Winamp/TagProvider.cpp`, `in_mp3/ExtendedRead.cpp`, `in_mp3/ExtendedInfo.cpp`; `tagz.cpp:204-220` (`GetExtendedTag` goes through `IPC_GET_EXTENDED_FILE_INFOW_HOOKABLE` so plugins can hook it).
- **Behaviour:** a single "ask for tag X of file Y" entry point that routes to the owning input plugin, with a hook so other components can intercept. Callers include the title formatter, the playlist, and the media library.
- **Deps/edge:** it is called *very* often (once per visible playlist row per redraw), so implementations cache by filename+mtime.
- **MacAMP:** `sound.files.read_tags(path)` per row would re-open the file. `PORT` a memo table in `app/state.blood`: `path → Tags` + `mtime`, invalidated on playlist change and on `Told.Track`. Phase 2 (needed as soon as ATF is on).
- **Verdict:** `PORT`.

#### CORE-63 File Info dialog (tag editor, artwork, autotag)
- **Refs:** `Src/Winamp/FileInfo.cpp:93-140` (modern tabbed dialog), `701-1027` (`FileInfo_Metadata` tab), `1327-1877` (`FileInfo_Artwork` tab: add/remove/replace art, image decode via `svc_imageLoader`), `653-700` (autotag tab), `1971-2192` (batch "update files" progress), `2193+` (`EditInfo` legacy dialog), `:300` (genre table).
- **Behaviour:** a three-tab editor (Metadata / Artwork / Auto-tag) that writes tags through the input plugin and can batch-apply across a selection, with album art embedded into the file.
- **Deps/edge:** writing tags can invalidate the currently-playing file (`Play.cpp:28-36` handles that); ID3v2 padding must be preserved or every edit rewrites the file.
- **MacAMP:** `DEFER` (Phase 5+). A read-only "Track info" panel is cheap and worth doing earlier; writing tags needs a Blood-side ID3v2 writer, which is a project of its own.
- **Verdict:** `DEFER`.

#### CORE-64 Album art
- **Refs:** `in_mp3/AlbumArt.cpp` (282 lines), `Src/albumart/*`, `out_ds`/skin paths for display; `FileInfo.cpp:1177-1326` (loader and embedder).
- **Behaviour:** extract embedded art (ID3v2 APIC, FLAC picture, MP4 covr) or find folder images (`cover.jpg`, `folder.jpg`, …) with a search order, cache, and hand to the UI as ARGB32.
- **Deps/edge:** art extraction must not block playback (it runs on a worker); huge embedded images are downscaled before upload.
- **MacAMP:** the classic skin has **no** album-art region (fidelity gate would flag one as invented) → `REJECT` for Track A. It becomes relevant only if Track B's concept includes art. Note it as a Track B option, not a core-audio feature.
- **Verdict:** `REJECT` (Track A), `DEFER` (Track B).

#### CORE-65 Lyrics (LRC) and Lyrics3
- **Refs:** `in_mp3/Lyrics3.cpp`; `sound/files/tags.blood:139-166` (`parse_lrc`) already exists in MacAMP.
- **Behaviour:** Winamp reads Lyrics3v2 from the file tail and can display synced LRC in the (removed) lyrics window / modern skin.
- **Deps/edge:** Lyrics3 offsets are relative to the tag start, not the file.
- **MacAMP:** `REJECT` for core audio (no lyric panel in the classic skin; `parse_lrc` exists for a future panel).
- **Verdict:** `REJECT` (feature), keep `parse_lrc` unused.

#### CORE-66 Stream metadata (ICY titles)
- **Refs:** `in_mp3/giofile.cpp:569` (`Icy-MetaData:1` request header), `1042-1086` (`processMetaData`: `StreamTitle='…';` parse), `2361-2400` (`GetStreamInfo`: bytes read, server name, content type), `in_mp3/main.cpp:14-15` (`lastfn_status`, `streamInfoLock`).
- **Behaviour:** interleaved metadata blocks every `icy-metaint` bytes; the title replaces the display name mid-track and is pushed through `IPC_UPDTITLE`.
- **Deps/edge:** metadata length byte counts 16-byte blocks; a zero byte means "no change"; titles are usually Latin-1 but sometimes UTF-8 (heuristic by validity).
- **MacAMP:** `DEFER` (no HTTP playback yet; see CORE-67). When streaming lands, `Told.Track{uri,title}` (BRIEF protocol) is the right carrier.
- **Verdict:** `DEFER`.

### 2.8 Streaming (HTTP/ICY)

#### CORE-67 HTTP playback client
- **Refs:** `in_mp3/giofile.cpp:323-447` (`parse_url`), `448-590` (`doConnect`: headers, `Icy-MetaData:1`, proxy support `config_http_proxynonport80`), `591-1013` (`Open`: local file vs stream branch, buffer sizing), `1136-1200` (`Peek`/`Read` through the ring), `1156-1600` (`Read` loop with reconnect), `1601-1730` (response header parse: `Content-Length`, `icy-metaint`, `icy-name`, `content-type`), `2246-2262` (`IsEof`, `GetContentLength`); `in_mp3/main.cpp:28` (`config_http_buffersize=64` KB, `prebuffer=40` %, `prebuffer_underrun=10` %).
- **Behaviour:** a small HTTP/1.0-ish client with a ring buffer (default 64 KB), 40 % prebuffer to start, 10 % underrun threshold, chunked transfer decoding, redirect following, optional proxy, and automatic reconnect with a byte offset when the server allows it.
- **Deps/edge:** servers often lie about `Content-Length`; the code treats "length > 0" as "seekable" (`IsSeekable`, `:2356-2359`) which is a heuristic, not a guarantee. Chunked bodies must not be counted as audio bytes.
- **MacAMP:** `DEFER` (Phase 4). Design note for Blood: this is a job for `std.net` if it exists, otherwise a thin `NSURLSession` FFI in `sound/mac/http.c` with the *same* separation: bytes in → ring → decoder. Do not put HTTP inside the decoder.
- **Verdict:** `DEFER`.

#### CORE-68 Stream prebuffer percentage and status text
- **Refs:** `in_mp3/DecodeThread.cpp:196-206` (`CalcPreBuffer`: `prebuffer = buffer_setting*bitrate/128`, capped at 100), `440-501` (`PreBuffer`: percent available → status string `IDS_BUFFER_X`, synthetic analyser data while buffering, `g_bufferstat`).
- **Behaviour:** while buffering, the display shows "buffering N%" and the spectrum shows a fake ramp so the UI is not dead.
- **Deps/edge:** the fake spectrum is generated from the buffer percentage (`:469-497`), including a windowshade variant — a UI detail worth copying for feel.
- **MacAMP:** `DEFER` (needs streaming). When implemented: `Told.Buffering{percent}` (new variant) and the same fake-ramp trick in `app/spectrum.blood`.
- **Verdict:** `DEFER`.

#### CORE-69 Seeking in a stream
- **Refs:** `giofile.cpp:2316-2354`; `in_mp3/main.cpp:229-238`; `DecodeThread.cpp:503-527`.
- **Behaviour:** drop the connection, reconnect with an offset (no `Range:` header — the offset is passed to `doConnect(str, start_offset)`), then resync the decoder to the next frame boundary.
- **Deps/edge:** servers that ignore the offset make the seek silently restart from 0; the code sets `m_is_stream_seek`/`m_seek_reset` so the position readout re-bases (`DecodeThread.cpp:753-754`).
- **MacAMP:** `DEFER` with CORE-67; when done, prefer `Range:` (more reliable) over the offset hack.
- **Verdict:** `DEFER`.

#### CORE-70 Stream bitrate/VBR handling
- **Refs:** `in_mp3/DecodeThread.cpp:365-406` (running average bitrate `g_br_add/g_br_div`, `SetInfo` with `synched` flag), `648-698` (`br = decoder->GetCurrentBitrate()`, length from `m_vbr_ms` or size/bitrate), `776-779` (position cache).
- **Behaviour:** bitrate is a rolling average for VBR streams so the readout does not flicker; length is filled in late for streams when headers arrive.
- **Deps/edge:** `SetInfo(..., synched=1)` suppresses the "syncing" indicator; `synched=0` shows it — a UI state MacAMP has no equivalent for.
- **MacAMP:** `Told.Position{kbps}` exists; use `File.bit_rate()` for local files. Streaming: `DEFER`.
- **Verdict:** `PORT` (local), `DEFER` (stream).

#### CORE-71 Reconnect and error recovery on streams
- **Refs:** `giofile.cpp:1156-1400` (read loop, `WSAECONNRESET` handling), `1400-1600` (fill buffer, re-open on failure), `DecodeThread.cpp:580-595` (sync failure → `Sleep(200)`, status text, `WM_WA_MPEG_EOF`).
- **Behaviour:** a stream that drops retries before giving up; the display says "stream temporarily interrupted"; after a permanent failure the track is skipped.
- **MacAMP:** `DEFER`.
- **Verdict:** `DEFER`.

### 2.9 ReplayGain

#### CORE-72 ReplayGain read, mode and fallback
- **Refs:** `in_mp3/giofile.cpp:224-307` (`GetRG`, `GetGain`), `in_flac/DecodeThread.cpp:349-433`, `in_vorbis/decoder.cpp:47-120`; config `WinampAttributes.cpp:35` (`config_replaygain_mode` default `RG_MODE_GAIN_NOCLIP`), `PlaybackConfigGroup.cpp:24-35` (`replaygain`, `_mode`, `_source`, `_preferred_only`, `non_replaygain`, `_preamp`); application `In.cpp:1130-1144` (`NonReplayGainAdjust`, `ReplayGainPreamp`), `1175`.
- **Behaviour:** four modes — 0 apply gain, 1 apply gain but clamp to `1/peak` (default), 2 normalize to peak, 3 only prevent clipping. Source selection track-first or album-first with optional "preferred only" (no fallback). Missing RG tags fall back to a fixed `non_replaygain` gain (default −6 dB) — unless the input plugin says it handled RG itself. A separate `replaygain_preamp` is applied on top.
- **Deps/edge:** all three decoders (MP3/FLAC/Vorbis) implement the *same* four-mode switch with the same `1/peak` clamp — that duplication is the specification. Peak of 0 or missing → treat as 1.0. Parsing must accept a leading `+` and use the C locale (`_wtof_l` with `Get_C_NumericLocale`).
- **MacAMP:** no RG today. `PORT` in Phase 3: extend `sound.files.Tags` with `rg_track_gain/rg_track_peak/rg_album_gain/rg_album_peak` (read from Vorbis comments/ID3 TXXX via AudioToolbox where possible), add `fn replaygain(curve_mode, source, preferred_only, non_rg_db) -> f64` as pure Blood, apply before `Eq.process` (CORE-58), clamp per mode 1/2/3. Tests: all four modes × {tags present, absent, peak>1, peak<1}.
- **Verdict:** `PORT` (Phase 3).

#### CORE-73 ReplayGain interaction with EQ and volume
- **Refs:** `In.cpp:1175` (one multiply combining preamp × non-RG × RG-preamp); `In.cpp:1183-1218` (RG-only path when EQ is off); `benskiQ.cpp:207,219,225`.
- **Behaviour:** RG never changes the sample count; it is a gain folded into the float conversion. When only RG is active, the EQ stage is skipped but the buffer conversion still happens.
- **Deps/edge:** RG is applied even when the user set volume to 0 (volume is downstream), which is correct: un-muting restores the same relative level.
- **MacAMP:** fold into the same single multiply as the preamp in the worker; do not introduce a second pass.
- **Verdict:** `PORT` (Phase 3).

### 2.10 Playlists and library input

#### CORE-74 M3U/M3U8 loading
- **Refs:** `Src/playlist/M3ULoader.cpp:13` (`_utf8` flag), `163` (extension-based UTF-8 assumption for `.m3u8`), `193-195` (BOM detection), `207-209` (`#EXTM3U`, `#EXTINF` directives), `241` (UTF-8 BOM inside body), `311` (`#EXTINF:` parse).
- **Behaviour:** reads `#EXTM3U`, `#EXTINF:<seconds>,<title>` then the following line as the path; relative paths resolve against the playlist's folder; CRLF and LF both accepted; UTF-8 by BOM, by `.m3u8` extension, or by validity.
- **Deps/edge:** blank lines and `#` comments other than the known directives are skipped, not treated as paths; a URL line keeps its scheme.
- **MacAMP:** BRIEF requires M3U/PLS with `#EXTINF`, relative paths, UTF-8, CRLF in Phase 1, and `app/on.blood` already routes `.m3u/.m3u8/.pls` to a parser (`supported_path`). `PORT` the loader rules explicitly (BOM, `.m3u8` UTF-8, relative resolution, skip unknown `#`), plus the `#EXTINF` title as a *fallback* when tags are missing.
- **Verdict:** `PORT` (Phase 1).

#### CORE-75 PLS loading and saving
- **Refs:** `Src/playlist/PLSLoader.cpp:95` (`NumberOfEntries` via `GetPrivateProfileIntA`), and the writer `Src/playlist/PLSWriter.cpp`; legacy app-side `Src/Winamp/Pls.cpp:60-110` (`loadpls`), `:16-58` (`saveplsfn`, writes `NumberOfEntries=` at `:51`); `M3u.cpp:17-63` (`savem3ufn` with `#EXTINF` at `:57-62`).
- **Behaviour:** INI-style `[playlist]`, `FileN`/`TitleN`/`LengthN` triples, 1-based; unknown keys ignored; `NumberOfEntries` is a hint, not a bound.
- **Deps/edge:** the Windows implementation is case-insensitive INI; on macOS that must be explicit. Saving writes CRLF and a trailing newline.
- **MacAMP:** `PORT` read (Phase 1, required by BRIEF); `PORT` write (Phase 2, playlist save-as).
- **Verdict:** `PORT`.

#### CORE-76 B4S / WPL / ASX playlists
- **Refs:** `Src/playlist/B4SLoader.cpp` (252 lines), `B4SWriter.cpp`; `Src/Winamp/b4s.cpp`, `wpl.cpp`, `asx.cpp`.
- **Behaviour:** XML playlists (`<WinampXML>` B4S, WPL, ASX) with per-entry title/length attributes.
- **Deps/edge:** namespace/encoding variations; ASX may nest `REF` elements in `ENTRY`.
- **MacAMP:** `DEFER` (nobody hand-writes these for a Mac player; the import path is M3U/PLS).
- **Verdict:** `DEFER`.

#### CORE-77 Playlist model semantics
- **Refs:** `Src/playlist/Playlist.cpp:15-228` (`OnFile`, `Insert`, `Reverse`, `Swap`, `Randomize`, `SortByTitle/Filename/Directory`, `Move`), `Src/Winamp/PlayList.cpp:143-250` (`pl_entry` with `curitems`/`curindex`/`repeatCount`), `1899-1960` (sort comparators using `FileCompareLogical`).
- **Behaviour:** ordering operations, logical (locale-aware, case-insensitive) sorting by title/filename/directory, randomize, and the multi-item entry concept.
- **Deps/edge:** sorting must be *stable* in feel — Winamp uses a natural/logical compare so "track2" < "track10".
- **MacAMP:** `app/playlist.blood` has add/remove/next/prev/select. `PORT` "natural" compare for the playlist's sort and for the marquee's "N." index consistency; `DEFER` directory sort and reverse.
- **Verdict:** `PORT` (natural sort), `DEFER` (rest).

#### CORE-78 iTunes XML plist and NDE media database
- **Refs:** `Src/plist/loader.h:1-30` (`plistLoader` XML callbacks), `types.h:11-25` (plist type enum), `types.cpp`; `Src/nde/*` (`Database.cpp`, `Table.h`, `Index.cpp`, `Query.h`, `Scanner.h`, `Vfs.h`, plus `osx/` project files).
- **Behaviour:** reads Apple plist XML into a typed tree (used for iTunes library import); NDE is Nullsoft's own embedded database used by the media library for indexed metadata queries.
- **Deps/edge:** plist dates are seconds since 2001-01-01 UTC; `<data>` is base64; NDE is a custom B-tree with its own file format.
- **MacAMP:** `REJECT` NDE (replacing it with the filesystem + a memo table is strictly better for a player with no library UI). `DEFER` iTunes XML import (only useful for "import my library", which MacAMP does not have).
- **Verdict:** `REJECT` (NDE), `DEFER` (plist import).

### 2.11 Transcoding and encoding

#### CORE-79 Decode-any-input-to-PCM service
- **Refs:** `Src/Winamp/DecodeFile.cpp:17-29` (`RequiresResampling`: channels, bits, rate), `31-48` (`SetResamplingParameters`: treat 0 as "same as input", honour max-channels/max-rate flags), `50-90` (`OpenAudio`), `135-187` (`MakeReader`: prefer an input plugin's `winampGetExtendedRead_open*` exports, else fall back to driving the plugin through a null output — `OutputPluginAudioStream.cpp:34-…`), `189-194` (`CloseAudio`).
- **Behaviour:** a uniform "give me PCM at (channels,bits,rate)" facade over every input plugin, with transparent resampling and a non-realtime variant.
- **Deps/edge:** two very different back-ends behind one interface (native extended-read vs output-plugin capture); the latter has real latency and must be drained, which is why there is a separate background variant (`OpenAudioBackground`, `:92-133`).
- **MacAMP:** `DEFER` (no transcoding). The *pattern* matters: keep decoding behind one function so a future converter can reuse it. `sound.File` already is that function.
- **Verdict:** `DEFER`.

#### CORE-80 Encoder plugin contract and implementations
- **Refs:** `Src/nsv/enc_if.h:29-34` (`AudioCoder::Encode(framepos, in, in_avail, *in_used, out, out_avail) -> bytes`), `:39-40` (commented-out factory signature); `Plugins/Encoder/enc_lame/MP3Coder.h:1-50` (Blade/LAME wrapper, `configtype` with bitrate/VBR method/quality/stereo mode), `enc_lame/MP3Coder.cpp:149-193` (`BE_CONFIG` fill: bitrate, max bitrate, VBR enable, VBR quality, ABR); `enc_wav/WAVEncoder.cpp` + `ACMEncoder.cpp` (ACM-based WAV/other); `enc_flac/AudioCoderFlac.cpp`; `enc_vorbis/main.cpp`; `enc_fhgaac/FhGAACEncoder.cpp` + `MP4Writer.cpp` + `ADTSAACEncoder.cpp`; `enc_wma/AudioCoderWMA.cpp`.
- **Behaviour:** uniform streaming encoder interface; each plugin exposes a factory that takes `(nch,srate,bps,srcFormat,*dstFormat, inifile)` and returns an `AudioCoder`. VBR/CBR/ABR and quality are per-encoder config written into the destination's extradata (MP4 `esds`, Ogg headers, WAV fmt).
- **Deps/edge:** `Encode` may accept fewer input bytes than offered (`in_used`), so callers must loop; `framepos` exists so encoders can align to their frame size; MP4 needs a separate muxer (`MP4Writer.cpp`).
- **MacAMP:** `REJECT` as plugins. `DEFER` a future "export to AAC/ALAC" using `AVAssetWriter` behind one Blood interface shaped like this one (framepos + in_used), because that shape is proven.
- **Verdict:** `REJECT` (plugins), `DEFER` (export feature).

#### CORE-81 Convert dialog and encoder discovery
- **Refs:** `Src/Winamp/convert.cpp:21-121` (`getEncoderFromFolder`: scans `enc_*.dll`, then `nsv_coder_*.dll`), `123-155` (`getEncoder`), `156-256` (`convertThread`: PCM pass-through for WAV, else encoder), `381-469` (`convert_file`), `470-…` (`convert_fileW`); `Src/Winamp/WavEncoder.cpp`.
- **Behaviour:** format enumeration, per-format config, progress, and a worker thread that reads through `DecodeFile` and writes through the chosen encoder.
- **Deps/edge:** WAV destination bypasses encoders entirely (`destformat == 'PCM '`).
- **MacAMP:** `REJECT` (no convert UI planned).
- **Verdict:** `REJECT`.

### 2.12 Analysis data (feeds the built-in analyser)

#### CORE-82 Spectrum/oscilloscope data buffer (SA)
- **Refs:** `Src/Winamp/SA.cpp:13` (`unsigned char data[2*75]` per frame), `23-51` (`sa_init(numframes)`), `53-89` (`sa_add`: stores 75 spectrum bytes and/or 75 waveform bytes per timestamped frame, zero-filling the unused half), `91-170` (`sa_get`: nearest-frame lookup for a requested timestamp, plus a **synthetic demo pattern** when no data — `memset` + one moving pixel + a sine — at `:134-141`), `166-180` (`export_sa_get`), `204-290` (`sa_addpcmdata` path: PCM → FFT → bands), `295` (mode doc: `-1` shutdown, `1` spectrum, `2` oscilloscope).
- **Behaviour:** a ring of timestamped frames (default depth derived from `maxlatency*4*srate/450000` frames, `In.cpp:991-999`), 75 bands wide, 8-bit signed values; the UI asks for the frame matching the *audible* time, which is how the analyser stays in sync with the sound.
- **Deps/edge:** if the requested timestamp is missing, the nearest frame is used rather than blanking; when playback has no data the demo pattern runs (this is why Winamp's analyser is never dead).
- **MacAMP:** `Told.Levels{[f64;20]}` and `Told.Wave{[f64;78]}` already exist and `app/spectrum.blood` renders them. `PORT` two things: (a) **75 → 20 band aggregation** done in the worker with a log-spaced bin mapping (currently the UI gets 20 and maps them itself); (b) the nearest-frame/timestamp matching, so on a seek the analyser jumps instead of sliding. `REJECT` the demo pattern (MacAMP should show a flat line when idle, per the reference screenshots).
- **Verdict:** `PORT` (aggregation + timestamp matching).

#### CORE-83 FFT
- **Refs:** `Src/Winamp/FFT.cpp:18-28` (`fft_init` → `nsutil_fft_Create_F32R(&fft9, 9, nsutil_fft_fast)`; `fft_9` → `nsutil_fft_Forward_F32R_IP`); `Src/nsutil/fft.h`.
- **Behaviour:** 2^9 = 512-point real-input in-place FFT, forward, fast plan; 256 usable bins for a 44.1 kHz frame (≈86 Hz resolution).
- **Deps/edge:** windowing is applied by the caller (`sa_addpcmdata`), not by the FFT; the plan is created once and reused.
- **MacAMP:** the worker must compute bands itself. `PORT` a 512-point real FFT in Blood (radix-2, precomputed twiddles) with a Hann window, then aggregate to 20 log-spaced bands with the same dB mapping as the current `Levels`. Cost: ~512·9 butterflies per 512 frames ≈ trivial.
- **Verdict:** `PORT` (Phase 3, with visuals).

#### CORE-84 VU / peak meters
- **Refs:** `Src/Winamp/vu.cpp` (`vu_init(nf,srate)`, `vu_add`), called from `In.cpp:998` (`vu_init(nf, srate)` inside `vissa_init`); `draw_sa.cpp` peak-dot logic `:150-160` (peak colour index 23, `t_bx`/`t_vx` decay).
- **Behaviour:** per-channel RMS/peak with a decay, used by skins that have VU regions; the peak dot falls at a rate set by `config_sa_peak_falloff`.
- **Deps/edge:** peak decay is frame-rate dependent (`pfo = {1.05,1.1,1.2,1.4,1.6}` multipliers, `draw_sa.cpp:22-23`), so a different frame rate changes the look.
- **MacAMP:** the classic skin has no VU region → `REJECT` for Track A; the peak-dot behaviour belongs to the spectrum region (GD-SPEC).
- **Verdict:** `REJECT` (VU), `PORT` (peak-dot in spectrum).

### 2.13 CD audio (kept for completeness; see CORE-17)

#### CORE-85 Digital audio extraction
- **Refs:** `in_cdda/DAEPlay.cpp` (422 lines), `WindacPlay.cpp` (320), `VeritasPlay.cpp` (635), `AUDIO.Cpp`, `grabwnd.cpp`, `workorder.cpp`.
- **Behaviour:** three DAE back-ends with jitter correction, read-speed control, and a grab window showing progress; falls back to MCI analogue playback.
- **MacAMP:** `DEFER` with CORE-17; macOS equivalent is `DiscRecording`/`IOKit` raw reads.
- **Verdict:** `DEFER`.

#### CORE-86 CD-TEXT and CDDB/freedb lookup
- **Refs:** `in_cdda/CDText.cpp` (264), `CDDB.Cpp`, `cddbui.cpp` (996), `discid.cpp` (167, disc ID from TOC), `cddbevnt.cpp`, `nde_cd.cpp` (caches into NDE).
- **Behaviour:** reads CD-TEXT from the disc, computes the freedb disc ID from the TOC, queries a CDDB server, caches results, and offers a UI to submit/edit.
- **MacAMP:** `DEFER`; freedb is dead and the modern replacement (MusicBrainz) needs a network stack MacAMP does not have.
- **Verdict:** `DEFER`.

#### CORE-87 CD track naming scheme
- **Refs:** `in_cdda/Main.cpp:85-123` (`ParseName`, `cda://<device>,<track>`), `74-84` (`isourfile`).
- **Behaviour:** `cda://D,3` addressing so CD tracks can live in playlists like files.
- **MacAMP:** `DEFER` with CORE-17; if implemented, use a URL-shaped pseudo-path so playlists keep working.
- **Verdict:** `DEFER`.

---

## 3. The MacAMP port, cross-cutting

### 3.1 Module map after the port

| New / changed | Kind | Purpose | Comes from |
|---|---|---|---|
| `sound/eq/eq.blood` | edit | separate boost/cut Q, 0.93 trim limiter, Nyquist band cap, `set_layout` | CORE-50,53,54,57 |
| `sound/eq/bands.blood` | new | `WINAMP_BANDS`, `ISO_BANDS`, label strings from one source | CORE-51 |
| `sound/eq/presets.blood` | edit | add `from_eqf` / `to_eqf` record encoding | CORE-56 |
| `sound/files/tags.blood` | edit | ReplayGain fields, field-priority policy | CORE-59,72 |
| `sound/files/files.blood` | edit | `reset_feed()` after seek, `native_rate()` clarity | CORE-06,37 |
| `sound/speaker/speaker.blood` | edit | keep-open-across-tracks, `latency_ms()`, per-channel gain | CORE-32,34,36 |
| `sound/mac/speaker.c` | edit | expose buffer depth in ms; stereo gain ramp | CORE-32,36 |
| `app/transport.blood` | new | the chain: RG → preamp → EQ → DSP slot → write; prebuffer gate; tail trim | CORE-33,34,41,58,72 |
| `app/titlefmt.blood` | new | ATF subset + `N. Title (m:ss)` wrapper | CORE-61 |
| `app/tagcache.blood` | new | path+mtime → Tags memo | CORE-62 |
| `app/formats.blood` | new | extension/scheme → format gate, picker list | CORE-02,22 |
| `app/shuffle.blood` | new | permutation bag + morph window | CORE-10 |
| `app/eqfile.blood` | new | EQF read/write with a real signature check | CORE-56 |
| `app/playlist.blood` | edit | natural sort, `#EXTINF` fallback titles | CORE-74,77 |
| `app/spectrum.blood` | edit | consume 20 aggregated bands, timestamp match | CORE-82,83 |
| `plugins/registry.blood` + `plugins/dsp/` | new | the single DSP slot, compiled-in | CORE-45 |

### 3.2 Protocol deltas (`app/state.blood`)

Keep `Order` at ≤64 capacity; these are additive variants, no existing variant changes shape:

```
Order  += Seek{ms: u64}            // already implied; make it explicit
       += Pan{p: f64}              // -1..1, constant power
       += ReplayGain{mode: u8, source: u8, preferred_only: bool, fallback_db: f64}
       += EqLayout{winamp: bool}
       += StopAfterCurrent{on: bool}

Told   += State{playing: bool, paused: bool}     // replaces bare State{playing}
       += Buffering{percent: u8}                 // streams + first-fill gate
       += Latency{ms: u64}                       // once per open, for analyser sync
       += Error{msg: str, kind: ErrKind}          // Missing|NotSound|Damaged|NoDevice
```

`Told.Position{ms,rate,kbps}` keeps its shape but gains two invariants: `rate` is the **source** rate (`File.rate()`), and `ms` is always *audible* time (`heard`-based, CORE-42), never write position.

### 3.3 Worker loop (shape, not code)

```
loop {
  match orders.try_recv() {
    Load{path}  => { gate_off(); open_file(); open_speaker_if_needed(); prefill(); }
    Seek{ms}    => { file.seek(frame_at(ms)); feed.reset(); speaker.flush(); origin = ms; }
    Pause{on}   => { speaker.pause(on); emit State{paused:on} }
    Volume{v}   => speaker.volume(v)
    Eq…         => eq.set_*
    _           => {}
  }
  if playing && !paused && speaker.can_write() {
     n = file.read(buf)                 // 44.1k stereo f32
     if n == 0 { tail_trim(); speaker.finish(); emit Ended; continue }
     apply_gain(buf, rg * preamp)       // one multiply, CORE-58/73
     eq.process(buf)                    // bypass when flat, CORE-49
     dsp_slot.run(buf)                  // no-op until Phase 4
     trim_tail_tracking(buf)            // record last non-silent frame, CORE-41
     speaker.write(buf)
  }
  bands = fft_bands(buf)                // 512-pt, 20 log bands, CORE-82/83
  emit Levels/Wave/Position every ~33 ms
}
```

### 3.4 Phases and acceptance tests

| Phase | Contents | Done when |
|---|---|---|
| **P1** (exists + fixes) | CORE-01…11 core, 33 gate, 42 clock, 74 M3U/PLS read, seek feed reset, drain-before-`Ended`, `paused` bit | A 10-track playlist plays gapless-ish start to end with no position jumps after seek; M3U with CRLF+BOM+relative paths loads with `#EXTINF` titles. |
| **P2** (fidelity) | CORE-34 device reuse + tail trim, 36 volume law + pan, 35 fade-pause, 49…57 EQ work, 53 limiter, 61 title format, 62 tag cache, 77 natural sort | EQ magnitude response at ±6 dB matches Winamp within 0.3 dB at 1 kHz; slider mid = 0 dB; pause fades; LCD shows `N. Artist - Title (m:ss)` scrolling at 5 px/s. |
| **P3** (analysis + RG) | CORE-72/73 RG, 82/83 FFT aggregation, 56 EQF presets/autoload | Same file at RG mode 0 vs 1 differs exactly by `min(gain, 1/peak)`; spectrum jumps on seek; an imported Winamp preset library applies byte-identically. |
| **P4** (DSP + streaming) | CORE-45 slot, 67/68/69/70 HTTP+ICY | A DSP plugin in `plugins/dsp/` receives post-EQ samples; an MP3 stream plays with title updates and a buffering readout. |
| **P5** (optional) | 39 disk writer, 79/80 export, 17/85 CD-DA | Only if James asks. |

---

## 4. Graphic design specifications

Principles: the skin is the source of truth (`BRIEF.md` fidelity gate). Every number below is a *measured* constant from the Winamp drawing code, not a design suggestion. MacAMP scales ×4, so divide each Winamp pixel by 4 when laying out on a 275×116 canvas — i.e. a 9×13 digit becomes 36×52 device px in the 1100×464 window.

### GD-TIME — the two time readouts
Source: `draw_main.cpp:195-309`; caller `main_timer.cpp:59-116`; blink `main_timer.cpp:66-77`.
- **Main window** (y = 26, height 13, 9 px advance): cells at x = **36** (hundreds-of-minutes digit *or* the minus sign when time-left), **48** (min tens), **60** (min ones), **78** (sec tens), **90** (sec ones); the colon occupies the 12-px gap between x=60 and x=78 as a 3-px glyph at x≈71, drawn only when the seconds field changes (the "blink" is the colon, at 1 Hz, and only while paused).
- **Windowshade** (y = 4, height 6, 5 px advance): cells at **126** (hundreds/minus), **130**, **135**, **143**, **152**; the colon is a 1-px dot row.
- **Time-left mode** (`config_timeleftmode`, only for seekable sources): value is `length − position`; minutes printed unsigned, seconds prefixed with `-` so the glyph cell itself carries the sign; when the source has no length, the field falls back to elapsed 0:00 rather than showing nonsense (`draw_time:199-214`).
- **Hundreds of minutes**: a 3-digit minutes value shifts into the extra cell at x=36, so a 100-minute file reads `100:00` without truncation. MacAMP must not clip at 99:59.
- **Formatting rule:** `%d:%02d` — minutes never zero-padded, seconds always two digits.
- **MacAMP plan:** `app/panels.blood` draws digits from the skin sheet with the five anchors above; time-left is a per-frame flag, not a separate widget; blinking colon only while paused. `PORT` (P2).

### GD-MARQUEE — the scrolling song title
Source: `draw_main.cpp:487-575`; scroll tick `Ui.cpp:1150-1162`; drag `Ui.cpp:1175-1181`.
- **Text area:** x = 112…258, width **146 px**, bitmap font **5 px per char**, row at y = 23 (`12+11`), 6 px tall.
- **Composition:** with a known length and `config_dotitlenum`: `"%d. %s (%d:%02d)"` (playlist position, title, minutes, seconds); with length but no numbering: `"%s (%d:%02d)"`; unknown length (stream): bare title; when nothing plays: `"Winamp 5.8"`-style app name + version.
- **Scrolling:** if the composed text exceeds 146 px, it becomes `text + "  ***  " + text` and scrolls left at **5 px per tick**, wrapping modulo `(len + spacer)`, drawn as char-index `position/5` with sub-pixel `position%5` — i.e. one 5-px glyph step per tick, not a smooth sub-pixel slide.
- **Hold:** a 1-tick hold when the track changes (`hold = 1`), 5 ticks for a stream (`songlen == -2`); plus a 10-tick "time to start" counter before scrolling begins (`ui_songposition_tts`), and **manual drag-scroll** by dragging inside the text area (`position -= dx`).
- **MacAMP plan:** identical composition string and 146-px clip; 5 px/tick at the UI's 10 Hz tick = 50 px/s effective, hold 1 tick; drag-to-scroll. `PORT` (P2). Note MacAMP must compute the string in `app/titlefmt.blood` so the playlist row and the LCD show the same text.

### GD-BITRATE / GD-MIXRATE — the technical readout
Source: `draw_bitmixrate`, `draw_main.cpp:380-430`; mono/stereo `draw_monostereo`, `draw_main.cpp:473-500`; caller `main_timer.cpp:80-81,106-107`.
- **Bitrate:** three glyph cells at x = **111**, **116**, **121**, y = 43, 5×6 font. Two-digit values print two digit glyphs plus a unit glyph; three-digit values use the first cell for the leading digit. Absent bitrate (stream not synced) leaves the cells blank — it is not shown as `0`.
- **Mix rate:** two cells at x = **156**, **161**, same row, showing the sample rate in kHz.
- **Mono/stereo indicator:** a single glyph right of the rate cell (`draw_monostereo`), stereo lit only when `nch >= 2`; it is *cleared* on stop (`ClassicSkin_OnStop`).
- **MacAMP plan:** draw from `Told.Position{kbps, rate}`; rate = source rate via `File.rate()` (CORE-37); blank, not zero, when unknown. `PORT` (P1/P2).

### GD-POSBAR — the seek bar
Source: `draw_positionbar`, `draw_main.cpp:431-471`; drag handling `Ui.cpp` pos-bar section.
- **Main window:** 248×10 at (16, 72); thumb 29×10; position 0…256 maps to 0…219 px of travel.
- **Windowshade:** 17×7 at (226, 4); thumb 3 px wide; 13 discrete positions.
- **Behaviour:** clicking jumps to the clicked position; dragging tracks continuously; the thumb does *not* animate between frames — it steps.
- **MacAMP plan:** same geometry, `position/256` from audible time (CORE-42), click-to-jump plus drag. `PORT` (P1 for click, P2 for drag polish).

### GD-VOLPAN — volume and pan sliders
Source: `draw_volumebar`/`draw_panbar` in `draw_main.cpp:577-700`; keyboard steps `main_command.cpp:728-734`; law `VolCtrl.cpp:26-84`.
- **Volume:** strip at left **107**, top **57**, 13 px tall (width `VOLBAR_WIDTH`, 68 in the classic sheet), drawn as **28 sprite frames of 15 px**; frame index `n = (volume*27)/255` selects the strip row; the **14×11** knob is blitted at `x = (volume*51)/255` (clamped to `VOLBAR_LENGTH`) and `y = top+1` (`draw_main.cpp:659-678`). Volume is 0…255 with default **200** (≈78 %, not unity) — this is why Winamp sounds quieter than a unity-default player.
- **Pan:** strip at left **177**, top **57**, `PANBAR_WIDTH` 38, 13 px tall; frame `n = (|pan|*27)/127`; the same **14×11** knob is blitted at `x = ((pan*12)/127)+12`, i.e. travel 0…24 centred on 12 (`draw_main.cpp:577-599`); centre is a detent (release returns to 0 within 3 units).
- **Law:** the *audio* gain uses the log curve (CORE-36), so the visual position is linear in slider units but not in dB. Any MacAMP slider must keep that split: pixel position linear, gain via `20*log10` (or the `v^0.25` mode-2 curve).
- **MacAMP plan:** same strip/frame maths; default 200/255; keyboard ±4 (Winamp) vs MacAMP's 5 % — keep 5 % per BRIEF, note the difference. `PORT` (P1 for volume, P2 for pan).

### GD-SPEC — spectrum analyser and oscilloscope
Source: `draw_sa.cpp:16-190`; data `SA.cpp:53-89`; falloff table `draw_sa.cpp:20-24`.
- **Bars:** 75 bars across the analyser region, each 1 px wide with 1-px gap in the classic layout; each bar is drawn from **16 levels** (16 px tall max), colour index `t − y` where `t = 17` by default, i.e. **bright at the top, dim at the bottom** — the gradient is a function of height, not of amplitude.
- **Smoothing:** values are averaged in groups of 4 (`(v & ~3) + …`) before drawing, so the 75 displayed bars come from ~300 FFT bins.
- **Falloff:** per-bar decay from two 5-entry tables indexed by `config_safalloff`: a pixel step `fo[5] = {3,6,12,16,32}` and a peak multiplier `pfo[5] = {1.05,1.1,1.2,1.4,1.6}` (`draw_sa.cpp:22-23`), applied once per frame; the peak dot decays separately via `config_sa_peak_falloff` and is drawn in **colour 23**.
- **Peak dot:** a 1-px dot that holds at the highest recent value and falls at the peak-falloff rate; it is the only element that carries a "history" across frames.
- **Oscilloscope mode:** 75 points, 1 px per point, colour index by amplitude, no falloff.
- **Idle behaviour:** Winamp draws a synthetic demo pattern when there is no data (`SA.cpp:134-141`). MacAMP must **not** — idle is a flat line per the reference screenshots.
- **MacAMP plan:** 20 bands today (`Told.Levels`), so the port is: worker computes 20 log-spaced values from a 512-pt FFT (CORE-83), UI upsamples to 75 bars by linear interpolation, applies the same 5-table falloff and the peak dot. `PORT` (P3).

### GD-EQ1 — the EQ panel geometry
Source: sliders `draw_eq_slid`, `draw_eq.cpp:166-185`; presets button `draw_eq.cpp:131-165`; response curve `draw_eq_graphthingy`, `draw_eq.cpp:196-245`; interaction `Equi.cpp:196-260`.
- **Sliders:** 10 band sliders + 1 preamp slider. Preamp column at x = **21**; bands at x = **78 + 18·i** (78, 96, 114, … 240). Each slider is **14 px wide**, track **63 px tall** starting at the panel's y = 38, drawn as **28 sprite frames of 15 px** (`n = 27 − (value*28)/64`); the thumb is **11×11** at `y = top + 63 − 12 − ((63 − value)·(63 − 11))/64`.
- **Value space:** 0…63 with **31 = 0 dB**; snap to 31 when within ±1 unless Shift is held (`Equi.cpp:227`).
- **Response curve:** box at (86, 17), **113×19**; a 12-key spline (`keys[1..10]` = the band values scaled to 19 px, `keys[0]`/`keys[11]` clamped to the end bands) sampled across **109 columns** with the preamp drawn as a 1-px horizontal line at `top−1+h−(preamp·19/64)`. The curve is a *sketch*, not a computed frequency response, and must be drawn as such — it is what users recognise.
- **Buttons:** ON/AUTO at (14, 18) — 25 px and 33 px wide, 12 px tall; PRESETS at (217, 18), **44×12**.
- **Labels:** the 10 frequency labels come from the same table as the DSP (CORE-51), formatted `70Hz … 16kHz`.
- **MacAMP plan:** identical columns/frames; the labels must be generated from `sound/eq/bands.blood` so switching layout relabels correctly. `PORT` (P2).

### GD-EQ2 — slider interaction and readout
Source: `Equi.cpp:196-260`.
- **Drag:** value = clamp of `((mouse_y − grab_offset − track_top) · 64 / 52)`; dragging is absolute-to-thumb, not relative, so the thumb does not jump on grab.
- **Tooltip:** while dragging, the band's frequency and value are shown as `+3.0 dB` style text; values inside ±0.32 dB display as `0.0 dB` and the value snaps to 31.
- **Keyboard:** arrow keys move one value unit (±0.375 dB near centre), Shift+arrow moves 5.66 units — a coarse step for fast sweeps.
- **MacAMP plan:** same mapping; MacAMP already has a dB tooltip and glide, so this is a mapping change in `app/panels.blood`, not new UI. `PORT` (P2).

### GD-EQ3 — preset list and library behaviour
Source: `Eq.cpp:1004-1030` (`addEQtolistbox`), `Equi.cpp` preset button/menu, `draw_eq.cpp` list box drawing.
- **List contents:** `Default` first, then the global library in file order, then the per-folder library (if present), de-duplicated by name.
- **Selection state:** the list remembers `last_preset`; choosing a preset applies it immediately and marks the EQ as modified when any band is then moved (the list drops to "none").
- **File association:** "Save preset" prompts for a name and writes into the *folder* library when the current track has a folder, else the global library.
- **MacAMP plan:** two-scroll-area list matching the skin's preset box; `Default` pinned first; import/export EQF. `PORT` (P3).

### GD-PL — playlist row content (audio-derived)
Source: `PlayList.cpp:143-250` (entry fields), `PlayList_getcurrentlength`, `draw_songname` formatting.
- **Row text:** `N. ` prefix (when numbering is on) + ATF-composed title; the LCD and the row must use the same string so the marquee and the highlight never disagree.
- **Length column:** `m:ss`, minutes unpadded, seconds two digits; unknown length is blank, not `0:00`; a negative (time-left) value is only used on the LCD, never in the row.
- **Highlight:** the currently playing row is the one whose index equals the *predicted* next position (CORE-10) — which is why `PlayList_getNextPosition` exists separately from advancing.
- **MacAMP plan:** `app/playlist.blood` uses `titlefmt` output and the same length formatting. `PORT` (P2).

### GD-BUF — buffering state (streams, Phase 4)
Source: `DecodeThread.cpp:440-501`.
- **Text:** `buffering N%` replaces the marquee text; the analyser shows a fake ramp derived from N so the panel is not dead.
- **Rule:** never show `0:00` while buffering — show the buffering text and keep the previous position frozen.
- **MacAMP plan:** `Told.Buffering{percent}` + the fake ramp in `app/spectrum.blood`. `DEFER` (P4).

### GD-ERR — error text
Source: `Play.cpp:70-77` (skip/stop on failure), `In.cpp:375-379` (`IDS_NOOUTPUT`).
- **Text:** short and specific ("No output device", "File not found", "Unsupported format") shown in the marquee position, not a modal — Winamp never opens a dialog for a failed track.
- **MacAMP plan:** `Told.Error{kind}` rendered in the marquee line; no modal. `PORT` (P1).

---

## 5. Inventory

| ID | Feature | Verdict | Phase |
|---|---|---|---|
| CORE-01 | Track start, notify, retry | PORT | P1 |
| CORE-02 | Format/scheme selection | PORT | P1 |
| CORE-03 | Output selection + fallback | PORT (fallback only) | P1 |
| CORE-04 | Stop semantics | PORT | P1 |
| CORE-05 | Pause/unpause | PORT | P1 |
| CORE-06 | Seek + flush | PORT | P1 |
| CORE-07 | Position reporting | PORT | P1 |
| CORE-08 | Length reporting | PORT | P1 |
| CORE-09 | EOF, drain, auto-advance | PORT | P1 |
| CORE-10 | Shuffle/repeat/manual advance | PORT (bag), DEFER (multi-item) | P1/P2 |
| CORE-11 | Volume and pan | PORT | P1/P2 |
| CORE-12 | Thread priority, stop-after-current | REJECT / PORT | P2 |
| CORE-13 | in_mp3 formats | PORT (gate only) | P1 |
| CORE-14 | in_wave/libsndfile matrix | PORT (subset) | P1 |
| CORE-15 | Ogg Vorbis + dither shaper | DEFER / REJECT | P4 |
| CORE-16 | FLAC | PORT (platform) | P1 |
| CORE-17 | CD-DA playback | DEFER | P5 |
| CORE-18 | Line-in capture | REJECT | — |
| CORE-19 | Tracker modules | REJECT | — |
| CORE-20 | MIDI synth | REJECT | — |
| CORE-21 | Container/video inputs | REJECT | — |
| CORE-22 | Extension registry | PORT | P1 |
| CORE-23 | EQ/RG ownership flags | PORT (semantics) | P2 |
| CORE-24 | Unicode shim | REJECT | — |
| CORE-25 | mpg123 adapter | PORT (options) | P2 |
| CORE-26 | AAC adapters | PORT (platform) | P1 |
| CORE-27 | aacPlus binary decoder | REJECT | — |
| CORE-28 | PCM/ADPCM/ALAC | PORT (ALAC) | P1 |
| CORE-29 | AVI/MP4/NSV demux | REJECT | — |
| CORE-30 | MPEG/VBRI/LAME/OFL parse | DEFER | P3 |
| CORE-31 | Decoder delay → trimmer | DEFER | P3 |
| CORE-32 | Device open, latency contract | PORT | P2 |
| CORE-33 | Buffering/prebuffer gate | PORT | P1 |
| CORE-34 | Gapless track change | PORT (reuse+trim), DEFER (exact) | P2/P3 |
| CORE-35 | Fades/crossfade | PORT (fade-pause), DEFER | P2/P3 |
| CORE-36 | Volume/pan curves | PORT | P2 |
| CORE-37 | Resampling | PORT (rate readout only) | P2 |
| CORE-38 | WASAPI clock discipline | PORT | P1 |
| CORE-39 | Disk writer | DEFER | P5 |
| CORE-40 | Output mode notices | REJECT | — |
| CORE-41 | Silence eating / tail trim | PORT | P2 |
| CORE-42 | Written vs played clock | PORT | P1 |
| CORE-43 | Output ids/safe mode | REJECT | — |
| CORE-44 | Multi-instance outputs | REJECT | — |
| CORE-45 | DSP chain slot | PORT | P4 |
| CORE-46 | DSP selection UI | REJECT | — |
| CORE-47 | SPS EEL DSP | REJECT | — |
| CORE-48 | SHOUTcast source DSP | REJECT | — |
| CORE-49 | EQ enable/flat bypass | PORT | P2 |
| CORE-50 | EQ10 engine (Q split) | PORT | P2 |
| CORE-51 | Band frequency tables | PORT | P2 |
| CORE-52 | Preamp table/curve | PORT | P2 |
| CORE-53 | EQ limiter | PORT | P2 |
| CORE-54 | benskiQ constant-Q engine | PORT (Nyquist cap) | P2 |
| CORE-55 | EQ value encoding/snap | PORT | P2 |
| CORE-56 | EQF presets + autoload | PORT | P3 |
| CORE-57 | Band limiting by rate | PORT | P2 |
| CORE-58 | RG→EQ→DSP→volume order | PORT | P2 |
| CORE-59 | ID3v1/v2/APE/Lyrics3 | PORT (policy), DEFER (APE) | P2/P3 |
| CORE-60 | Xing/VBRI/LAME headers | DEFER | P3 |
| CORE-61 | Advanced title formatting | PORT (subset) | P2 |
| CORE-62 | Extended info + cache | PORT | P2 |
| CORE-63 | File Info dialog | DEFER | P5 |
| CORE-64 | Album art | REJECT | — |
| CORE-65 | Lyrics/LRC | REJECT | — |
| CORE-66 | Stream metadata (ICY) | DEFER | P4 |
| CORE-67 | HTTP playback client | DEFER | P4 |
| CORE-68 | Prebuffer % + status | DEFER | P4 |
| CORE-69 | Stream seek | DEFER | P4 |
| CORE-70 | Stream bitrate/VBR | PORT (local) / DEFER | P4 |
| CORE-71 | Stream reconnect | DEFER | P4 |
| CORE-72 | ReplayGain modes | PORT | P3 |
| CORE-73 | RG × EQ × volume | PORT | P3 |
| CORE-74 | M3U/M3U8 | PORT | P1 |
| CORE-75 | PLS read/write | PORT | P1/P2 |
| CORE-76 | B4S/WPL/ASX | DEFER | P5 |
| CORE-77 | Playlist model/sorting | PORT (natural sort) | P2 |
| CORE-78 | iTunes plist / NDE | REJECT / DEFER | — |
| CORE-79 | Decode-to-PCM service | DEFER | P5 |
| CORE-80 | Encoder contract + enc_* | REJECT / DEFER | P5 |
| CORE-81 | Convert dialog | REJECT | — |
| CORE-82 | SA analyser buffer | PORT (aggregation) | P3 |
| CORE-83 | FFT | PORT | P3 |
| CORE-84 | VU meters | REJECT | — |
| CORE-85 | Digital audio extraction | DEFER | P5 |
| CORE-86 | CD-TEXT / CDDB | DEFER | P5 |
| CORE-87 | CD pseudo-path scheme | DEFER | P5 |

**Tally — computed over this table by script, not estimated:** 87 features — **50 `PORT`**, **17 `DEFER`**, **20 `REJECT`**. Nine rows are mixed (`CORE-10,12,15,34,35,59,70,78,80`): they are counted under their first verdict and carry the split inline.

---

## 6. Not covered by this document

Deliberately excluded, with the reason:

- **Skin engine, all rendering primitives, window layout mechanics** — `Src/Winamp/draw.cpp`, `skins.cpp`, `SkinLoad.cpp`, `region.cpp`; belongs to the UI audit. Only the *audio-derived* pixels are specified here (§4).
- **Visualisation plugins** (`vis_*`, `Src/Winamp/vis.cpp` plugin host, Milkdrop) — plugin ABI, not core audio. The *data* they consume is covered (CORE-82/83).
- **Media library** (`Src/nde`, `ml_*`, `gen_*`, `ml_local`, `ml_pmp`, `ml_disc`, `ml_wire`, `ml_online`) — database and UI; only the tag *source* is covered (CORE-59/62), and NDE is rejected (CORE-78).
- **Video decode and display** (`h264`, `h264dec`, `theora`, `vp32`, `libvp6`, `mpeg4dec`, `mp4v`, `f263`, `nsvdec_*`, `vlb`, `nsmkv`) — MacAMP is audio-only.
- **Portable devices, ripping/burning** (`pmp_*`, `burnlib`, `Src/Plugins/General/gen_*`, `Enc_*` burn paths).
- **Gracenote / online metadata services** (`Src/gracenote`, `autotag`, CDDB UI) — network dependency and licensing.
- **Installer, auth, codesign, CEF/Qt UI, `omBrowser`, `replicant`, `Agave`, `Elevator`, `Mastering`, `WAT`** — not player audio.
- **The `.wsz`/`.wal` modern skin and the Bento/SUI layouts** — UI.
- **Winamp's own MP3 *encoder* and CD *ripper* UI** — covered only via the encoder contract (CORE-80).
- **The NSV streaming *server* side** (`dsp_sc` output, `nsv` muxing) — rejected (CORE-48).
- **`Src/pcm`, `Src/adpcm`, `Src/alac`, `Src/id3v2`, `Src/apev2`, `Src/tagz`, `Src/nsutil`, `Src/pfc`, `Src/nswasabi`** — read only where they are load-bearing for an in-scope feature; they are libraries, not features.

---

## 7. Source defects and traps worth knowing before porting

- **D1 — resampler `sizeFactor` is a product, not a ratio.** `Resampler.cpp:102` computes `(outCh*outBits*outRate) * (inCh*inBits*inRate)`. It is never read (grep: only the ctor init at `:69` and the declaration at `Resampler.h:14`), so it is harmless today — but it is a live trap for anyone who ports the class. The correct value would be the ratio `(outCh*outBits*outRate)/(inCh*inBits*inRate)`. Port: nothing; do not carry the field.
- **D2 — `eq_isactive()` over-reports.** `In.cpp:1082-1090` returns 1 for ReplayGain-only work, which makes `DecodeThread.cpp:731` reserve 2× the sample buffer even though RG never changes the sample count. Harmless (memory), but it means "the input allocated a double buffer" cannot be used as a proxy for "a DSP may lengthen the block".
- **D3 — EQ preset library is destroy-on-write.** `writeEQfile` (`Eq.cpp:901-935`) opens with `OPEN_ALWAYS`, and if the first 30 bytes are not the signature it writes the signature and calls `SetEndOfFile` (`:910-913`), truncating every existing preset. A single corrupt byte at the head of the library loses the whole library. Port: verify the signature on read, refuse on mismatch, and write to a temp file + rename.
- **D4 — trailing-silence trim can eat intentional silence.** `KillEndGap` (`ds2.cpp:1181-1209`) trims the tail whenever it is below the silence threshold, so a track that deliberately ends in silence (a hidden track, a fade to nothing, a 4'33") is shortened. Mitigation in the original is the `last_nonsil < 0` guard only. Port: gate the trim on "next track is queued" (i.e. only trim when joining), which is what the feature is for.
- **D5 — "seekable stream" is a `Content-Length` heuristic.** `giofile.cpp:2356-2359` reports seekable whenever a positive length was advertised, which is true for many servers that will not honour a restart at an offset. A seek then silently restarts from 0 while the UI shows the target time.
- **D6 — the marquee `hold` counter is a function-level `static`** (`draw_main.cpp:501`), shared by every caller (main window, EQ window, playlist window). Opening a second window consumes hold ticks, so the same track can start scrolling at different times in different windows. Port: make it per-view state.
- **D7 — analyser demo pattern masks "no data".** `SA.cpp:134-141` fabricates a moving pattern when the ring has nothing for the requested timestamp, so a stalled decode looks like a quiet passage. Port: explicitly *not* — flat line.
- **D8 — `filter_top2` scans out of bounds.** `In.cpp:1264` reads `for (x = 9; x >= 0 && data[x] == 31; x++);` — a descending bound with an **incrementing** index. For any EQ where the top band is flat (the common case) it walks past `data[9]` into adjacent memory until some byte is not 31, then stores that index as `filter_top2` (`:1265-1266`). The value is used to cap `filter_top` in the alternate EQ engine (`benskiQ.cpp:168-175`), so a garbage index can enable bands above Nyquist or disable valid ones. It should be `x--`. Port: compute the top band with a bounded loop.

---

## 8. Verification log

How each class of claim in this document was checked, so the next reader can re-derive it:

- **Every `file:line` ref** was taken from a direct read or a `grep -n` of that file in `/Volumes/1TBSSDClawd/winamp-source`, not from memory. Ranges are the enclosing function's span as observed.
- **Constants** (0.930 trim, 0.700 s release, Q 1.41, 64-entry preamp table, 70…16 k bands, 27+1 volume frames at 15 px, 146-px marquee, 9×13 digits, 5 px/tick scroll, 248×10 seek bar, 113×19 EQ curve box, 44×12 presets button) were read from the named lines.
- **MacAMP baseline** claims were verified by reading `app/state.blood`, `app/on.blood`, `sound/eq/eq.blood`, `sound/eq/presets.blood`, `sound/files/files.blood`, `sound/files/tags.blood`, `sound/speaker/speaker.blood` and `sound/mac/files.c` in this workspace.
- **Tally in §5** is a count over the table itself, not an estimate.
- **Not verified / stated as such:** exact sprite indices for the EQ curve's control points beyond "12 subdivisions, spline through 10 keys"; the vertical origin of the playlist's length column (the *format* is verified, the pixel row is skin-defined); CD-DA behaviour on hardware (no drive was exercised).
- **Read-only guarantee:** nothing under `/Volumes/1TBSSDClawd/winamp-source` was written, built or modified during this audit. The only writes were to this document.


