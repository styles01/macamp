# 05 — Plugins, Platform Services, and Settings

Audit of the Winamp 5.8 community source (`/Volumes/1TBSSDClawd/winamp-source`) for the
MacAMP native macOS player (Blood 0.0.25, `/Users/clawdio/workspace/macamp`).

Scope: the plugin SDK and every plugin type (input / output / DSP / general / visualization /
encoder), the platform API surfaces plugins talk to (IPC, service manager, INI persistence),
the services layer (Gracenote, AOL auth, update, telemetry, "cloud"), the agent and tray,
file associations, the installer and first-run setup, localization, the timer service, the
embedded browser, and preference persistence. Everything visible in a settings or plugin
surface gets a graphic-design spec.

Read-only: nothing in the Winamp tree was modified. Nothing in the MacAMP tree was modified;
this document is the only artifact.

Verdict vocabulary used throughout:

| Verdict | Meaning |
|---|---|
| **PORT** | Ship the behaviour in MacAMP, adapted to macOS idioms. |
| **PORT-ADAPT** | Ship the behaviour, but the mechanism must change (registry→LaunchServices, INI→JSON, DLL→in-process plugin, etc.). |
| **DEFER** | Correct to have, but not before the milestones named. |
| **REJECT** | Do not implement. Reason stated per item. |
| **DEAD** | Present in source but compiled out / unreachable; recorded so it is not re-derived. |

Milestone labels used in the port plans (local to this document):

- **M1** — settings + persistence foundation (no UI beyond what exists).
- **M2** — Preferences surface (in-window, classic skin) with General / File Types / Plug-ins pages.
- **M3** — plugin host for MacAMP's own plugin contract (registry already exists).
- **M4** — services (update check, optional auth) and localization.
- **M5** — long-tail parity (visualization hosting, DSP chain, agent/tray).

---

## 0. Summary of findings and verdicts

| # | Feature | Winamp source | Verdict | Milestone |
|---|---|---|---|---|
| F-01 | `In_Module` input ABI (v0x101) | `Src/Winamp/IN2.H:17-165` | REJECT (ABI) / PORT (concept) | M3 |
| F-02 | `Out_Module` output ABI (v0x10/0x11) | `Src/Winamp/OUT.H:8-130` | REJECT (ABI) / PORT (device choice) | M2 |
| F-03 | `winampDSPModule` DSP chain ABI | `Src/Winamp/DSP.H:5-74` | REJECT (ABI) / PORT (internal DSP) | M5 |
| F-04 | `winampGeneralPurposePlugin` ABI | `Src/Winamp/GEN.H:7-38` | REJECT (ABI) / PORT-ADAPT | M3 |
| F-05 | `winampVisModule` visualization ABI | `Src/Winamp/VIS.H:5-90` | REJECT (ABI) / DEFER (vis host) | M5 |
| F-06 | `enc_*.dll` encoder ABI + `AudioCoder` | `Src/nsv/enc_if.h:21-42`, `enc_lame/main.cpp:137-477` | REJECT | — |
| F-07 | Plugin discovery by filename prefix (`IN_*`/`OUT_*`/`GEN_*`/`DSP_*`/`VIS_*`) | `In.cpp:213`, `Out.cpp:76`, `gen.cpp:157` | PORT-ADAPT (manifest scan) | M3 |
| F-08 | Hard-coded preload order, then directory order | `gen.cpp:19-27,149-174`; `In.cpp:205-224` | PORT (ordering rules) | M3 |
| F-09 | Safe-mode plugin triage by `nullsoft(...)` description | `gen.cpp:81-112` | PORT | M3 |
| F-10 | `winampUninstallPlugin` protocol (reboot vs now) | `IN2.H:164`; `options_gen.cpp:202-262` | PORT-ADAPT (delete + restart) | M3 |
| F-11 | `[NOT LOADED]` list rows + Config/About/Uninstall buttons | `options_in.cpp:36-300`, `options_gen.cpp:120-262` | PORT | M2 |
| F-12 | Vis priority slider (0-4 → thread priority) | `options_plugins.cpp:82-100`, `VIS.cpp:137-144` | DEFER | M5 |
| F-13 | Encoder/convert plumbing | `Src/nsv/…`, `enc_wav/main.cpp` | REJECT | — |
| F-14 | Wasabi service manager (`api_service`) | `Src/Wasabi/api/service/api_service.h:43-173` | PORT (capability registry) | M3 |
| F-15 | `WM_WA_IPC` message API, 274 ids | `Src/Winamp/wa_ipc.h` | REJECT (numeric ABI) / PORT (semantic surface) | M3 |
| F-16 | `IPC_REGISTER_WINAMP_IPCMESSAGE` string-keyed IPC | `wa_ipc.h:3099-3116` | PORT (namespaced topics) | M3 |
| F-17 | `WM_COMMAND` control ids (40036+) | `wa_ipc.h:3130+` | PORT (Msg mapping) | M2 |
| F-18 | Gracenote CDDB/fingerprint service | `Src/gracenote/api_gracenote.h:26-95` | REJECT | — |
| F-19 | AOL Screenname auth (`api_auth`) | `Src/auth/api_auth.h:57-145`, `auth.cpp:25` | REJECT | — |
| F-20 | "Cloud" column in media library | `gen_ml/ml_cloud.cpp`, `ml_cloudcolumn.cpp` | REJECT | — |
| F-21 | Telemetry / registration metrics | `metrics.cpp:188-228`, `spage_feedback.cpp:61-92` | REJECT (documented) | — |
| F-22 | Update check (`latest-version.php`) | `VersionCheck.cpp:188-312` | PORT-ADAPT (own endpoint or none) | M4 |
| F-23 | Update as embedded CEF page (service id 505) | `updateService.cpp:112-149` | REJECT | — |
| F-24 | Embedded IE browser for Station Info | `Browser.cpp:1-367`, `BrowserCOM.cpp:1-101` | DEFER/REJECT | — |
| F-25 | Winamp Agent (`winampa.exe`) | `Src/winampa/Main.cpp:1-630` | PORT-ADAPT (no agent) | M2 |
| F-26 | Tray icon plugin (`gen_tray`) | `gen_tray/TRAYCTL.C:1485-1520` | DEFER (menu-bar item) | M5 |
| F-27 | Global hotkeys (`gen_hotkeys`) | `HOTKEY.CPP`, `wa_hotkeys.h:1-70` | PORT-ADAPT (local keymap) | M2 |
| F-28 | File association writer (`Winamp.File` ProgID) | `registry.cpp:83-251` | PORT-ADAPT (LaunchServices) | M2 |
| F-29 | Per-extension registration state | `Config.cpp:690`, `registry.cpp:193-240` | PORT | M2 |
| F-30 | File Types prefs page | `options_filetypes.cpp:27-459` | PORT | M2 |
| F-31 | NSIS installer | `Src/installer/winamp/main.nsi` | REJECT (DMG/pkg instead) | M4 |
| F-32 | First-run setup wizard (2 live pages) | `setup/setupfactory.cpp:57-92`, `setup.rc:55-82` | PORT-ADAPT | M2 |
| F-33 | `RegisterSetup` extension point for plugin pages | `setupfactory.cpp:94-129` | DEFER | M3 |
| F-34 | Language packs (`.wlz`) and `langManager` | `lang.cpp:238-1070`, `language.h:1-80` | PORT-ADAPT (JSON catalogs) | M4 |
| F-35 | Localization prefs page | `options_lang.cpp:435-570` | PORT | M2/M4 |
| F-36 | RTL / text direction preference | `config.h:72-77` | PORT | M4 |
| F-37 | Timer service (multiplexed) | `Src/timer/*` | PORT (tick bus) | M1 |
| F-38 | PNG loader/writer service | `Src/png/*` | REJECT (use NSImage/SVG) | — |
| F-39 | INI persistence (`winamp.ini`, `_r_s`/`_w_s`) | `Config.cpp:125-260`, `config.h:34-188` | PORT-ADAPT (JSON/atomic) | M1 |
| F-40 | Portable mode / `inidir` redirection | `winampa/Main.cpp:524-534`, `Config.cpp:799-909` | DEFER | M4 |
| F-41 | Per-plugin private INI sections | `gen_tray/TRAYCTL.C:1485-1520` | PORT | M3 |
| F-42 | Crash reporter + SMTP feedback (`gen_crasher`) | `gen_crasher/settings.cpp:9-24,80`, `gen.cpp:21` | REJECT | — |
| F-43 | JSAPI1 `window.external` bridge into web pages | `updateService.cpp:134-145` | REJECT (security) | — |

---

## 1. The legacy plugin ABI — five headers, one shape

Winamp never had a single plugin header. There are five independent C ABIs, all
`__cdecl`, all "return a pointer to a struct with a version int and function pointers,"
all loaded by `LoadLibrary` + `GetProcAddress`. MacAMP cannot host any of them (no PE
loading, no `HWND`, no `HINSTANCE`), but the *shapes* are the design vocabulary the
Preferences UI and the plugin list must speak.

### F-01 — Input plugins (`in_*.dll`) — `Src/Winamp/IN2.H`

- **Source:** `Src/Winamp/IN2.H:56-154` (`In_Module`), version constants `:17-24`
  (`IN_VER 0x101`, `IN_VER_OLD 0x100`, `IN_VER_RET = 0xF0000000|IN_VER`), flags `:42-55`,
  init results `:160-161`, uninstall export contract `:164-165`.
- **Entry point:** `winampGetInModule2`, resolved in `Src/Winamp/In.cpp:85`; the module's
  `version` must equal `IN_VER` or `IN_VER_OLD` (`In.cpp:99`) or the DLL is freed.
- **Behavior — the module contract:**

| Field (IN2.H line) | Meaning | Notes |
|---|---|---|
| `version` (58) | `IN_VER` | mismatch ⇒ reject |
| `description` (59) | `"Nullsoft MPEG Audio Decoder 4.1"` style string | shown in the prefs list |
| `hMainWindow`, `hDllInstance` (61-62) | filled in by Winamp | plugins then `SendMessage` IPC to the main window |
| `FileExtensions` (64) | **double-NUL list of `ext\0Description\0` pairs** | the extension registry and the File Types tree are built from this |
| `is_seekable` (67) | bool | drives the seek slider |
| `UsesOutputPlug` (68) | bool/flags | `IN_MODULE_FLAG_USES_OUTPUT_PLUGIN 1`, `_EQ 2`, `_REPLAYGAIN 8`, `_PREAMP 16` (`:42-55`) |
| `Config`, `About` (71-72) | plugin-owned dialogs | Preferences buttons call exactly these |
| `Init`, `Quit` (75-76) | `int Init()` (5.66+), `void Quit()` | `Init` returns `IN_INIT_SUCCESS/FAILURE` |
| `GetFileInfo` (80) | metadata without playing | 2048-char title buffer (`:78`) |
| `InfoBox` (84) | tag editor entry | returns `INFOBOX_EDITED`/`UNCHANGED` (`:82-83`) |
| `IsOurFile` (86) | pre-extension sniffing (mms://, etc.) | called before extension checks |
| `Play`/`Pause`/`UnPause`/`IsPaused`/`Stop` (89-93) | transport | `Play` returns 0 / -1 (not found) |
| `GetLength`/`GetOutputTime`/`SetOutputTime` (96-98) | ms | |
| `SetVolume`/`SetPan` (101-102) | 0-255 / -127..127 | usually forwarded to `outMod` |
| `SAVSAInit`/`SAVSADeInit`/`SAAddPCMData`/`SAGetMode`/`SAAdd` (105-115) | legacy built-in spectrum feed | superseded by VSA* |
| `VSAAddPCMData`/`VSAGetMode`/`VSAAdd`/`VSASetInfo` (119-127) | vis data feed, ≥576 samples | `VSAAddPCMData` is the "quick and easy" path |
| `dsp_isactive`/`dsp_dosamples` (134-138) | DSP chain entry | can return up to 2× samples |
| `EQSet` (141) | 10 bands + preamp, 0-64 each, 31 = +0 | |
| `SetInfo` (144) | bitrate/srate/stereo/synched | |
| `outMod` (146) | `Out_Module*` filled in by Winamp | optional direct use |
| `service` (150) | `api_service*` (5.66+) | replaces `IPC_GET_API_SERVICE` at load |

- **API surface:** one exported symbol (`winampGetInModule2`) plus an optional
  `winampUninstallPlugin(HINSTANCE, HWND, int)` (`IN2.H:164-165`).
- **Port:** MacAMP's plugin contract is already `plugins/protocol.blood:5-25`
  (`Order` in: Load/Play/Pause/Stop/Seek/Volume/Band/Quit; `Told` out: Position/State/
  Levels/Error/Track/Volume). The input-plugin *role* maps to "a source that accepts
  `Order.Load{path}` and emits `Told.Position/Duration/State`". Do **not** add an
  `In_Module`-shaped struct. What is worth stealing conceptually: (a) `FileExtensions` as a
  declared capability so the File Types page can be built from live plugins, (b)
  `IsOurFile` as an explicit "claim this path" hook before extension matching, (c)
  `Init` returning success/failure so a bad plugin lands in the list as `[NOT LOADED]`
  instead of vanishing.
- **Verdict:** REJECT the ABI; PORT the concepts in M3 as `plugins/protocol.blood`
  extensions: `Manifest.extensions: Vec<str>` and an optional `fn claims(path) -> bool`.

### F-02 — Output plugins (`out_*.dll`) — `Src/Winamp/OUT.H`

- **Source:** `Src/Winamp/OUT.H:17-74` (`Out_Module`), `OUT_VER 0x10` / `OUT_VER_U 0x11`
  (`:8,:11`), uninstall rules `:76-92`, mode-change notification `:107-130`
  (`OUT_UNSET 0x0`, `OUT_SET 0x1`, `OUT_PLAYBACK 0x100`).
- **Entry point:** `winampGetOutModule` (`Out.cpp:33`), version checked at `Out.cpp:39`;
  loader caps at 32 modules (`Out.cpp:6`), scans `OUT_*.DLL` (`Out.cpp:76`), fills
  `hMainWindow` for every module (`Out.cpp:92-94`), and calls the optional
  `winampGetOutModeChange(int)` so the active device knows it is live (`Out.cpp:101`).
- **Behavior:** `Open(samplerate, nch, bps, bufferlenms, prebufferms)` returns max latency
  (`:41-50`, `bufferlenms == -666` means "your clock drives video sync"); `Write` is
  non-blocking and never gets more than 8192 bytes (`:54-56`); `CanWrite` (`:58`),
  `IsPlaying` gates truncation on close (`:61-62`), `Pause(int)` returns the previous state
  (`:64`), `SetVolume 0-255` (`:66`), `SetPan -128..128` (`:67`), `Flush(t)` for seeks
  (`:69`), `GetOutputTime`/`GetWrittenTime` (`:71-72`). Module ids are documented at
  `:21-30` (waveout 32, disk 33, dsound 38, NULL 65, wasapi 70…).
- **Port:** MacAMP already has a device layer (`sound/mac`, `sound/speaker`, `sound/tap`);
  the portable part is the *choice*: a persisted output-device selection and a
  "null output"/"write to file" option. Map to a `settings.audio.output: OutputKind`
  enum (`System`, `Null`, `File{dir}`), not to loadable modules.
- **Verdict:** REJECT ABI; PORT the device-selection surface (M2). No 32-device limit, no
  `-666` hack.

### F-03 — DSP/effect plugins (`dsp_*.dll`) — `Src/Winamp/DSP.H`

- **Source:** `Src/Winamp/DSP.H:5-22` (`winampDSPModule`: `Config` 11, `Init` 12,
  `ModifySamples` 17, `Quit` 19), `:24-30` (`winampDSPHeader`: `version` 26,
  `getModule(i)` 28), `DSP_HDRVER 0x22` / `0x20` (`:35,:42`), export
  `winampDSPGetHeader2` (`:38`).
- **Host:** `Src/Winamp/DSP.cpp:18-21` resolves the active module from
  `config_dspplugin_name` inside `DSPDIR`, `:27` looks up `winampDSPGetHeader2`, `:29`
  validates `version >= DSP_HDRVER` **and** `getModule(config_dspplugin_num)`, `:38` calls
  `Init`, `:81` calls `ModifySamples` from the input plugin's pipeline, `:54/:62` call
  `Quit`. Only **one** DSP module is active at a time (single name + single index in config).
- **API surface:** `ModifySamples(short* samples, int numsamples, int bps, int nch,
  int srate) -> int` — 16-bit interleaved PCM in place, may return more samples than given
  (up to 2×, per `IN2.H:136-138`).
- **Port:** MacAMP's audio path is a 20-band spectrum + EQ in `app/state.blood:89-93`; a
  DSP chain belongs *inside* the audio thread as an ordered list of in-process processors
  (`fn process(mut buf: [f32], rate: u64, ch: u64)`), configured from settings.
- **Verdict:** REJECT ABI. DEFER the chain (M5) — EQ already covers the 95% case, and
  ordering/clipping rules need real audio tests.

### F-04 — General purpose plugins (`gen_*.dll`) — `Src/Winamp/GEN.H`

- **Source:** `Src/Winamp/GEN.H:7-15` — the smallest ABI in the product:
  `int version; char* description; int init(); void config(); void quit(); HWND hwndParent;
  HINSTANCE hDllInstance;`. Versions `GPPHDR_VER 0x10` (ANSI description) and
  `GPPHDR_VER_U 0x11` (wide description, 5.64+) at `:23-30`; results
  `GEN_INIT_SUCCESS/FAILURE` `:20-21`; export `winampGetGeneralPurposePlugin` `:35`.
- **Host:** `Src/Winamp/gen.cpp` — full details in §3.5.
- **Port:** this is the closest analogue to a MacAMP plugin: "runs for the life of the app,
  draws its own UI, can add a Preferences page." PORT-ADAPT: a plugin gets `start(host)`,
  `config(host) -> Option<PrefsPage>`, `stop()`; `host` is a capability struct (no globals).
- **Verdict:** PORT-ADAPT in M3, on top of `plugins/registry.blood:21-134` lifecycle.

### F-05 — Visualization plugins (`vis_*.dll`) — `Src/Winamp/VIS.H`

- **Source:** `Src/Winamp/VIS.H:5-28` (`winampVisModule`: `description` 7, `hwndParent` 8,
  `hDllInstance` 9, `sRate` 10, `nCh` 11, `latencyMs` 12-13, `delayMs` 14,
  `spectrumNch`/`waveformNch` 17-18, `spectrumData[2][576]`/`waveformData[2][576]` 19-20,
  `Config`/`Init`/`Render`/`Quit` 22-25, `userData` 27), header `:30-35` (`version` 32,
  `getModule(i)` 34), `VIS_HDRVER 0x102`/`0x101` (`:42,:48`),
  `VIS_PLUGIN_UNINSTALL_NOW 0x0` (`:75`), export `winampVisGetHeader` (`:90`).
- **Host:** `Src/Winamp/VIS.cpp` — `vis_start` (`:146`) refuses to run in safe mode
  (`:148`), reads `config_visplugin_name`/`_num` (`:151-157`), spawns the render thread
  (`:176`), sets thread priority from the 5-entry table (`:137-144`, `:177`); `CreateVis`
  (`:242-283`) resolves `winampVisGetHeader` (`:254`) and fills `sRate`/`nCh`/`hwndParent`
  (`:275-278`); the thread calls `Render` (`:416`, `:433`) then `Sleep(vis->delayMs)`
  (`:439`); `vis_stop` at `:186`. Reference-counted module singleton with a critical
  section (`:102-115`, `:244-281`).
- **Port:** MacAMP already renders its own scopes/bars (`app/spectrum.blood`,
  `app/visuals.blood`, 20-band `Told.Levels`, plus `.milk` handling at
  `app/main.blood:118`). A vis host is only worth it if a declarative/scripted vis format
  is defined — otherwise it is a sandbox with no payload.
- **Verdict:** REJECT ABI. DEFER any third-party vis hosting (M5). The `delayMs`/`latencyMs`
  idea is worth keeping: expose a target frame interval to `app/spectrum.blood` instead of
  a fixed tick.

### F-06 — Encoders (`enc_*.dll`) — `Src/nsv/enc_if.h` + `Src/Plugins/Encoder/*`

- **Source:** `Src/nsv/enc_if.h:21-27` (`VideoCoder::Encode`), `:29-35`
  (`AudioCoder::Encode(framepos, in, in_avail, *in_used, out, out_avail)`), `:37-42` the
  C entry points (now comments only — the real exports live in each encoder):
  `GetAudioTypes3(int idx, char* desc)`, `CreateAudio3(nch, srate, bps, srct, *outt,
  configfile)`, `ConfigAudio3(...)`, `FinishAudio3(name, coder)`, `GetConfigItem(...)`,
  `SetWinampHWND(HWND)`.
- **Verified in a shipping encoder:** `Src/Plugins/Encoder/enc_lame/main.cpp:137`
  (`GetAudioTypes3`), `:149` (`CreateAudio3`), `:174` (`FinishAudio3`), `:426`
  (`ConfigAudio3`), `:458` (`GetConfigItem`), `:477` (`SetWinampHWND`). WAV writer settings
  persist as `config_wav_do_header`, `config_wav_convert`, `config_wav_ext`
  (`Src/Winamp/config.h:170-172`).
- **API surface:** `GetAudioTypes3` enumerates (format id, human name) pairs; the host shows
  them in a combo; `CreateAudio3` returns an `AudioCoder*`; `FinishAudio3` finalises
  (writes headers/tags). `src`/`out` type ids are WAVE-style FOURCCs.
- **Port:** out of scope for a player. If MacAMP ever exports (e.g. "save spectrum as PNG"
  or "convert to ALAC"), it should call `afconvert`/`AVAssetWriter` rather than implement
  an encoder plugin protocol.
- **Verdict:** REJECT.

---

## 2. Plugin host behaviour (the part worth porting)

### F-07 — Discovery by filename prefix

- **Source:** input `Src/Winamp/In.cpp:213` `PathCombineW(dirstr, PLUGINDIR, L"IN_*.DLL")`;
  output `Out.cpp:76` `OUT_*.DLL`; general `gen.cpp:157` `GEN_*.DLL`; DSP and vis are not
  scanned at all — they are addressed by name from config (`DSP.cpp:21`, `VIS.cpp:156`)
  after the Preferences list enumerates the directory.
- **Behavior:** the directory *is* the registry. Anything matching the mask is loaded; a
  file can be present but failed (`[NOT LOADED]` in the list). There is no manifest, no
  version declaration, no permission model.
- **Port:** MacAMP already has the better version: `plugins/registry.blood:6-11` (JSON
  manifest with `name`, `version`, `entry`, `permissions`) and
  `USER_REGISTRY_PATH` (`:46`) = `~/Library/Application Support/MacAMP/plugins/`.
  The gap is **discovery**: the registry is populated by hand today. Add
  `Registry.scan(dir)` in M3 that lists subdirectories, parses each `plugin.json`
  (`parse_manifest`, `:63-67`), and registers with `lifecycle = .Failed` on parse errors —
  the analogue of `[NOT LOADED]`.
- **Verdict:** PORT-ADAPT.

### F-08 — Load order: hard-coded preload, then directory order

- **Source:** `Src/Winamp/gen.cpp:19-27` —
  `{"gen_crasher.dll"}, {"gen_ff.dll"}, {"gen_hotkeys.dll"}, {"gen_tray.dll"},
  {"gen_ml.dll"}, {"gen_jumpex.dll"}`; `load_genplugins` (`:149-174`) walks the preload list
  first, then `FindFirstFileW(GEN_*.DLL)` (`:157`) and loads anything not already in the
  list (`:164-169`). Input plugins have the same pattern (`In.cpp:205-224`).
- **Behavior, three properties to copy:**
  1. **Deterministic priority list.** Crash handler first, skin engine second, then input
     services. Third-party plugins always load last.
  2. **Alphabetical fallback** — NTFS `FindFirstFile` returns name-sorted entries, so
     unpreloaded plugins load in case-insensitive alphabetical order. This is why the
     Preferences list (`LBS_SORT`, `Winamp.rc:295`) matches load order.
  3. **Unload is reverse order** (`gen.cpp:176-204`: `while (x--)`), with `quit()` wrapped
     in `try/catch` unless the user ticked "disable plug-in exception handling in safe
     mode" (`config_no_visseh & 4`, `:185-200`).
- **Port:** in `plugins/registry.blood`, keep `plugins: Vec<Plugin>` as the *ordered* list
  and add `Registry.sort_by_priority(preload: [str])`; shutdown must iterate
  `.rev()`. Add a `priority: i32` field (default 1000) or the preload array as a const.
  **Note:** the reverse-order unload interacts with the existing lifecycle machine —
  `Registry.unload` (`:113-118`) is per-plugin, so the host must loop in reverse and call
  `unload` → `finish_unload` per plugin, not batch.
- **Verdict:** PORT.

### F-09 — Safe mode triage

- **Source:** `Src/Winamp/gen.cpp:81-112`. In safe mode, a plugin whose `description` starts
  with `"nullsoft("` is parsed for the DLL name inside the parentheses and **freed unless it
  matches the filename** (`:85-97`); anything not `nullsoft(`, except a hard-coded
  allowlist entry (`gen_Wake_up_call.dll`, `:106`), is freed and not loaded (`:98-111`).
- **Behavior:** safe mode means "first-party only", implemented by trusting a self-declared
  string in the binary. That string is also what the Preferences list shows, so a plugin can
  lie.
- **Port:** do the honest version. `Manifest.permissions` already exists
  (`registry.blood:10`, allowed values `network`/`keychain`/`audio`, `:54`). Safe mode =
  load only plugins whose manifest is in the built-in allowlist **and** whose permissions
  are empty. No string sniffing.
- **Verdict:** PORT (mechanism changed).

### F-10 — Uninstall protocol

- **Source:** contract documented at `IN2.H:164-165`, `OUT.H:76-92`, `VIS.H:75`;
  implemented in `Src/Winamp/options_gen.cpp:202-262`:
  `GetProcAddress(hDll, "winampUninstallPlugin")` (`:219-220`), and on
  `GEN_PLUGIN_UNINSTALL_REBOOT` (`:223-231`) write `remove_genplug=<path>` and
  `show_prefs=35` to the INI, then post `IPC_RESTARTWINAMP`; on
  `GEN_PLUGIN_UNINSTALL_NOW` (`:233-249`) call `quit()`, `FreeModule`, then ask the file
  type registrar to delete the file, degrading to the reboot path if deletion fails
  (`:244-249`). Output plugins are explicitly reboot-only (`OUT.H:81`).
- **Port:** MacAMP plugins are directories, so "uninstall" = `Registry.unload` →
  delete the directory → `finish_unload`. No staging list, no restart. Persist nothing.
- **Verdict:** PORT-ADAPT (simpler).

### F-11 — `[NOT LOADED]` rows and the three per-plugin buttons

- **Source:** input page `Src/Winamp/options_in.cpp` — two-column list (`:56-57` insert
  columns; description at `:72`, filename at `:78`, `IDS_NOT_LOADED` in column 2 for
  failures at `:109`), selection enables Configure/About/Uninstall (`:145-153`),
  double-click = Configure (`:158`), uninstall at `:206-300`. General page
  `options_gen.cpp:120-262`. The failure text is a localized string, so a plugin that fails
  still appears — with its filename.
- **Port:** the settings list is the same idea, in the classic skin. See GD-SPEC-5.
- **Verdict:** PORT (M2, as soon as the plugin list page exists).

### F-12 — Vis priority and the plugins master page

- **Source:** `Src/Winamp/options_plugins.cpp:59-68` (`IDC_VISPRIO`, `IDC_AUTOEXEC`,
  `IDC_DISVIS`, `IDC_SAFEMODE`, `IDC_SAFEMODEALWAYS`, `IDC_CHECK1/5/6`), slider range 0-4
  (`:82-83`), persisted to `config_visplugin_priority` (`:100`); the values index
  `priorities[5]` in `VIS.cpp:137-144` (`THREAD_PRIORITY_LOWEST …`);
  `config_no_visseh` bits: 1 = vis, 2 = DSP, 4 = general (`:77-79`), matching the
  `& 4` checks in `gen.cpp:185`.
- **Port:** thread priority is meaningless for a single-threaded UI; if a vis host ever
  exists, express it as a frame-rate cap (`target_fps: u8`), not an OS priority.
- **Verdict:** DEFER (M5), and only the autoexec/disvis switches.

---

## 3. In-tree plugin inventory

`Src/Plugins` holds 8 type directories. Exact contents (`ls Src/Plugins/*`):

| Type dir | Count | Members | Notes |
|---|---|---|---|
| `Input` | 18 | `in_avi in_cdda in_dshow in_flac in_flv in_linein in_midi in_mkv in_mod in_mod-openmpt in_mp3 in_mp4 in_nsv in_swf in_vorbis in_wave in_wmvdrm in_wv` | `in_mp3` is the reference input (the 2.x-era ABI at its cleanest); `in_linein` is the smallest real one |
| `Output` | 4 | `out_disk out_ds out_wasapi out_wave` | `out_ds` is the default (`config.h:91`); `out_disk` is what "Disk Writer" in the list refers to |
| `DSP` | 3 | `dsp_sc dsp_sps sc_serv3` | `sc_serv3` is the Shoutcast *server*, misfiled under DSP |
| `General` | 5 | `gen_crasher gen_ff gen_hotkeys gen_ml gen_tray` | exactly the preload list in `gen.cpp:21-26`, minus the external `gen_jumpex` |
| `Visualization` | 3 | `vis_avs vis_milk2 vis_nsfs` | MilkDrop 2 (`vis_milk2`) is the one MacAMP's `.milk` support (`app/main.blood:118`) alludes to |
| `Encoder` | 6 | `enc_fhgaac enc_flac enc_lame enc_vorbis enc_wav enc_wma` | see F-06 |
| `Library` | 21 | `ml_autotag ml_bookmarks ml_devices ml_disc ml_downloads ml_fanzone ml_history ml_hotmixradio ml_impex ml_local ml_nft ml_nowplaying ml_online ml_playlists ml_plg ml_pmp ml_rg ml_transcode ml_webdev ml_wire` (+ `ml_fanzone.7z`) | a **sixth ABI** (`ml.h`) — "ML plugins" — out of this document's scope; recorded because `ml_cloud` (F-20) lives here |
| `Portable` | 7 | `pmp_activesync pmp_android pmp_ipod pmp_njb pmp_p4s pmp_usb pmp_wifi` | device sync, seventh ABI; out of scope |
| `SDK` | 10 | `burner coverdirectory dsp_test gen_classicart in_tone irctell ml_iso ml_xmlex out_null plLoadEx` | the canonical samples, one per ABI |

`Src/resources/plugins` ships prebuilt binaries that are not built from this tree:
`vis_avs.dll`, `vis_avs2.dll`, `dsp_sps.dll`, `gen_jumpex.dll`, `UnicodeTaskbarFix.w5s`, and a
`French Radio` preset folder — the installer drops compiled third-party plugins in the same
pass as first-party ones.

Documented SDK contract: `Src/resources/SDK/sdkreadme.txt` (38 lines, points at the
sample projects and the five headers) and `Src/resources/SDK/wa5vis.txt` (the embedding
recipe for a vis window: `VIS_HDRVER`, `getModule`, `Init`, `Render` loop, `Quit`).

`Src/installer/SDK/WA5.9_SDK.exe` is the shipped SDK installer, with one NSIS include per
sample (`in_tone.nsh`, `out_null.nsh`, `dsp_test.nsh`, `ml_iso.nsh`, …) — the SDK is
distributed as a Windows installer, not as headers in a package manager.

**Verdict for all of `Src/Plugins`:** REJECT as code; the only things MacAMP imports are
(a) the five contract *shapes* (§1), (b) the host behaviours in §2, (c) the page layouts in
§10, (d) `in_tone`/`out_null` as *test fixtures* — a synthetic tone source and a null sink
are exactly what MacAMP needs to test its plugin protocol without files
(`Src/Plugins/SDK/in_tone/MAIN.C` returns `getlength() == -1000` for an endless tone —
copy that trick for a test source in `sound/tone`).

---

## 4. The modern platform API — the Wasabi service manager

Winamp 5.x grew a second, parallel API used by everything from `gen_ff` to the PNG codec: a
COM-like service registry with dispatch tables, GUID-identified factories, and FOURCC type
tags.

### F-14 — `api_service` — the capability registry

- **Source:** `Src/Wasabi/api/service/api_service.h` (184 lines). Interface methods:
  `service_register(waServiceFactory*)` (`:93`), `service_deregister` (`:99`),
  `service_getNumServices(FOURCC)` (`:43`, `:103`), `service_enumService(FOURCC, n)` (`:44`,
  `:109`), `service_getServiceByGuid(GUID)` (`:46`, `:115`), `service_lock`/`clientLock`/
  `release`/`unlock` (`:123-161`), `service_getTypeName` (`:141`),
  `service_getOwningComponent`/`getLockingComponent` (`:148-154`), `sysCallback`-style
  `isValid` (`:167`) and `compact_duplicates` (`:173`).
- **Behavior:** a service is a `waServiceFactory` that hands out one interface pointer
  (`getInterface()`), keyed either by a **GUID** (unique object, e.g. the Gracenote factory:
  `Src/gracenote/api_gracenote.h:88-90` `{877D90AB-…}`) or by a **FOURCC type** (enumerable
  list, e.g. image loaders). Components register at load time through
  `ifc_wa5component::RegisterServices(api_service*)` — the same three-method shape in every
  component: `Src/png/wa5_png.h:6-11`, `Src/gracenote/w5s.h:5-13`.
- **Dispatch:** calls go through `Dispatchable::_call(CODE, default, args…)` with per-class
  `DISPATCH_CODES` enums (`api_gracenote.h:44-52`). This is hand-rolled vtable ABI — the
  reason `api_service*` is a raw pointer stored in `In_Module::service` (`IN2.H:150`) and
  handed out by `IPC_GET_API_SERVICE` (`wa_ipc.h:2844`).
- **Port:** MacAMP does not need a service *locator* of this kind, but it does need the
  same **shape**: one `Host` struct passed to every plugin, with typed accessors and
  no globals. Concrete plan (M3), in `plugins/host.blood`:

  ```
  pub struct Host {
      pub orders: std.sync.Channel<macamp.Order>
      pub told:   std.sync.Channel<macamp.Told>
      pub prefs:  PrefsHandle      // get/set namespaced keys
      pub paths:  HostPaths        // app support dir, playlist dir, plugin dir
      pub notify: NotifyHandle     // user-visible messages, one funnel
  }
  ```
  Plugins get `Host` by value at `start`, and a `PrefsHandle` scoped to their own namespace
  (the moral equivalent of a GUID-keyed factory, without GUIDs). No `_call`, no FOURCCs, no
  reference counting: Blood ownership rules already do that.
- **Verdict:** PORT (capability struct), REJECT (the registry/dispatch mechanism).

### F-15/F-16/F-17 — IPC: `WM_WA_IPC`, registered messages, and `WM_COMMAND`

- **Source:** `Src/Winamp/wa_ipc.h`, 3172 lines. `#define WM_WA_IPC WM_USER` (`:44`);
  usage contract at `:34-44` (`SendMessageW(hwnd_winamp, WM_WA_IPC, parameter, IPC_*)`).
  The header defines **289 `IPC_*` macros**: 285 object-like (resolving to **273 distinct
  message ids**) and 4 function-like `SendMessage` wrappers (`IPC_GETVOLUME` `:269`,
  `IPC_GETPANNING` `:289`, `IPC_GETBALANCE` `:290`, `IPC_GET_JTF_LOAD_MODE` `:1269`).
  Plus ~40 `WINAMP_*` `WM_COMMAND` ids from `:3130` onward.
- **Behavior — categories** (representative ids, all verified):

| Category | Examples |
|---|---|
| Identify / version | `IPC_GETVERSION 0` (`:52`), `IPC_GETVERSIONSTRING 1` (`:69`), `IPC_GETREGISTEREDVERSION 770` (`:72`), `IPC_IS_SAFEMODE 999` (`:80`) |
| Playlist | `IPC_ENQUEUEFILE 100` / `…W 1100` (`:113,:115`), `IPC_DELETE 101` (`:141`), `IPC_STARTPLAY 102` (`:150`), `IPC_WRITEPLAYLIST 120` (`:217`), `IPC_SETPLAYLISTPOS 121` (`:247`) |
| Transport / time | `IPC_ISPLAYING 104` (`:173`), `IPC_GETOUTPUTTIME 105` (`:182`), `IPC_JUMPTOTIME 106` (`:197`), `IPC_SETVOLUME 122` (`:259`, `-666` queries) |
| Skins | `IPC_SETSKIN 200` / `IPC_SETSKINW 199` (`:550-551`), `IPC_GET_GENSKINBITMAP 503` (`:1283`) |
| Preferences pages | `IPC_ADD_PREFS_DLG 332` / `…W 1332` (`:935-936`), `IPC_REMOVE_PREFS_DLG 333` (`:937`), `IPC_UPDATE_PREFS_DLG 342` (`:938`), `IPC_OPENPREFSTOPAGE 380` (`:985`) |
| Paths | `IPC_GETINIFILE 334/W` (`:1044,:1066`), `IPC_GETINIDIRECTORY 335/W` (`:1090,:1098`), `IPC_GETPLUGINDIRECTORY 336/W` (`:1106,:1115`) |
| Embedding / modern skin | `IPC_GET_EMBEDIF 505` (`:1359`), `IPC_GET_GENSKINBITMAP 503`, `IPC_FF_*` (2000+) |
| Misc services | `IPC_GET_API_SERVICE 3025` (`:2844`), `IPC_UPDATE_URL 3012` (`:2747`), `IPC_RESTARTWINAMP 135` (`:429`), `IPC_GETLANGUAGEPACKINSTANCE 621` (`:2121`), `IPC_GETUNCOMPRESSINTERFACE 331` (`:889`) |

- **`IPC_REGISTER_WINAMP_IPCMESSAGE` (`:3099-3116`)** is the one mechanism worth copying:
  `SendMessage(hwnd, WM_WA_IPC, (WPARAM)"SomeUniqueString", IPC_REGISTER_WINAMP_IPCMESSAGE)`
  returns an id > 65536, incremented per unique string. Any two plugins that use the *same
  string* therefore share a private message channel with no central allocation and no
  collision — the pattern behind global hotkeys (`gen_hotkeys/wa_hotkeys.h:1-20`) and the
  media library's IPC.
- **`prefsDlgRec` (`:897-914`)** is how a plugin adds a Preferences page:
  `{ hInst, dlgID, proc, name, where }` with `where` = `0` General, `1` Plug-ins, `2` Skins,
  `6` Media Library (`:905-910`); the `W` variant (`:916-933`) takes a wide name.
- **`WM_COMMAND` ids (`:3130+`)**: `WINAMP_OPTIONS_EQ 40036`, `WINAMP_OPTIONS_PLEDIT 40040`,
  `WINAMP_VOLUMEUP 40058`, `WINAMP_VOLUMEDOWN 40059`, `WINAMP_FFWD5S 40060`,
  `WINAMP_REW5S 40061`, then the five transport buttons with shift/ctrl variants — i.e. the
  whole keyboard/menu surface of the classic UI is expressible as `WM_COMMAND`.
- **Port:** the numeric ABI is untranslatable (it is `SendMessage` on an `HWND`). The
  **semantic surface** is already half-present in MacAMP: `Msg` (`app/main.blood:4-51`) is
  the `WM_COMMAND` analogue and `Order` (`app/state.blood:3-15`) the player-control analogue.
  Concrete additions (M3) to `plugins/protocol.blood`:

  ```
  pub enum Order {
      … existing …
      Command { name: str }        // "playlist.next", "ui.clutterbar", "prefs.open"
      PrefsPage { id: str }        // host shows a page contributed by this plugin
  }
  pub enum Told {
      … existing …
      PrefsChanged { key: str }    // host → plugin, after a settings write
  }
  ```
  and a `PrefsPage` struct `{ id, title, section: PrefsSection, draw: fn(…), on_msg: fn(…) }`
  so a plugin can add a page under General / Plug-ins / Skins — the `where` field, typed.
- **Verdict:** REJECT numeric IPC. PORT `IPC_REGISTER_WINAMP_IPCMESSAGE` as **namespaced
  string topics** (`plugin.<name>.<event>`) over the existing `std.sync.Channel`, and PORT
  `prefsDlgRec` as `PrefsPage` (M2 defines the enum, M3 lets plugins append).

---

## 5. Services

### F-18 — Gracenote (CDDB, MusicID, playlist management)

- **Source:** `Src/gracenote/api_gracenote.h` — `GetCDDB()` → `ICDDBControl2` (`:26-30`,
  `:54-57`), `GetMusicID()` → `ICDDBMusicIDManager3` (`:31`), `GetPlaylistManager(&pl,
  &mldb)` (`:38`), `GetMLDBManager()` (`:35`), `ReleasePlaylistManager()` (`:39`),
  `CreateFingerprint(musicID, decodeApi, info, filename, killswitch)` (`:42`, `:80-84`).
  Factory `Src/gracenote/GracenoteApi.cpp:83-115`: `CoCreateInstance(__uuidof(
  CDDBNSWinampControl), …, CLSCTX_INPROC_SERVER, …)` (`:88`), then
  `SetClientInfo(clientId, clientKey, version, "regstring")` with **two** hard-coded
  client-id/key pairs (`:136`, `:142`), and per-language DLLs `CddbLang<code>.dll`
  (`:104-112`). Registered as a WA5 component: `Src/gracenote/w5s.h:7-13`.
- **Behavior:** CD identification (TOC → album/artist/track), audio fingerprinting
  ("MusicID") for files, and a "playlist manager" mixing local + Gracenote results. Used by
  `in_cdda` (CD-Text fallback), the ML auto-tag, and the "Now Playing" pane.
- **Port:** REJECT. Three independent blockers: (1) it is a **licensed** SDK with embedded
  client credentials that are not ours; (2) it is 32-bit COM; (3) the service is dead for
  consumer use in 2026. If CD/track identification ever matters, the honest macOS path is
  MusicBrainz + AcoustID (network, opt-in, no credentials) — DEFER to M5 and out of this
  document's scope.

### F-19 — AOL Screenname auth (`api_auth`)

- **Source:** `Src/auth/api_auth.h:57-96` — `api_auth : Dispatchable` with
  `Login(user, pass, AuthResults*, ifc_authcallback*)` (`:75`, `:101`),
  `LoginSecurID(...)` (`:76`, `:106`), `CreateLoginWindow(GUID realm, HWND owner, UINT
  style)` (`:83`, `:131`), `LoginBox(...)` (`:84`, `:136`), `GetUserName(GUID realm, …)`
  (`:85`, `:141`). Progress callbacks: `Src/auth/ifc_authcallback.h:6-40`
  (`OnConnecting`/`OnSending`/`OnReceiving`/`OnIdle`, default = `Sleep(50)`).
  Endpoint: `Src/auth/auth.cpp:25` `https://api.screenname.aol.com:443/auth/clientLogin`
  (QA hosts commented at `:21-23`); a second "client-to-web" server at `:388`
  `my.screenname.aol.com` with the request built at `:442`. Crypto: `Src/auth/hmac_sha256.c`,
  `sha2.c`, `b64.c`; XML response parsing in `Src/auth/XMLString.cpp`; the login UI is
  `Src/auth/Loginbox/`.
- **Behavior:** signed OAuth-ish client login (HMAC-SHA256 over the request, base64,
  XML response), token cached per "realm" GUID; realms let different services (Shoutcast
  stats, media library, device sync) share one identity; `GetUserName` reads the cached
  name without a round trip.
- **Port:** REJECT. Dead identity provider, credentials required, and no MacAMP service
  needs an account today. Note for the record: if a MacAMP service ever needs sign-in, the
  correct macOS mechanism is `ASWebAuthenticationSession` + Keychain, not a hand-rolled
  HMAC client pointed at a third party.

### F-20 — "Cloud" column in the media library

- **Source:** `Src/Plugins/General/gen_ml/ml_cloud.cpp`, `ml_cloud.h`,
  `ml_cloudcolumn.cpp` (a 27 px icon column: `cloudMinWidth = 27`, 5/4 px padding,
  `MLCloudColumnI_Paint` paints a per-row cloud-state icon),
  `Src/Plugins/General/gen_ml/OnlineMediaCOM.cpp` / `ml_online/` for the actual remote
  catalogue.
- **Behavior:** in 5.8 "cloud" is a **column**, not a sync service: each library row shows
  whether the item exists remotely. The backing store is the online-media service
  (`ml_online`), which is an ad/partner catalogue.
- **Port:** REJECT. MacAMP has no library and no remote catalogue; a "cloud" column with no
  cloud is decoration.

### F-21 — Telemetry / registration metrics

- **Source:** `Src/Winamp/metrics.cpp` — `reg_data` blob with `email`, `country`, `sex`,
  `agegroup`, `sendemail` (`:109-186`), assembled into
  `http://client.winamp.com/update/do_im.php?ID=<uid>&ZIP=<country>&EMAIL=<email>&ML=<y|n>&SEX=<M|F|N>&ISUP=<0|1>&OBJS=<diff>&SKIN=<skin>` (`:188-228`), where `<uid>` is a
  persistent anonymous install id stored in `winamp.ini [WinampReg] ID`
  (`Src/Winamp/stats.cpp:133-156`) and `<OBJS>` is a diffed list of installed components
  (`:211-215`). Consent is `config_newverchk2` (`config.h:135`), collected by the
  *Feedback* setup page (`setup/spage_feedback.cpp:61-92`, checkboxes for statistics,
  announcements, email, country, gender) and written to `[WinampReg] RegData2`
  (`spage_feedback.cpp:82-88`).
- **Behavior — and its current state:** the upload is **compiled out**:
  `setup/sjob_register.cpp:37-60` returns `S_OK` unless `config_newverchk2`, and the body is
  inside `#if 0` (`:39-59`). The Feedback page itself is not inserted
  (`setup/setupfactory.cpp:80-82` `// disabled for 5.66`). So in this source the telemetry
  pipeline exists but is dead code, still carrying a consent UI and an INI blob.
- **Port:** REJECT, and record it in the privacy notes: MacAMP ships **no** install id, no
  component inventory, no first-run email/country/gender form. If crash reporting is ever
  added it must be explicit, local-first (write a `.txt`, offer to send), and off by
  default. The only thing worth keeping is the *idea* of a stable anonymous id for update
  check dedupe — and even that should be omitted rather than collected.

### F-22 — Update check

- **Source:** `Src/Winamp/VersionCheck.cpp` (313 lines).
  `CheckVersion(allowedChannel)` (`:188-233`) builds
  `http://client.winamp.com/update/latest-version.php?v=<productver>&ID=<uid>&lang=<lang
  identifier>&osver=<maj.min.build>&allowedchannel=<n>` (`:199-224`) through the Wasabi
  download manager (`:190`). Response is parsed as `<version>\n<message-or-url>`
  (`:60-165`): `strcmp(newVer, curVer)` after space-padding both to 5 chars (`:109-114`);
  an equal version still triggers if the 4th line (`updateNumber`) is newer than
  `config_newverchk3` (`:120-137`) — i.e. silent "build N" releases; if the message starts
  with `http://` it is posted as `IPC_UPDATE_URL` (`:150-153`, handler at
  `wa_ipc.h:2747`), otherwise a `MessageBoxA` yes/no offers `myOpenURL` (`:156-161`).
  Throttle: `config_newverchk = getDay()` on both success and failure (`:168`, `:173`), so
  one check per day, persisted as a **day number**, not a timestamp. Second, related ping:
  `client_session.php?v=<version>` (`:278`) gated on `config_newverchk2` (`:272`), i.e. the
  telemetry consent also controls a "session" ping.
  `config_newverchk`/`_rc`/`_2`/`_3` at `config.h:132-136`. The old
  `Src/Winamp/verchk.cpp` (a `#if 0`-wrapped HTML-scraping check, `:267`
  `/update/latest-version.jhtml?v=`) is DEAD.
- **Port:** PORT-ADAPT (M4) — but only the *policy*, not the endpoint:
  - MacAMP owns its own version manifest (a static JSON on the release host, e.g.
    `https://<host>/macamp/latest.json` → `{version, notes_url, min_os}`), fetched with
    plain HTTPS, **no** install id, no OS build string beyond what the manifest needs.
  - Throttle by wall-clock timestamp (not "day number"), default **weekly**, persisted in
    settings; "check now" in Preferences.
  - Show the result as an in-app panel (GD-SPEC-8), never a modal `MessageBox`, and open
    the release page in the default browser rather than an embedded one.
  - `allowedchannel` (stable/beta) maps cleanly to a `settings.update.channel: {Stable,
    Beta}` enum. Keep it.
- **Verdict:** PORT-ADAPT.

### F-23 — Update UI as an embedded CEF page (service id 505)

- **Source:** `Src/Winamp/updateService.cpp` — `UpdateService : ifc_omservice`,
  `GetId() == 505` (`:112-115`), `GetName` from `IDS_WINAMP_UPDATE` (`:117-121`),
  `GetUrl` returns the URL it was constructed with (`:123-127`), `GetExternal` returns
  **`JSAPI1_GetExternal()`** (`:134-145`), and `Show()` creates an `omBrowser` instance
  (`:32`, `:147-195`) in a popup window. `Src/Winamp/UpdateWindow.cpp` is the *other* half:
  an embedded browser window subclassed into the skin via `IPC_GET_EMBEDIF`
  (`:147`), titled "Winamp Update" (`:154`), with a 1 s timer (`:73`) and a COM object
  accepting `window.external.SetUpdateSize(w,h)` (`BrowserCOM.cpp:23-34`, dispatch ids at
  `:16-21`).
- **Behavior:** the "update available" notification is HTML in a browser, and that HTML is
  handed the **entire JSAPI1 bridge** (`window.external`), i.e. remote content gets script
  access to the player. Also used for Station Info and the online services panes.
- **Port:** REJECT both the page and the bridge. MacAMP: update notices are drawn by
  MacAMP, and any hyperlink goes to `NSWorkspace.open` (system browser). Never expose a
  host capability object to remote content.

### F-24 — Embedded browser for Station Info

- **Source:** `Src/Winamp/Browser.cpp` (367 lines) — a skinnable window whose client area is
  painted with `WADlg_getColor(WADLG_WNDBG)` (`:29`) and whose geometry is persisted in
  `config_si_wx`/`config_si_wy` (`:41-43`); `Src/Winamp/BrowserCOM.cpp` (101 lines) — the
  `IDispatch` implementation. The actual engine is `Src/omBrowser` (Chromium/CEF, 1578-line
  `browser.cpp`, plus `addressEncoder.cpp`, `browserHost.cpp`, `browserFactory.cpp`) with
  service registration through `OBJ_OmBrowser` (`updateService.cpp:32`).
- **Behavior:** a browser control inside the player for station pages/ads/update; skinned
  frame, unskinned content; `window.external` bridge (F-23).
- **Port:** DEFER/REJECT. A WKWebView pane is technically trivial on macOS but MacAMP has
  nothing to put in it (no ads, no station pages), and every use of it in Winamp is a
  security liability. If ever needed: `WKWebView` in a separate window, no JS bridge,
  App Transport Security on, no persistent cookie store.
- **Verdict:** REJECT for 1.0.

---

## 6. Agent and tray

### F-25 — Winamp Agent (`winampa.exe`)

- **Source:** `Src/winampa/Main.cpp` (628 lines), `SYSTRAY.C`, `winampicon.cpp`,
  `WINAMPA.RC`, and `DOFTA.C` — which is **0 bytes**. Plus `Src/Winamp/setup/spage_assoc.cpp:38-57`
  (`IsAgentScheduled`, reads `HKLM\…\Run` `WinampAgent`) and
  `Src/Winamp/options_filetypes.cpp:74,92` (`IDC_CHECK2` = "Enable Winamp Agent").
- **Behavior, precisely:**
  - Single instance by window class (`:568` `FindWindowW(szClassName)` → `ExitProcess`);
    class `"WinampAgentMain"` (`:465`); hidden `WS_EX_TOPMOST|WS_EX_TOOLWINDOW` window
    (`:598`); tray icon via `SYSTRAY.C`, re-added on `TaskbarCreated` (`:573`, `:145-149`).
  - Locates the install by reading `HKCR\Winamp.File\shell\play\command` then
    `…\enqueue\command` (`:505-506`, `queryPath` at `:468-497`), falling back to its own
    directory (`:509-514`).
  - Honours portable/config redirection: reads `paths.ini` `[Winamp] inidir`, `class`,
    `inifile` (`:524-538`) → `wa2ConfigDir`, so the agent works on a portable install and
    can find a `/CLASS=`-renamed window (`:530-532`, used at `:121`).
  - Its own strings come from `winampa.lng`, extracted from the active language pack by
    `winamp.exe` (`:543-544`, loader at `:61-82`).
  - Tray **left click** = "open/foreground Winamp", implemented as
    `SendMessage(winampHwnd, WM_USER+1, 0, WM_LBUTTONUP)` (`:402`); if Winamp is not
    running it `ShellExecuteW`s the exe (`:406`).
  - Tray **right click** = a menu (`:275-395`): "Open Winamp" (default,
    `SetMenuDefaultItem` at `:311`; **Shift** makes "Close" default), "Disable Winamp
    Agent" (deletes `HKLM\…\Run\WinampAgent`, `:409-418`), "Close Winamp Agent", a
    separator, **Audio CD** entries for up to 4 optical drives (volume label or "empty",
    `:317-345`, opened as `"cda://X"` at `:422-427`), and a **Bookmarks** submenu read from
    `winamp.bm8` (ANSI pairs `filename\0title\0`, `:363-382`, opened at `:428-444`).
  - **Not present:** the historical "reclaim file associations" role. `DOFTA.C` is an empty
    file, and the only registry writes in the agent are the `Run` key deletion above. In
    5.66+ the agent is purely a tray launcher for the app, CDs and bookmarks.
- **Port:** the *agent* is a Windows artifact of "one exe, no dock icon"; macOS already has
  the Dock, `open -a`, and LaunchServices. PORT-ADAPT (M2) as **one** preference:
  "Menu bar icon: off / show player controls" plus "open audio CD" and "bookmarks" menu
  entries, implemented as an `NSStatusItem` — which Blood 0.0.25 does **not** expose
  (`blood guide ui` documents a single window, `ui.app.Cmd` variants for fullscreen/quit
  and a multi-window `Runner`; no menu-bar API). So: DEFER the status item behind an FFI
  shim, and in M2 ship only the *settings* that would drive it (`settings.ui.menu_bar:
  bool`). Do not port `winampa` as a second process — a background helper that opens the
  app by posting a private window message has no macOS equivalent worth having.
- **Verdict:** PORT-ADAPT the preferences and the CD/bookmark menu content; REJECT the
  process, the hidden window, and the `WM_USER+1` protocol.

### F-26 — Tray icon plugin (`gen_tray`)

- **Source:** `Src/Plugins/General/gen_tray/TRAYCTL.C` — own INI section `gen_tray` with
  keys `BEN` (enable), `custom`, `on`, `ico_pack`, `ico_pack_safe`
  (`:1485-1520`), tray-icon packs read from `[tray icon pack]` (`:287`), and a deliberate
  cross-process hack: it reads the tray toolbar's window memory to position its popup
  relative to the icon.
- **Behavior:** a second tray icon (distinct from the agent's), with a customizable icon
  pack and its own show/hide; loads early (preload position 4, `gen.cpp:24`).
- **Port:** DEFER (M5). With a `NSStatusItem` shim there should be exactly **one** menu-bar
  item, not two; `gen_tray`'s value is its icon *packs*, which is a theming feature, not a
  function.
- **Verdict:** REJECT the plugin; DEFER icon-pack theming of the single status item.

### F-27 — Global hotkeys (`gen_hotkeys`)

- **Source:** `Src/Plugins/General/gen_hotkeys/` — `HOTKEY.CPP` (`RegisterHotKey`/
  `UnregisterHotKey`/`MOD_*`/`VK_*`), `HotKeyCtl.cpp` (the key-capture control),
  `Configdlg.cpp` (the list UI), `Wacommands.cpp` (the command inventory),
  `accelBlock.cpp`. The **public API** is `wa_hotkeys.h:1-70`: a plugin registers a hotkey by
  first resolving a private IPC id
  (`SendMessage(winamp, WM_WA_IPC, (WPARAM)&"GenHotkeysAdd", IPC_REGISTER_WINAMP_IPCMESSAGE)`,
  `:7-10`), then posting a `genHotkeysAddStruct` (`:39-51`: `name`, `flags`, `uMsg`,
  `wParam`, `lParam`, `id`, `wnd`, `extended[6]`) with flags
  `HKF_BRING_TO_FRONT 0x1`, `HKF_HWND_WPARAM 0x2`, `HKF_COPY 0x4`, `HKF_PLPOS_WPARAM 0x8`,
  `HKF_ISPLAYING_WL 0x10`, `HKF_SHOWHIDE 0x20`, `HKF_NOSENDMSG 0x40`, `HKF_COPYW 0x80`,
  `HKF_UNICODE_NAME 0x100`, `HKF_DISABLED 0x80000000` (`:22-36`). `api__gen_hotkeys.h` is a
  12-line shim that exists only to pull in `WASABI_API_APP`.
- **Behavior:** global (system-wide) hotkeys; the interesting part is that other plugins and
  the modern skin can *add* commands to the hotkey list at runtime, with the `id` string as
  the stable identity (`:44` "unique string to identify this command - case insensitive").
- **Port:** PORT-ADAPT (M2) as **local** keybindings plus, optionally, `⌘`-based
  app-level shortcuts. Blood exposes `v.key(ui.KeyIn, ui.Mods, msg)` (used throughout
  `app/panels.blood`, e.g. `:414-416` `Escape`, `⌘W`), so a data-driven keymap is a direct
  fit:
  ```
  pub struct Binding { pub id: str, pub key: ui.KeyIn, pub mods: ui.Mods, pub msg: macamp.Msg }
  ```
  persisted as settings, with `id` exactly like `genHotkeysAddStruct::id` so a plugin can
  contribute bindings. No `RegisterHotKey`: system-wide interception on macOS requires
  Accessibility permission and is a DEFER (M5) at best.
- **Verdict:** PORT-ADAPT (local keymap). Global hotkeys: DEFER.

---

## 7. File associations

Winamp's association model is more interesting than "write a registry key": it keeps a
**family ProgID per extension**, asks the OS who the *effective* default is, and lets input
plugins declare the families.

### F-28/F-29 — The association writer and per-extension state

- **Source:** `Src/Winamp/registry.cpp` (251 lines) and `Src/Winamp/Config.cpp:690-907`.
  ProgID constants live in `Src/Winamp/config.h:16-34`:
  `WINAMP_FILE "Winamp.File"`, `WINAMP_PLAYLIST "Winamp.PlayList"`,
  `WINAMP_SKINZIP "Winamp.SkinZip"`, `WINAMP_LANGZIP "Winamp.LangZip"`,
  `WINAMP_PLAY "Winamp.Play"`, `WINAMP_ENQUEUE "Winamp.Enqueue"`,
  `WINAMP_BOOKMARK "Winamp.Bookmark"` — all prefixed by the compile-time
  `REGISTRY_PREFIX` (`:14-15`), which is how OEM builds renamed everything.
- **`config_setup_filetype(progid, name, use_fallback)` (`registry.cpp:83-110`)** registers
  the ProgID and its four shell verbs (`:92-104`):
  | Verb | Command |
  |---|---|
  | `Play` (and the empty default `open`) | `"<winamp.exe>" "%1"` |
  | `Enqueue` | `"<winamp.exe>" /ADD "%1"` |
  | `ListBookmark` | `"<winamp.exe>" /BOOKMARK "%1"` |

  plus drop-target CLSIDs `{46986115-84D6-459c-8F95-52DD653E532E}` (open) and
  `{77A366BA-2BE4-4a1e-9263-7734AA3E99A2}` (enqueue) (`:95-101`, `:129-131`).
- **`config_setup_filetypes(mode)` (`:112-174`)** does the whole family: Winamp.File,
  Winamp.PlayList (with icon `config_whichicon2`), Winamp.SkinZip (verb `Install`),
  Winamp.LangZip (verb `Install`), MIME types `interface/x-winamp-skin` (.wsz) and
  `interface/x-winamp-lang` (.wlz) (`:161-162`). The `winamp://` protocol registration is
  present but **commented out** (`:164-167`) — a leftover.
- **`config_register(ext, reg)` (`Config.cpp:799-907`)** registers one extension:
  - refuses `exe`, `dll`, and image types (`allowed_extension`, `:786-797`, images gated on
    `config_block_img`);
  - picks the family: playlists → `Winamp.PlayList`, `wsz/wal/wpz` → `Winamp.SkinZip`,
    `wlz` → `Winamp.LangZip`, otherwise asks the *input plugin* for a family name via
    `in_get_extended_fileinfoW(L"Winamp.File.<ext>", L"family", …)` (`:817-828`) and falls
    back to `Winamp.File`;
  - registers MIME types for `asx`, `wal`, `wsz`, `wlz`, `pls`, `wma`, `m3u`, `mp3`
    (`:830-887`) — note multiple aliases per type (`audio/x-mpeg`, `audio/mp3`,
    `audio/mpeg`, …), with `nsonly=1` for the ones that should not steal the default;
  - finally `RegisterType(".ext", familyProgID, app_name)` (`:889-893`), and on unregister
    deliberately **never** removes the generic `Winamp.File` (`:896-902`).
- **State is queried, not stored.** `config_isregistered(ext)` (`Config.cpp:690-784`) asks
  the OS: Windows 8+ `IApplicationAssociationRegistration::QueryCurrentDefault(…,
  AT_FILEEXTENSION, AL_EFFECTIVE, …)` (`:704-742`), Vista `QueryAppIsDefault` (`:743-764`),
  XP reads `HKCR\.ext`'s default value and compares against the four family ProgIDs
  (`:765-781`). `config_no_registry` disables the whole subsystem (`:695`, `:802`, `:911`).
- **`config_extlist`** — the persisted list of extensions the user ticked, stored as a
  **colon-separated** string (`spage_assoc.cpp:207-224`: the loop appends `L':'` between
  entries at `:216`, then `_w_sW("config_extlist", ext_list)` at `:224`). Read back in
  `registry.cpp:198` (`_r_sW`), `cmdline.cpp:149`/`:336`, and
  `options_filetypes.cpp:279` (written on Apply). `_reg_associated_filetypes(force)`
  (`registry.cpp:193-240`) re-registers every listed extension when `force` is set, on a
  worker thread (`RegisterThread`, `:240-249`) — this is the "check associations at
  startup" path.
- **Port:** PORT-ADAPT. macOS has no writable association table; the equivalents are:
  | Winamp concept | macOS mechanism |
  |---|---|
  | `Winamp.File` ProgID + verbs | `CFBundleDocumentTypes` with `LSItemContentTypes`, `CFBundleTypeRole: Viewer` |
  | `Play` / `Enqueue` / `ListBookmark` verbs | one document type + `application:openURLs:`; "enqueue" becomes a modifier (`⌥`-open) or a Settings choice ("Opening a file: play / enqueue") |
  | `.wsz`/`.wlz` `Install` verb | a separate `CFBundleDocumentTypes` entry that imports the file |
  | "Set as default" | `LSSetDefaultRoleHandlerForContentType` (needs user confirmation on modern macOS) or simply `NSWorkspace` + a "Open Settings → Default Apps" deep link |
  | Per-extension checkboxes | **REJECT the UI**: macOS decides per-UTI, the user decides in System Settings, and pretending otherwise is a lie. Ship a read-only list ("MacAMP can open: mp3, flac, …") plus a single "Set MacAMP as default for audio" button that calls LaunchServices for the audio UTIs. |

  Concrete M2 plan: `app/assoc.blood` with
  `pub struct AssocEntry { pub uti: str, pub ext: str, pub kind: AssocKind }`
  (`Audio`, `Playlist`, `Skin`, `Language`), a static table built from the decoder's
  supported extensions (mirrors `FileExtensions`), `fn is_default(uti) -> bool` via
  `LSCopyDefaultRoleHandlerForContentType` (FFI), and `fn set_default(uti)`. Persist
  nothing: the OS is the source of truth, exactly like `config_isregistered`.
- **Verdict:** PORT-ADAPT (read-only list + one "set default" action).

### F-30 — File Types preferences page

- **Source:** `Src/Winamp/options_filetypes.cpp` (459 lines): icon-index sliders 0-12 for
  file and playlist icons (`:94-99`), "Enable file associations" (`IDC_CHECK1`, `:27-28`,
  `:90`), "Enable Winamp Agent" (`IDC_CHECK2`, `:92`), "Enqueue files on double click"
  (`IDC_ADDFILES`, `:100`), "Show Winamp in folder context menus" (`:101`), "Use Winamp as
  the default CD player" (`:102`), "Check associations at startup"
  (`config_check_ft_startup`, `:103`), Select all / Select none, Restart, and a
  "Set Winamp as the default program" link (`IDC_SET_DEF_PROGRAM`, `:86-87`). The extension
  list is a checkbox tree built by `spage_assoc.cpp`'s `BuildExtensionString`
  (`spage_assoc.cpp:250-330`), i.e. the same widget as the setup page.
- **Port:** fold into Settings → File Types (GD-SPEC-6). Keep: enqueue-on-open toggle, the
  read-only extension list grouped Audio / Playlist / Skins / Languages. Drop: icon index
  sliders, "agent", "context menus", "CD player", "check at startup".
- **Verdict:** PORT (reduced).

---

## 8. Installer and first-run setup

Two completely different things share the word "setup" in Winamp.

### F-31 — The NSIS installer

- **Source:** `Src/installer/winamp/` (NSIS project, `main.nsi` 482 lines, plus
  `branding.nsh`, `descriptionTable.nsh`, `express_mode.nsh`, `parameters.nsh`,
  `sections/`, `pages/`, `languages/`, `uninstall/`), shared UI in `Src/installer/shared/`,
  and `Src/installer/SDK/WA5.9_SDK.exe` + one `.nsh` per sample for the plugin SDK
  installer.
- **Behavior:** a Windows installer with express/custom modes, per-component sections,
  language selection, and uninstall. It also drops the prebuilt plugins listed in §3.
- **Port:** REJECT. macOS distribution is a signed, notarized `.app` in a DMG (or a `.pkg`
  for the helper/agent case that does not exist here). The only thing to carry over is the
  *component* idea: the first-run wizard must offer the same three choices the installer
  offers — file types, skin, and (formerly) telemetry.
- **Verdict:** REJECT.

### F-32 — The in-app setup wizard (first run, and Preferences → Setup)

- **Source:** `Src/Winamp/setup/setup.cpp` (the wizard frame: `InsertPage` `:127`,
  page list and navigation `:499-641`, page-name lookup `:730`), `setupfactory.cpp`
  (`Setup_RegisterDefault` `:57-92`), the pages `spage_skin.cpp`, `spage_assoc.cpp`,
  `spage_lang.cpp`, `spage_connect.cpp`, `spage_feedback.cpp`, and the job
  `sjob_register.cpp`. Resources: `Src/Winamp/setup/setup.rc`.
- **Behavior — only two pages are live:**

  ```c
  // setupfactory.cpp:57-92
  pp = new setup_page_skin();      // :71-72   "Choose a skin"
  pp = new setup_page_connect();   // :74-75   COMMENTED OUT
  pp = new setup_page_assoc();     // :77-78   "File types"
  pp = new setup_page_feedback();  // :80-82   COMMENTED OUT ("disabled for 5.66")
  pj = new setup_job_register();   // :84-85   metrics upload job (its body is #if 0)
  ```

  Language (`spage_lang.cpp`) is also not inserted. So the modern first-run experience is:
  **pick a skin → pick file types → done**, plus an optional "setup" page reachable later
  from Preferences (the `Setup` prefs node, id 0, is the same service).
- **Also:** the wizard is an extension point — `Setup_RegisterPlugins` (`setupfactory.cpp:94-129`)
  loads every `GEN_*.DLL` and calls an exported `RegisterSetup(HINSTANCE, api_service*)`
  (`:113-114`) so a general plugin can insert its own setup page. That is how the media
  library adds its "choose library folders" step.
- **Port:** PORT-ADAPT (M2). A first-run **panel** in the same 275 px classic idiom (see
  GD-SPEC-7) with exactly two steps, both skippable:
  1. **Welcome / files** — one line of prose, the audio-extension list, and a single
     "Open audio files with MacAMP" toggle that calls LaunchServices.
  2. **Look** — the classic skin (fixed) with a note that vector skins are the only skins;
     no skin browser until there is more than one skin.
  Persist `settings.onboarded = true` and never show it again; a "Run setup again" button in
  Settings re-opens the same panel. The `RegisterSetup` extension point becomes a
  `PrefsSection` contribution (F-15) — do not invent a second one.
- **Verdict:** PORT-ADAPT.

### F-33 — (see above) plugin-contributed setup pages

- **Source:** `setupfactory.cpp:94-129`.
- **Port:** DEFER to M3, as `PrefsPage` contributions — one mechanism for both
  "Preferences page" and "setup step".
- **Verdict:** DEFER.

---

## 9. Localization

### F-34 — Language packs and the `Language` service

- **Source:** `Src/Winamp/language.h` (80 lines) + `Src/Winamp/lang.cpp` (1135 lines), with
  the service interface coming from `Src/Agave/Language/api_language.h`.
- **Behavior — the model is "resource DLL substitution", not string tables:**
  - A language pack is a **zip** (`.wlz`, also accepted as `.zip`, `lang.cpp:712`) whose
    entries are `<module>.lng` files — one per binary (`winamp.lng`, `gen_ml.lng`,
    `omBrowser.lng`, `ml_online.lng`, …). `load_extra_lng` (`lang.cpp:645-699`) enumerates
    `*.lng` (`:659`), loads each with
    `LoadLibraryExW(…, LOAD_LIBRARY_AS_IMAGE_RESOURCE | LOAD_LIBRARY_AS_DATAFILE)` (`:678`),
    falling back to plain `LoadLibraryW` (`:680`); two modules are forced to the plain load
    because they need real code/DLLs (`omBrowser.lng`, `ml_online.lng`, `:672-678`).
  - The pack is **extracted to a temp directory** first (`extract_wlz_to_dir`,
    `lang.cpp:704-…`, `GetTempFileNameW(buf, L"WLZ", …)` `:732`, `LANGDIR` `:715`), with
    crash cleanup at `:629`.
  - Lookup is by **(module, string id)** with the original module as fallback:
    `Language::GetString(hinst, owner, uID, …)` / `GetStringW` (`language.h:12-13`),
    `GetStringFromGUID(W)` for services that only know a GUID (`:14-15`),
    `FindDllHandleByGUID/String` (`:17-19`), `StartLanguageSupport(hinstance, guid)` (`:20`).
  - Whole dialogs and menus are loaded from the localized module:
    `CreateLDialogParam(W)`, `LDialogBoxParam(W)` (`language.h:26-29`), `LoadLMenu(W)`
    (`:31-32`), `LoadAccelerators(W)` (`:34-35`), `LoadResourceFromFile(W)` (`:37-38`).
    This is why a language pack must match the **resource ids** of the build it was made
    for — the "Unable to load the selected preference page / obtain an updated language
    pack from its author" error dialog exists precisely for the mismatch case
    (`Winamp.rc:973-979`).
  - Numeric formatting is separate: `UseUserNumericLocale()`, `Get_C_NumericLocale()`
    (`:40-41`), `FormattedSizeString` (`:43`).
  - Identity: `GetLanguageIdentifier(LANG_IDENT_STR)` (`:22`, implemented `lang.cpp:382-…`)
    returns e.g. `en-US`, and is used in the update URL (`VersionCheck.cpp:206-208`) and to
    pick `CddbLang<code>.dll` (`GracenoteApi.cpp:104`).
  - A hash-based "did the strings change?" remap exists but is **dead code**: the whole
    `ReadHashFileDetails`/`GetImageHashData`/`CheckLangThread` block is inside `#if 0`
    (`lang.cpp:40-230`). Do not port it.
- **Port:** PORT-ADAPT (M4). The resource-DLL trick has no macOS analogue; the honest
  version is **catalogs**:
  - `locales/en.json`, `locales/de.json`, … each a flat `{"prefs.general.title": "…"}`
    map, loaded with `std.json.decode<Map>`; a missing key falls back to `en`.
  - All UI strings in MacAMP currently live inline in `app/panels.blood`, `app/ui.blood`,
    `app/skin_main.blood`. Port plan: introduce `loc(key) -> str` in `app/loc.blood` with a
    `Locale` struct in `State`, and replace literals page by page (help panel first — it has
    the most prose). No restructuring beyond string extraction.
  - Language packs are **files in a folder**, not DLLs: `~/Library/Application Support/
    MacAMP/locales/<code>.json`; the Settings list enumerates that folder (mirrors
    `lang.cpp`'s `LANGDIR` scan). A malformed pack is skipped and listed as unavailable —
    the analogue of the "updated language pack" dialog.
  - Do **not** implement per-binary namespaces (`winamp.lng` vs `gen_ml.lng`). One catalog
    per language, keys namespaced by area (`prefs.`, `pl.`, `plugin.<name>.`).
- **Verdict:** PORT-ADAPT (JSON catalogs, key fallback).

### F-35 — Localization preferences page

- **Source:** `Src/Winamp/options_lang.cpp` (600+ lines): a listbox `IDC_SELBOX` of installed
  packs (`:435-484`), the current identifier shown in `IDC_LANG_ID_STR` (`:446`),
  the language folder in `IDC_CHDIR` (`:452`), a "restart needed" banner
  (`IDC_LANG_RESTART_TEXT`, `:215-219`), and two checkboxes: "show language pack in menu"
  (`config_wlz_menu`, `:455`, `config.h:79`) and "prompt to install when opening a .wlz"
  (`config_wlz_prompt`, `:456`, `config.h:81`). Right-click on a row = rename (`:550-556`)
  or delete (`:555`), both implemented as file operations on disk. Selecting a pack writes
  `config_langpack` and offers `IPC_RESTARTWINAMP` (`:226-236`).
- **Port:** PORT (M2/M4). One list, one checkbox ("restart to apply" is macOS-normal for
  language changes). Skip rename/delete of packs — Finder does that better.
- **Verdict:** PORT (reduced).

### F-36 — Text direction

- **Source:** `Src/Winamp/config.h:72-77` — `config_pe_fontsize` (default 12),
  `config_pe_direction` with `PE_DIRECTION_AUTO 0`, `_LTR 1`, `_RTL 2` (default LTR).
- **Port:** PORT (M4) as `settings.ui.text_direction: {Auto, Ltr, Rtl}` plus a font size.
  MacAMP draws with `ui.Font.sized(9.0, ui.FACE_MONO)` everywhere (e.g.
  `app/panels.blood:367`), so a global font-size setting means threading a scale factor
  through the panel code — cheap, but touches every `sized()` call.
- **Verdict:** PORT, low priority.

---

## 10. The timer service

### F-37 — Multiplexed timer (`WASABI_API_TIMER`)

- **Source:** `Src/timer/` — `api.h` (the `#define WASABI_API_TIMER timer_svc` shim, 17
  lines), `timerapi.h:7-19` (`TimerApi : timer_api` with `timer_add(TimerClient*, intptr_t
  id, int ms)` and `timer_remove(TimerClient*, TimerToken)`), `timermul.h:14-40` (the wheel:
  `MAX_TIMER_DELAY 1000`, `LOW_RES_DIV 4` → 250 ms low-resolution slice, `DEF_RES 20` ms,
  `RESOLUTION_CHECK_DELAY 1000`), `timermul.cpp:140` (one `SetTimer(NULL, 0, newresolution,
  timerMultiplexerServerProc)` for **all** timers), `:162-200` (slice arithmetic and the
  low-precision call every `MAX_TIMER_DELAY/LOW_RES_DIV`), `stimer.cpp:22-51`
  (a self-rescheduling single timer, `timerclient_setTimer`/`killTimer`), `tmultiplex.cpp`,
  and `ScriptFactory.cpp`/`ScriptObjectService.cpp` which expose the timer to maki scripts.
- **Behavior:** one OS timer drives everything; subscribers register a delay and a callback
  receiving `(data, skip, mssincelast)` — i.e. the timer tells you how much time actually
  elapsed and how many ticks were skipped, so animation can catch up instead of drifting.
  Resolution adapts to a UI-options config item (`DEF_RES 20`).
- **Port:** MacAMP already has the right primitive — the 83 ms `Msg.Tick`
  (`app/main.blood:50`, documented as "the 83 ms tick"; `Told.Levels` arrives on it). The
  portable lesson is the **catch-up contract**: pass elapsed time, not a tick count. Concretely
  (M1), `app/tick.blood`:
  ```
  pub struct Clock { pub last_ms: u64, pub acc_ms: u64, pub target_ms: u64 }
  pub fn advance(mut c: Clock, now_ms: u64) -> u64   // returns elapsed, ≥0, clamped
  ```
  Consumers (marquee at `app/state.blood:97`, spectrum animation, `visuals.blood`) take
  `elapsed` so a dropped frame does not slow the animation. No multiplexer needed: one
  window, one tick.
- **Verdict:** PORT (the elapsed-time contract), REJECT (the multiplexer).

---

## 11. Preference persistence

This is the part MacAMP is missing entirely: there is **no** settings file today. A grep of
the app for `Application Support`, `settings`, `config` finds only the plugin registry path
constant (`plugins/registry.blood:46`).

### F-39 — `winamp.ini`, one flat file, typed accessors

- **Source:** `Src/Winamp/Config.cpp` — `save_config`/`load_config` and the accessor family:
  `_r_i(name, def)` `:125`, `_w_i(name, d)` `:133`, `_r_s(name, buf, len)` `:142`,
  `_r_sW` `:155`, `_w_s` `:166`, `_w_sW` `:173`. Every preference is a global variable
  declared in `Src/Winamp/config.h` with a default:
  `CONFIG_EXT unsigned char config_volume DEF_VAL(200), config_easymove DEF_VAL(1);`
  (`:112`) — 188 lines of them, `CONFIG_EXT`/`DEF_VAL` swapped by `CONFIG_IMPL` so exactly
  one translation unit owns the storage (`config.h:4-12`).
- **Behavior:** flat `[section] key=value` INI, written on exit; defaults compile into the
  binary; a missing key means "default", never an error. Paths are resolved at startup into
  globals: `PROGDIR`, `CONFIGDIR`, `SHAREDDIR`, `INI_FILE`, `INI_FILEA`, `PLUGINDIR`,
  `SYSPLUGINDIR`, `VISDIR`, `DSPDIR`, `SKINDIR`, `LANGDIR`, `M3U_FILE`, `BOOKMARKFILE`
  (`config.h:43-70`).
- **Key families MacAMP should mirror** (verified names, with defaults):

  | Group | Keys (`config.h` line) |
  |---|---|
  | Paths | `PROGDIR`(48), `CONFIGDIR`(46), `PLUGINDIR`(58), `VISDIR`(61), `DSPDIR`(62), `SKINDIR`(63), `LANGDIR`(69) |
  | Audio/UI | `config_volume` 200 (112), `config_pan` (113), `config_aot` (110), `config_shuffle`/`config_repeat` (111), `config_timeleftmode` (115), `config_dsize` (114) |
  | Skins | `config_skin` (138), `config_randskin` (130), `config_skin_prompt` (80) |
  | Plugins | `config_outname "out_ds.dll"` (91), `config_visplugin_name`/`_num`/`_priority` 2/`_autoexec` (86-87), `config_dspplugin_name`/`_num` (92-93), `config_disvis` (102), `config_no_visseh` (173) |
  | Localization | `config_langpack`, `config_langpack2`, `lang_directory` (78), `config_wlz_menu` (79), `config_wlz_prompt` 1 (81), `config_pe_fontsize` 12 (73), `config_pe_direction` (77) |
  | Associations | `config_whichicon`/`config_whichicon2` 1/1 (99), `config_addtolist` (99), `config_check_ft_startup`, `config_extlist` (`registry.cpp:198`), `config_no_registry` |
  | Update/telemetry | `config_newverchk` 1 (132), `config_newverchk_rc` (133), `config_newverchk2` 1 (135), `config_newverchk3` (136) |
  | Window geometry | `config_wx` 26 / `config_wy` 29 (108), `config_eq_wx/wy/open` (119), `config_pe_wx/wy/width/height/open` 275×116 (120-121) |
  | Misc | `config_utf8` 1 (42), `config_priority` 1 (97), `config_ttips` 1 (97), `config_minst` (95) |

  Window geometry is the notable one for port parity: the classic playlist editor defaults
  to **275×116** (`config.h:120-121`) — the same box MacAMP's main window uses
  (`app/skin_main.blood:5`).
- **Port (M1) — the whole persistence layer, concretely:**
  1. `app/settings.blood`:
     ```
     @derive(std.Json) pub struct Settings {
         pub version: u64 = 1
         pub volume: f64 = 0.7
         pub muted: bool = false
         pub shuffle: bool = false
         pub repeat: bool = false
         pub eq_enabled: bool = true
         pub eq: [f64; 10] = [0.0; 10]
         pub preamp: f64 = 0.0
         pub visual: u64 = 0          // VisualMode ordinal
         pub window_x: f32 = 100.0
         pub window_y: f32 = 100.0
         pub output: u64 = 0          // OutputKind ordinal
         pub locale: str = ""
         pub text_direction: u64 = 0
         pub update_channel: u64 = 0
         pub last_update_check_ms: u64 = 0
         pub onboarded: bool = false
         pub plugins: Vec<PluginPrefs> = []
     }
     @derive(std.Json) pub struct PluginPrefs { pub name: str, pub json: str }
     ```
  2. Path: `~/Library/Application Support/MacAMP/settings.json`, directory created with
     `std.sys.Fs.make_dir_all`, read with `std.sys.Fs.read_text` + `std.json.decode<Settings>`,
     written with `std.json.encode_pretty` + `std.sys.write_text` (all verified present in
     `blood guide std`).
  3. **Atomic write**: write `settings.json.tmp`, then rename — `std.sys.Fs` exposes
     `write`, `exists`, `make_dir_all`, `open`/`close` but the guide documents no rename, so
     either (a) write-then-`std.os.Fd`-based replace via FFI, or (b) accept
     write-in-place with a `.bak` copy made first. **Decide at implementation time and
     record it**; do not silently write in place.
  4. **Failure policy**: a missing file = defaults; a corrupt file = rename to
     `settings.json.bad-<n>`, log to stderr, continue with defaults, and surface one
     non-blocking message. Never fail to launch because of settings.
  5. **Migration**: `version: u64` in the document, a `migrate(old) -> Settings` chain. This
     is the replacement for Winamp's "key exists or use default" implicit migration, and it
     must exist from the first release — retrofitting it later is how settings get lost.
  6. Save policy: write on **exit** and on any change that is expensive to lose (volume,
     EQ, window position) with a 1 s debounce; not on every tick. Winamp writes once at exit
     and loses everything on a crash; MacAMP should be strictly better.
- **Verdict:** PORT-ADAPT (JSON, atomic, versioned).

### F-40 — Portable mode / config redirection

- **Source:** `paths.ini` next to the exe, `[Winamp] inidir`, `class`, `inifile`
  (`Src/winampa/Main.cpp:522-540`); `config_no_registry` (`Config.cpp:695`), and the
  `_r_s("config_extlist")` indirection. Winamp's portable mode = "INIs live next to the exe,
  registry untouched".
- **Port:** DEFER (M4). The macOS equivalent is a `MACAMP_CONFIG_DIR` environment variable
  honoured by the settings path resolver (useful for tests and for a USB stick install).
  Cheap to add, easy to add later, so not M1.
- **Verdict:** DEFER.

### F-41 — Per-plugin private settings

- **Source:** `gen_tray` keeps its own section (`TRAYCTL.C:1485-1520`, keys `BEN`, `custom`,
  `on`, `ico_pack`, `ico_pack_safe`); `gen_hotkeys` keeps its hotkey table; each plugin
  writes into the *same* `winamp.ini` under its own section name (`PLUGIN_NAME`).
- **Port:** PORT (M3). `PluginPrefs { name, json }` above gives each plugin a private
  JSON blob inside the one settings file, keyed by the manifest name — the direct analogue
  of an INI section, with no file handle per plugin. Plugin code never touches
  `settings.json` directly; it goes through `PrefsHandle`.
- **Verdict:** PORT.

### F-42 — Crash reporter (`gen_crasher`) and its feedback channel

- **Source:** `Src/Plugins/General/gen_crasher/` — preload #1 (`gen.cpp:21`), so it installs
  its exception handler before anything else. Files: `ExceptionHandler.cpp` (vectored
  handler + `minidump.h`), `crashDlg.cpp` (the crash UI), `configDlg.cpp` +
  `smtpDlg.cpp` (delivery settings), `settings.cpp` (persistence), and a **nested project**
  `feedback/` (`feedback.sln`, `main.cpp`, `operations.cpp`, `silent.cpp`, `xzip/`,
  `manifest.xml`, `email/SendEmail.cpp`).
- **Behavior:** on a crash it writes a minidump, zips it (`feedback/xzip`), and offers to
  send it either through the user's mail client (MAPI) or through an SMTP server the user
  configures in the plugin's Preferences (`sendBySMTP` / `sendByClient`,
  `settings.smtpServer`, `smtpPort` default 25, `smtpUser`, `smtpPwd`, `smtpAddress` — 
  `settings.cpp:9-24`). The destination defaults to **`bug@winamp.com`**
  (`settings.cpp:80`, reset at `:169`). So the crash channel is an SMTP email to Nullsoft,
  with credentials stored in the plugin's own config.
- **Port:** REJECT. On macOS the OS already writes crash reports
  (`~/Library/Logs/DiagnosticReports`); a third-party handler adds risk and a credential
  store for an address that is not ours. If MacAMP ever wants crash reports: a local
  `.ips` pointer in About → "Reveal crash logs", plus an optional "copy diagnostics to
  clipboard". Never an SMTP client, never `bug@winamp.com`.
- **Verdict:** REJECT.

### F-43 — JSAPI bridge into web content

- **Source:** `UpdateService::GetExternal` returns `JSAPI1_GetExternal()`
  (`updateService.cpp:134-145`), i.e. every page loaded by the update/online service gets
  the full scripting bridge as `window.external`.
- **Port:** REJECT (see F-23). Never expose host capabilities to remote content.

---

## 12. Graphic design specification

All geometry below is in **points at 1×**, and is directly comparable to the Winamp
`.rc` numbers because MacAMP renders its classic skin at native 1× (`ui.Box.fixed(275.0,
116.0)`, `app/skin_main.blood:5`). Decision, stated once: **1 Winamp dialog unit (DLU) is
used as 1 pt** in this spec. That makes the Preferences window 386×256 pt — the right size
for a macOS utility window — and lets every control rect be checked against
`Src/Winamp/Winamp.rc` line for line. Where a Winamp measurement is clearly a bitmap-era
artifact (13 pt buttons, 8 pt list rows), the MacAMP token wins and the deviation is called
out.

### GD-SPEC-0 — Shared visual tokens

Source of truth in MacAMP today: inline styles in `app/panels.blood` (chrome `43,43,60`;
rim `90,90,110`; overlay bg `20,20,31`; green `0,255,0`; list blue `0,0,188`;
selected-inactive `120,130,138`; error red `255,80,80`; `ui.Font.sized(8.0, ui.FACE_MONO)`).
Winamp's defaults come from `Src/Winamp/wa_dlg.h:164-190` (`wadlg_defcolors`, the 24
`WADLG_*` slots) and are read at runtime from the `gen.bmp` colour strip
(`wa_dlg.h:215-251`: colour *i* at pixel `x = 48 + 2*i`, `y = 0`; "is this a valid strip?"
probe at `x=111,y=0`; `RGB(0,198,255)` is treated as "no colour").

| Token | MacAMP value (use) | Winamp default | Notes |
|---|---|---|---|
| `chrome` | `srgb(43,43,60)` | `WNDBG 36,36,60` | 7/60 lighter; matches MacAMP panels — keep MacAMP |
| `rim` | `srgb(90,90,110)` | `SCROLLBAR_INV_BG 78,88,110` | 1 pt border everywhere |
| `well` | `srgb(0,0,0)` | `ITEMBG 0,0,0` | list/dialog background |
| `ink` | `srgb(0,255,0)` | `ITEMFG 0,255,0` | body text in wells |
| `ink_bright` | `srgb(255,255,255)` | `WNDFG 255,255,255` | titles, selected text |
| `sel` | `srgb(0,0,188)` | `SELCOLOR 0,0,198` | selection bar (MacAMP's 188 is already in `pl_panel`) |
| `sel_inactive` | `srgb(120,130,138)` | computed `(SELCOLOR/2)+(WNDBG/2)` (`wa_dlg.h:233-235`) | precomputed, no blending at draw time |
| `hilite` | `srgb(132,148,165)` | `HILITE` | focus ring / hover |
| `error` | `srgb(255,80,80)` | — | MacAMP addition |
| `press` | `srgb(0,120,80)` | `BUTTONFG 57,56,66` pressed cell | MacAMP's pressed states already use this |
| type | `ui.Font.sized(8.0, ui.FACE_MONO)` body, `9.0` for prose, `7.0` for readouts | 8 pt MS Shell Dlg | keep mono: it is the skin's voice |

Rules:
- No anti-aliased greys, no shadows, no rounded corners: 1 pt borders on a 43/60 field, the
  same as `path_panel` (`app/panels.blood:355-365`).
- Every scrollable list uses `well` background, `ink` text, `sel`/`sel_inactive` selection,
  and rows of **19 pt** (the playlist's existing row height, `app/panels.blood:263`), because
  a 275-wide window at 8 pt mono reads best at that density. Winamp used ~13 pt rows in a
  260-wide listbox; the extra 6 pt is the one deliberate deviation and it applies everywhere.
- Every button is **14 pt tall** (`classic_button`, `app/ui.blood:503`), not Winamp's 13 DLU.
- Keyboard: `Esc` closes the surface, `⌘W` closes the window, `Tab`/`↑`/`↓` move in lists,
  `Return` activates the default button. These already exist in the app
  (`app/panels.blood:414-416`).

### GD-SPEC-1 — Preferences window (frame)

Reference: `Winamp.rc:178-186` (`IDD_NEWPREFS`, 386×256, tree 99×229 at 5,5, Close 99×13 at
5,238, page host 272×246 at 110,5); `Options.cpp:604` creates it from `IDD_NEWPREFS`;
page ids and sections from `Options.cpp:300-500` and `wa_ipc.h:897-914`.

```
┌────────────────────────────── 386 × 256 ──────────────────────────────┐
│ ┌──────────────┐ ┌──────────────────────────────────────────────────┐ │
│ │  tree        │ │  page host                                       │ │
│ │  99 × 229    │ │  272 × 246                                       │ │
│ │  (5,5)       │ │  (110,5)                                         │ │
│ │              │ │                                                  │ │
│ │              │ │                                                  │ │
│ └──────────────┘ └──────────────────────────────────────────────────┘ │
│ ┌──────────────┐                                                      │
│ │   Close      │  99 × 13  (5,238)                                    │
│ └──────────────┘                                                      │
└───────────────────────────────────────────────────────────────────────┘
```

| Element | Rect (pt) | Style |
|---|---|---|
| window | 386×256, non-resizable | title "MacAMP Preferences"; 14 pt titlebar drawn by `paint_titlebar` if skinned, native otherwise |
| tree | x5 y5 w99 h229 | `well` bg, `ink` text, no expand glyphs (all sections open), 19 pt rows, selected row `sel` |
| Close | x5 y238 w99 h14 | default button (Return), `chrome` bg + 1 pt `rim`, `ink_bright` label |
| page host | x110 y5 w272 h246 | `chrome` bg, 1 pt `rim`, pages drawn inside with 6 pt inner padding |

Interaction: selecting a tree row swaps the page in place (no animation, no cross-fade).
Window position is remembered per-window in settings (`prefs_x/prefs_y`), default centred on
the main window. `⌘,` opens it (macOS convention, not Winamp's `Ctrl+P`; keep `Ctrl+P` as an
alias only if a keymap feature ships).

Blood plan: `Msg.OpenPrefs` / `Msg.ClosePrefs` in `app/main.blood`, a `PrefsState` field in
`State`, and `app/prefs.blood` drawing the frame; the window itself via
`ui.app.Runner.open<WinId, Msg>()` (`blood guide ui`: "Multi-window: `ui.app.Runner.open`",
`r.next(mut state, shell, draw, update)`), so Preferences is a real second window rather
than a 275×116 overlay. If Runner proves awkward in M2, ship it as a full-window overlay on
the main window (`overlay: true, blocks_input: true`) and revisit — the layout above is
identical either way.

### GD-SPEC-2 — Preferences tree contents

Reference: page ids and sections in `Options.cpp:300-500`; plugin page injection points
`wa_ipc.h:905-910` (`0` General, `1` Plug-ins, `2` Skins, `6` Media Library).
MacAMP ships a **shorter** tree — the goal is the *shape*, not the census.

```
General
  Playback            (was: Playback, id 42)
  Titles              (id 21)  — title format string
File Types            (id 1)
Plug-ins
  Input               (id 31)
  Output              (id 32)
  Visualization       (id 33)
  DSP/Effect          (id 34)
  General purpose     (id 35)
Localization          (id 25)
Settings
  Advanced            (safe mode, config folder, reset)
```

Rules: one level of nesting, bold section rows, no icons (classic skin has no icon set for
these), `19 pt` rows. A plugin-contributed page (`PrefsPage.section`) appears under
Plug-ins (default) or General; a section with no pages is hidden rather than shown empty.

### GD-SPEC-3 — Plug-in pages (Input / Output / Visualization / DSP / General)

Reference: `Winamp.rc:288-359` — all five pages are 272×246 and share one skeleton. Verified
rects (DLU, reused as pt):

| Element | Rect | Input | Output | Vis | DSP | General |
|---|---|---|---|---|---|---|
| group frame | 0,0 272×246 | ✓ | ✓ | ✓ | ✓ | ✓ |
| intro text | 6,12 257×17 (DSP: 5,12 261×17) | ✓ | ✓ | ✓ | ✓ | 6,12 251×8 |
| list | 5,35 260×189 | ✓ | ✓ | 5,35 260×**173** | 5,35 260×**173** | 5,**26** 259×**198** |
| module label | — | — | "Plug-in module:" 7,213 | "Plug-in module:" 7,213 | — |
| module combo | — | — | 61,211 204×143 | 61,211 204×143 | — |
| buttons y=228 h=13 | Configure 5/50, About 59/50, Uninstall 113/62 | Configure 5/50 (`CONF2`), About 59/50, Uninstall 113/62 | Start 5/36, Stop 45/36, Configure 85/48, Uninstall 137/62 | Configure 5/**90**, Uninstall 99/62 | Configure 5/**96**, Uninstall 105/**90** |
| "Get plug-ins" | 224,230 41×9 owner-draw link | ✓ | ✓ | ✓ | ✓ | ✓ |

Row content (verified in code): column 1 = plugin `description`, column 2 = filename;
failures show the localized "not loaded" string in column 2 (`options_in.cpp:72-109`),
selection enables the buttons (`:145-153`), double-click = Configure (`:158`), sorting is
`LBS_SORT` on column 1 (`Winamp.rc:295`).

MacAMP rendering (272×246 page, 19 pt rows → 9 rows visible in a 189 pt well):

```
┌ 272 ───────────────────────────────────────────────────────────────┐
│ ┌ Input plug-ins ────────────────────────────────────────────────┐ │  group frame, 1 pt rim
│ │ The plug-ins below let MacAMP play the various media types …   │ │  9 pt mono, ink, 2 lines
│ │ ┌────────────────────────────────────────────────────────────┐ │ │
│ │ │ Nullsoft MPEG Audio Decoder 4.1            in_mp3.dll      │ │ │  sel row: sel bg / ink_bright
│ │ │ FLAC Decoder 1.4                           in_flac.dll     │ │ │  well bg / ink
│ │ │ Broken Thing 0.1                           [NOT LOADED]    │ │ │  ink 60% · error tint
│ │ └────────────────────────────────────────────────────────────┘ │ │  189 pt tall well
│ │ [ Configure ] [ About ] [ Uninstall plug-in ]     Get plug-ins │ │  y228, h14
│ └────────────────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────────┘
```

Per-page deltas in MacAMP terms:

- **Input** — no such page is needed in 1.0 (there is one decoder chain, not a plugin list).
  Ship it **only** when `plugins/` can host a foreign source (M3). Until then the tree omits
  it; do not show an empty page.
- **Output** — replaces the Winamp plugin list with a 3-row list: `System default`,
  `Null (silent)`, `Write to folder…` (the `out_disk` idea). Configure opens a folder picker
  for the third. This is the M2 page that actually earns its place.
- **Visualization** — list of built-in visual modes (`Bars`, `Scope`, `Wave`, `Plasma` —
  `app/visuals.blood:10`), the module combo becomes a "mode" combo, Start/Stop maps to
  `Msg.VisualMode`; "Configure" is a placeholder until a vis format exists. The Winamp
  priority slider (`options_plugins.cpp:82`) becomes "Frame rate: 30 / 60" — two values, not
  five priorities.
- **DSP/Effect** — hidden in 1.0 (no DSP chain). When the EQ is the only effect, this page
  duplicates the EQ window; do not ship both.
- **General purpose** — the real plugin list (M3): `name`, `version`, `[NOT LOADED]` on
  failure, Configure (opens the plugin's own `PrefsPage`), Uninstall (delete + confirm).

"Get plug-ins" link: **REJECT** — Winamp opened a web page selling plugins; MacAMP has no
store. Remove the control; do not replace it with a "Learn more" link that goes nowhere.

### GD-SPEC-4 — File Types page

Reference: `Winamp.rc:188` (`IDD_NEWFTYPES`, 272×246), `options_filetypes.cpp:27-103`
(icon sliders 0-12, `IDC_CHECK1` enable, `IDC_CHECK2` agent, `IDC_ADDFILES` enqueue,
`IDC_DIRCONTEXT` context menus, `IDC_CD` CD player, `IDC_RSTART` check at startup,
Select all/none, Restart, `IDC_SET_DEF_PROGRAM`), and the checkbox tree from
`spage_assoc.cpp:463-600` (`TVS_HASBUTTONS|TVS_LINESATROOT`, 5 categories:
Unknown / Audio / Video / Playlist / Auxiliary — `setup_resource.h:90` area,
`spage_assoc.cpp:465`).

MacAMP version (read-only list + one action, per F-28/F-30):

```
┌ File Types ────────────────────────────────────────────────────────┐
│ MacAMP opens these types. macOS decides which app is the default;   │
│ use the button below to make MacAMP the default for audio.          │
│ ┌────────────────────────────────────────────────────────────────┐ │
│ │  Audio                                                         │ │  section row, rim underline
│ │  [x] mp3    [x] m4a    [x] flac   [x] wav   [x] ogg            │ │  fixed 4-column grid of chips
│ │  [x] aac    [x] aiff   [x] alac   [ ] opus  [ ] wma            │ │
│ │  Playlists                                                     │ │
│ │  [x] m3u    [x] m3u8   [x] pls                                 │ │
│ │  Skins / Languages                                             │ │
│ │  [ ] wsz    [ ] wal    [ ] wlz                                 │ │
│ └────────────────────────────────────────────────────────────────┘ │
│ [✓] Enqueue when opened from Finder            [ Set as default ]  │
└────────────────────────────────────────────────────────────────────┘
```

- Chips are 60×14 pt, `well` bg, 1 pt `rim`, `ink` text, `[x]`/`[ ]` prefix drawn as text
  (no checkbox bitmaps); a chip that the OS will not grant renders `rim` at 40% and is
  still clickable (it opens the LaunchServices prompt).
- "Set as default" is a 90×14 button, `chrome` bg; on success it flashes `press` for 120 ms.
- No icon sliders, no agent checkbox, no context-menu checkbox, no CD-player checkbox, no
  restart button. Those are Windows-shell features with no macOS meaning; a control that
  cannot do anything is worse than a missing one.

### GD-SPEC-5 — Localization page

Reference: `options_lang.cpp:435-484` (listbox `IDC_SELBOX`, identifier `IDC_LANG_ID_STR`,
folder `IDC_CHDIR`, restart banner `IDC_LANG_RESTART_TEXT` `:215-219`, checkboxes
`config_wlz_menu`/`config_wlz_prompt` `:455-456`).

```
┌ Localization ──────────────────────────────────────────────────────┐
│ Language                                    Current: en-US          │  9 pt label + 8 pt value
│ ┌────────────────────────────────────────────────────────────────┐ │
│ │  System default                                                │ │  sel row
│ │  English (United States)                          built in     │ │  ink / rim-dim tag
│ │  Deutsch                                          de.json      │ │
│ │  Français                                         fr.json      │ │
│ └────────────────────────────────────────────────────────────────┘ │
│ Changing the language takes effect after MacAMP restarts.           │  9 pt, hilite colour
└────────────────────────────────────────────────────────────────────┘
```

- Rows 19 pt; the right-hand column is the catalog file name, dimmed — exactly the
  `filename in column 2` idiom of the plugin lists, so the whole Preferences surface reads as
  one system.
- The restart note only appears when the selection differs from the loaded locale (Winamp's
  behaviour at `options_lang.cpp:219`: banner shown only if a pending pack differs).
- No rename/delete (Finder does it), no "show in menu" checkbox (there is no language menu in
  MacAMP; if one is added it lives in the app menu, driven by the same list).

### GD-SPEC-6 — First-run setup (two steps)

Reference: `setup.rc:55-82`. Wizard frame 369×214: nav strip 7,6 96×180, page area 355×180 at
7,6, header 129,8 233×28, buttons at y194 h14 — Back 197/50, Next 255/50, Finish 312/50,
Cancel 7/50. File-types page 241×152 with the tree at 6,24 229×87 and two checkboxes.

MacAMP collapses this into a **single 275×116 panel per step** (the skin's own size), so the
first run never opens a window bigger than the player:

```
Step 1 / 2  —  Files
┌───────────────────────────────────────────────────────────────────┐
│ MACAMP SETUP                                              step 1/2│  7 pt readout, ink
│ ┌───────────────────────────────────────────────────────────────┐ │
│ │ MacAMP can open these audio types:                            │ │  9 pt, ink_bright
│ │   mp3  m4a  flac  wav  aac  aiff  ogg                         │ │  8 pt, ink
│ │                                                               │ │
│ │ [x] Open audio files with MacAMP                              │ │  14 pt chip
│ └───────────────────────────────────────────────────────────────┘ │
│ [ Skip ]                                        [  Next  >  ]      │  two 60×14 buttons
└───────────────────────────────────────────────────────────────────┘

Step 2 / 2  —  Done
   line 1: "Drag files onto the window, or press ⌘O to add music."
   line 2: "The EQ and playlist open from the buttons in the title bar."
   [ Back ]                                        [  Start  ]
```

- Panel background `overlay` `srgb(20,20,31)` with `chrome` inner box, `rim` 1 pt — identical
  to `path_panel` so the mode switch does not feel like a different app.
- Step counter top-right, 7 pt mono, `ink`; it is the only ornament.
- No header bitmap, no nav strip, no skin preview (there is one skin).
- Persisted: `settings.onboarded = true` on Finish **or** Skip.

### GD-SPEC-7 — Update notice

Reference: Winamp's notice was a whole embedded browser window titled "Winamp Update"
(`UpdateWindow.cpp:147-154`) driven by an HTML page with `window.external.SetUpdateSize`
(`BrowserCOM.cpp:23-34`). MacAMP draws it.

```
┌───────────────────────────────────────────────────────────────────┐
│ MACAMP 0.9.4 AVAILABLE                                    [ x ]   │  14 pt titlebar, green readout
│ ┌───────────────────────────────────────────────────────────────┐ │
│ │ A newer version is available.                                 │ │  9 pt ink_bright
│ │ You have 0.9.2.                                               │ │  8 pt ink
│ │ https://…/macamp/releases                                     │ │  8 pt, hilite, clickable
│ └───────────────────────────────────────────────────────────────┘ │
│ [ Later ]                                    [ Get the update ]    │
└───────────────────────────────────────────────────────────────────┘
```

- Shown once per detected version (`settings.update.seen_version`), never modal over
  playback, never during the first run.
- "Get the update" → `NSWorkspace.open` on the release page. No download inside the app, no
  auto-updater in 1.0.
- Same overlay idiom as the error panel (`app/panels.blood:541`).

### GD-SPEC-8 — Menu-bar item (deferred, spec'd now so settings match)

Reference: `winampa/Main.cpp:275-395` — the agent's menu: Open Winamp (default, Shift makes
Close default), Disable/Close agent, Audio CD submenu (≤4 drives), Bookmarks submenu
(`winamp.bm8`).

```
● MacAMP
  ─────────────────────────
  Show Player            ⌘0
  Play / Pause
  Next Track
  ─────────────────────────
  Audio CD ▸   (one item per mounted audio CD)
  Bookmarks ▸  (first 20 of the playlist bookmarks)
  ─────────────────────────
  Preferences…           ⌘,
  Quit MacAMP            ⌘Q
```

- Native `NSMenu` (system styling, not the classic skin) — a status item is a system object
  and skinning it is wrong. This is the one surface in this document that is **not** classic
  styled.
- Settings that must exist in M2 so this can be built later without a migration:
  `settings.ui.menu_bar: bool`, `settings.ui.menu_bar_show_player: bool`.
- Verdict reminder: DEFER until an FFI shim exists; Blood 0.0.25 has no status-item API.

### GD-SPEC-9 — Plugin details sheet (MacAMP addition)

Winamp let the plugin draw its own About/Config dialogs (`IN2.H:71-72`). MacAMP plugins are
in-process and cannot own a window, so the host draws a details panel:

```
┌───────────────────────────────────────────────────────────────────┐
│ PLUGIN                                            [ x ]           │
│ Name        Spotify                                               │  8 pt label / 8 pt value
│ Version     0.1.0                                                 │
│ Entry       macamp.plugins.spotify.plugin_main                     │
│ Permissions network, keychain                                     │
│ State       Loaded                                                │
│ ┌───────────────────────────────────────────────────────────────┐ │
│ │ (plugin-declared fields, if any, as key/value rows)           │ │
│ └───────────────────────────────────────────────────────────────┘ │
│ [ Configure ]                                  [ Uninstall ]      │
└───────────────────────────────────────────────────────────────────┘
```

Data comes from `Manifest` (`plugins/registry.blood:6-11`) and `Lifecycle` (`:21-27`), so no
new plumbing is needed beyond reading the registry in the UI.

---

## 13. Inventory

Every feature in scope, its source anchor, verdict, milestone, and the MacAMP file that will
carry it. "—" means the feature has no MacAMP counterpart by design.

| # | Feature | Source anchor | Verdict | M | MacAMP target |
|---|---|---|---|---|---|
| F-01 | Input plugin ABI | `IN2.H:56-165` | REJECT / PORT concept | M3 | `plugins/protocol.blood` |
| F-02 | Output plugin ABI | `OUT.H:17-130` | REJECT / PORT choice | M2 | `app/prefs.blood` (Output page) |
| F-03 | DSP chain ABI | `DSP.H:5-74`, `DSP.cpp:18-81` | REJECT / DEFER | M5 | — |
| F-04 | General plugin ABI | `GEN.H:7-38` | REJECT / PORT-ADAPT | M3 | `plugins/host.blood` |
| F-05 | Vis plugin ABI + host | `VIS.H:5-90`, `VIS.cpp:146-441` | REJECT / DEFER | M5 | `app/visuals.blood` |
| F-06 | Encoder ABI | `nsv/enc_if.h:21-42`, `enc_lame/main.cpp:137-477` | REJECT | — | — |
| F-07 | Prefix discovery | `In.cpp:213`, `Out.cpp:76`, `gen.cpp:157` | PORT-ADAPT | M3 | `Registry.scan` |
| F-08 | Preload order + reverse unload | `gen.cpp:19-27,149-213` | PORT | M3 | `Registry.sort_by_priority` |
| F-09 | Safe-mode triage | `gen.cpp:81-112` | PORT | M3 | `Settings.safe_mode` |
| F-10 | Uninstall protocol | `options_gen.cpp:202-262` | PORT-ADAPT | M3 | `Registry.unload` |
| F-11 | `[NOT LOADED]` rows | `options_in.cpp:36-300` | PORT | M2 | GD-SPEC-3 |
| F-12 | Vis priority slider | `options_plugins.cpp:82-100` | DEFER | M5 | GD-SPEC-3 (frame rate) |
| F-13 | Convert/encoder plumbing | `config.h:170-172` | REJECT | — | — |
| F-14 | Wasabi service manager | `api_service.h:43-173` | PORT (shape) | M3 | `plugins/host.blood` |
| F-15 | `WM_WA_IPC` (274 ids) | `wa_ipc.h` passim | REJECT / PORT semantics | M3 | `plugins/protocol.blood` |
| F-16 | Registered IPC messages | `wa_ipc.h:3099-3116` | PORT | M3 | namespaced topics |
| F-17 | `WM_COMMAND` ids | `wa_ipc.h:3130+` | PORT | M2 | `app/main.blood` `Msg` |
| F-18 | Gracenote | `api_gracenote.h:26-95` | REJECT | — | — |
| F-19 | AOL auth | `api_auth.h:57-145`, `auth.cpp:25` | REJECT | — | — |
| F-20 | Cloud column | `ml_cloudcolumn.cpp:16-40` | REJECT | — | — |
| F-21 | Telemetry | `metrics.cpp:188-228`, `spage_feedback.cpp:61-92` | REJECT | — | — |
| F-22 | Update check | `VersionCheck.cpp:188-312` | PORT-ADAPT | M4 | `app/update.blood` |
| F-23 | Update CEF page | `updateService.cpp:112-195` | REJECT | — | GD-SPEC-7 |
| F-24 | IE browser / Station Info | `Browser.cpp`, `BrowserCOM.cpp`, `omBrowser/` | REJECT | — | — |
| F-25 | Winamp Agent | `winampa/Main.cpp:142-614` | PORT-ADAPT | M2/M5 | GD-SPEC-8 |
| F-26 | Tray plugin | `gen_tray/TRAYCTL.C:1485-1520` | DEFER | M5 | GD-SPEC-8 |
| F-27 | Global hotkeys | `wa_hotkeys.h:1-70` | PORT-ADAPT | M2 | `app/keys.blood` |
| F-28 | Association writer | `registry.cpp:83-251` | PORT-ADAPT | M2 | `app/assoc.blood` |
| F-29 | Per-extension state | `Config.cpp:690-907` | PORT | M2 | `app/assoc.blood` |
| F-30 | File Types page | `options_filetypes.cpp:27-459` | PORT (reduced) | M2 | GD-SPEC-4 |
| F-31 | NSIS installer | `installer/winamp/main.nsi` | REJECT | — | DMG/pkg |
| F-32 | Setup wizard | `setupfactory.cpp:57-92`, `setup.rc:55-82` | PORT-ADAPT | M2 | GD-SPEC-6 |
| F-33 | Plugin setup pages | `setupfactory.cpp:94-129` | DEFER | M3 | `PrefsPage` |
| F-34 | Language packs | `language.h:1-80`, `lang.cpp:645-1070` | PORT-ADAPT | M4 | `app/loc.blood` |
| F-35 | Localization page | `options_lang.cpp:435-570` | PORT (reduced) | M2/M4 | GD-SPEC-5 |
| F-36 | Text direction / size | `config.h:72-77` | PORT | M4 | `settings.ui` |
| F-37 | Timer service | `timer/timerapi.h:7-19`, `timermul.h:14-40` | PORT (elapsed-time) | M1 | `app/tick.blood` |
| F-38 | PNG loader/writer | `png/PNGLoader.h:8-20`, `PNGWriter.h:8` | REJECT | — | — |
| F-39 | INI persistence | `Config.cpp:125-260`, `config.h:34-188` | PORT-ADAPT | M1 | `app/settings.blood` |
| F-40 | Portable mode | `winampa/Main.cpp:522-540` | DEFER | M4 | `MACAMP_CONFIG_DIR` |
| F-41 | Per-plugin settings | `gen_tray/TRAYCTL.C:1485-1520` | PORT | M3 | `Settings.plugins` |
| F-42 | Crash reporter + SMTP feedback | `gen_crasher/settings.cpp:9-24,80`, `gen.cpp:21` | REJECT | — | system crash logs |
| F-43 | JSAPI bridge | `updateService.cpp:134-145` | REJECT | — | — |

---

## 14. Compatibility and licensing risks

1. **Nothing here is ABI-compatible, and pretending otherwise would be the single biggest
   project risk.** Winamp plugins are 32-bit PE DLLs with `__cdecl` structs full of
   `HWND`/`HINSTANCE` (`IN2.H:56-154`, `OUT.H:17-74`, `VIS.H:5-35`). macOS cannot load them,
   Wine-less or otherwise, and Blood has no PE loader. Any statement that MacAMP "supports
   Winamp plugins" is false. The honest claim is: *a plugin model inspired by Winamp's five
   plugin roles, with a manifest and a typed protocol* (`plugins/protocol.blood`).
2. **SDK headers are copyrighted Nullsoft code.** `IN2.H`/`OUT.H`/`DSP.H`/`GEN.H`/`VIS.H`
   carry no permissive grant; the repo's `LICENSE.md` at the root governs the tree (read it
   before vendoring anything). This document quotes field *names and semantics* only —
   do not copy the headers into MacAMP, and do not ship `WA5.9_SDK.exe`
   (`Src/installer/SDK/`).
3. **Gracenote client credentials are embedded in the source** (`GracenoteApi.cpp:136`,
   `:142` — two `SetClientInfo` id/key pairs, one commented out). They are licensed to
   Nullsoft/Radionomy, not to this project. Do not extract, reuse, or test them.
4. **The AOL auth endpoint and the Winamp update endpoints are third-party
   infrastructure** (`auth.cpp:25`, `VersionCheck.cpp:199`). Pointing MacAMP at them would be
   both broken and abusive. MacAMP must own any endpoint it talks to.
5. **The crash reporter is an SMTP client with stored credentials bound for
   `bug@winamp.com`** (`gen_crasher/settings.cpp:9-24,80`). Copying that plugin wholesale
   into a MacAMP plugin would ship a credential store and an email address belonging to a
   defunct company. Do not.
6. **Telemetry code is present but disabled** (`sjob_register.cpp:37-60`,
   `setupfactory.cpp:80-82`). If a future contributor "re-enables" it by copying, the result
   collects an email address, country, and gender into an INI blob (`spage_feedback.cpp:71-88`).
   MacAMP's settings must never grow those fields.
7. **`window.external` bridges are a remote-code-execution surface.**
   `UpdateService::GetExternal` hands the whole JSAPI1 object to whatever page the service
   URL points at (`updateService.cpp:134-145`). Never reproduce; never embed a web view with
   a host bridge.
8. **Skin bitmaps.** MacAMP already rasterizes its own SVGs and states that "no Winamp
   bitmap pixels are uploaded" (`app/skin.blood:11-13`). The `gen.bmp` colour-strip geometry
   documented in GD-SPEC-0 is a *format* (24 colours at 2 px spacing) — reading it from a
   user-supplied classic skin at runtime is fine; shipping Winamp's own `gen.bmp` is not.
9. **Language packs (`.wlz`) contain Nullsoft resource DLLs.** MacAMP's catalog format is
   deliberately incompatible (JSON); do not attempt to read `.wlz` — the extraction path
   (`lang.cpp:704-…`) loads foreign PE resources and depends on matching resource ids.
10. **Association semantics differ, and the UI must not lie.** Winamp can *set* itself as
   default via `IApplicationAssociationRegistration` (`Config.cpp:704-764`); macOS returns
   the user's choice and can refuse programmatic changes. GD-SPEC-4 is written so that a
   refusal is a visible state, not a silent failure.
11. **`config_extlist` and other INI values are colon/`\0`-delimited blobs**
    (`spage_assoc.cpp:216-224`, `IN2.H:64`). If MacAMP ever imports a `winamp.ini` for
    migration, parse defensively: the file is ANSI/UTF-8 mixed (`config_utf8`,
    `config.h:42`) and plugin strings can contain any byte.

---

## 15. Not covered

Stated explicitly so the gaps are not mistaken for completeness:

- **`Src/Plugins/Library` (21 `ml_*` projects)** — the media-library plugin ABI (`ml.h`) is a
  sixth plugin type with its own IPC namespace, column/query model, and database. Out of
  scope here; it is the subject of the library audit, not this one. Only `ml_cloud` (F-20)
  was read, because "cloud" was in scope.
- **`Src/Plugins/Portable` (7 `pmp_*` projects)** — device sync, a seventh ABI (WMDM/`pmp.h`).
  Not read.
- **`gen_ff`** (modern skin engine) — referenced only as preload #2 (`gen.cpp:22`). Its
  scripting (`maki`), XML skin format, and `IPC_FF_*` messages were not audited; MacAMP's
  skin work is in the skin audit.
- **`gen_ml` beyond `ml_cloud`** — the library window, its views, and its Preferences pages
  were not read.
- **`Src/nsv`, `Src/WAT` beyond `wa_files.cpp`, `Src/png` internals (zlib/PNGWriter
  implementation), `Src/auth/Loginbox/`, `Src/gracenote/CDDBPlugInBase*`** — signature-level
  only; no behavioural audit.
- **`gen_hotkeys` command inventory** (`Wacommands.cpp`) — the list of ~60 built-in hotkey
  commands was not enumerated; only the registration API (F-27) was read.
- **`gen_crasher` internals** — surveyed at file/signature level (delivery settings, default
  destination, nested `feedback/` project). The minidump writer, the crash dialog layout and
  the SMTP transaction were not audited; the verdict is REJECT regardless.
- **Installer internals** — `Src/installer/winamp/{sections,pages,languages,uninstall}/` were
  listed, not read; `main.nsi` was identified but not line-audited. The installer is a REJECT
  so the detail does not pay for itself.
- **`Src/resources/SDK/nde-0.1.1.tar.gz`** — a third-party DSP library archive; not opened.
- **Blood-side feasibility beyond what was verified:** this document asserts that
  `std.sys.Fs` (`read_text`, `read`, `write`, `write_text`, `list`, `exists`, `make_dir_all`,
  `open`/`close`), `std.json` (`encode`/`decode`/`encode_pretty`/`format_pretty`),
  `ui.app.run`, `ui.app.Runner.open`, `ui.Style.overlay`, `ui.Font.sized`, `ui.Color.srgb`
  and `v.key(...)` exist in 0.0.25 — all confirmed from `blood guide std`, `blood guide ui`
  and existing call sites. **Not** verified: whether `std.sys.Fs` can rename/atomically
  replace a file (F-39 step 3 leaves that decision open, deliberately), and whether an
  `NSStatusItem` can be reached without an FFI shim (GD-SPEC-8 assumes it cannot).
- **macOS LaunchServices FFI** — `LSCopyDefaultRoleHandlerForContentType` /
  `LSSetDefaultRoleHandlerForContentType` are named as the mechanism (F-28) but their Blood
  binding does not exist yet; that is implementation work, not audit work.
