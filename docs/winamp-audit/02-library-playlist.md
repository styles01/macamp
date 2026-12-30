# 02 — Playlist, Library, Media DB, Metadata, Services, History, Bookmarks, Queue

**Audit target:** Winamp community source tree at `/Volumes/1TBSSDClawd/winamp-source`
**Revision audited:** `0954e03b3acbc11b6c90298598db6b6469568d72` (branch `community`, "Initial community commit", 2024-09-24)
**Port target:** MacAMP — native macOS player in Blood 0.0.25 at `/Volumes/1TBSSDClawd/workspace/macamp`
**Scope:** playlist model + playlist UI, media library, local media database, file management, Gracenote/metadata, podcast/radio/browser/services, history, bookmarks, queue.
**Out of scope here:** playback engine, input/output plugins, DSP/EQ, visualization, skins, installer, device sync, CD rip/burn.

## 0. Conventions

Same reference and verdict discipline as `01-core-audio.md`, so the two documents read as one series.

- Every claim carries a `file:line` citation. Line numbers are against the revision above. Nothing is inferred from memory of Winamp's behaviour; where the source is silent, the text says so.
- "Behavior" describes what the code does, including its bugs and dead ends, because the bugs are part of the product.
- "Data model" gives the on-disk and in-memory shapes, because those dictate the port.
- "MacAMP port" is written as Blood 0.0.25 work against the existing package (`app/playlist.blood`, `app/panels.blood`, `app/skin.blood`, `app/state.blood`, `sound/files/tags.blood`). Where a stdlib call is uncertain, the plan says to confirm with `blood guide std` rather than inventing a signature.
- Verdicts: **PORT** (build it), **PORT-REDUCED** (build the useful part, drop the platform baggage — this document's addition to 01's vocabulary), **DEFER** (real feature, wrong time), **REJECT** (do not build; reason given), **ABSENT** (referenced by Winamp's APIs or docs but not present in this tree).

---

## 1. Executive summary

The Winamp playlist/library stack is four separable layers, and they have very different portability:

1. **A tiny ordered list model** (`Src/playlist/pl_entry.*`, `Src/playlist/Playlist.cpp`) — 230 lines of `std::vector<pl_entry*>` plus sort/reverse/swap. This is the only part of Winamp's library code that is clean, and MacAMP already has a richer version of it in `app/playlist.blood` (278 lines). **Port the missing semantics, not the code.**
2. **A second, much older list model inside the player** (`Src/Winamp/PlayList.cpp`, 2126 lines) that the *classic playlist window actually uses*. It carries selection flags, a cached-title flag, hidden sub-items, per-item repeat counts, start/end trims, a shuffle permutation table with a "morph" re-shuffle, and the insertion idiom used for drag-reorder. This file is where the real behaviour lives. It is also where Winamp's ad-injection ("curtain") lives, which must not be ported.
3. **A document layer**: playlist file formats (M3U/M3U8/PLS/B4S), a registry of named playlists persisted as UTF-16 XML with GUID identity (`Src/playlist/Playlists.cpp`, `playlists.xml`), and a service-based format-handler registry.
4. **A media library built on a bespoke object database** (NDE: `Src/nde/`), with a fixed 42-column schema (`Src/Plugins/Library/ml_local/ml_local.h:68-108`), a query language for "smart views" (`ml_local/queries.txt`), and plugin-provided tree nodes (`gen_ml/ml.h` message protocol).

On macOS the honest port is: keep MacAMP's Blood playlist as the single source of truth; absorb the sequencing and editing semantics from `PlayList.cpp`; replace NDE with SQLite (or a flat index file); replace `playlists.xml` with one small registry file; drop Gracenote, cloud playlists, the embedded IE browser, ad curtains, and the whole plugin IPC protocol.

Things that look like features but are not portable at all:

| Thing | Reality |
|---|---|
| `Src/gracenote/*.dll` | 8 shipped Gracenote binaries + `.tlh` typelibs; the service is dead. Only the *shape* of the API is worth reading. |
| `Src/omBrowser` | An IE/`HTMLContainer2` host for Winamp's online-services pages. 200+ files of MSHTML. |
| `Src/wbm` | Not media at all: a CLI that writes Wasabi service manifests (`Src/wbm/main.cpp:11-20`). |
| `Src/Winamp/plush` | A 1990s software 3D rasterizer (`PLUSH.C`, `RENDER.C`, `READ_3DS.C`). Unrelated to playlist/plush skinning. |
| `Src/auth` | AOL `api.screenname.aol.com` login with session keys and HMAC-signed redirects. |
| Ad curtains | `pl_entry::ads`, `strCurtain`, `WhitelistOK()` — Winamp's ad-injection hook, gated by `WINAMP_FINAL_BUILD`. |

---

## 2. Inventory

Verdict codes: **P** = PORT, **PR** = PORT-REDUCED, **D** = DEFER, **R** = REJECT, **A** = ABSENT from this tree.

### 2.1 Playlist model

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| PL-01 | Playlist entry record (filename, title, length, size, flags, extended-info bag) | `Src/playlist/pl_entry.h:43-58` | P |
| PL-02 | Entry construction from `ifc_plentryinfo` (tvg-*, `ext`, cloud) | `Src/playlist/pl_entry.cpp:30-95` | PR |
| PL-03 | Title sanitation (trim leading whitespace, mark cached) | `Src/playlist/pl_entry.cpp:254-270` | P |
| PL-04 | Length sentinel semantics (`-1000` = unknown, `-1` outward) | `Src/playlist/pl_entry.cpp:272-278`, `M3ULoader.cpp:98-99` | P |
| PL-05 | Local-vs-stream classification by scheme prefix | `Src/playlist/pl_entry.cpp:239-252` | P |
| PL-06 | Container ops: clear/append/insert/get/remove/swap/reverse/randomize | `Src/playlist/Playlist.h:18-42` | P |
| PL-07 | Locale-aware comparators (case/width-insensitive) for title/file/dir | `Src/playlist/Playlist.cpp:146-198` | P |
| PL-08 | Optional-op contract (`return 1` = "I did it") | `Src/playlist/ifc_playlist.h:53-60` | R |
| PL-09 | Insert-at-position implemented as tail-save/restore | `Src/Winamp/PlayList.cpp:337-376`, `2120-2126` | PR |
| PL-10 | Selection stored in the model, not the view | `Src/Winamp/PlayList.cpp:378-444` | P |
| PL-11 | Cached-title flag to avoid re-reading tags | `Src/Winamp/PlayList.cpp:445-466`, `1058-1120` | P |
| PL-12 | Display formatting: `N. Title - [m:ss]`, zero-pad by list size | `Src/Winamp/PlayList.cpp:679-702`, `756-792` | P |
| PL-13 | Hidden sub-items ("more items") + curtain/browser fields | `Src/Winamp/PlayList.cpp:114-140`, `1192-1252` | R |
| PL-14 | Per-item repeat count and start/end trim | `Src/Winamp/PlayList.cpp:1353-1389` | D |
| PL-15 | Current-track title refresh after tag edit | `Src/Winamp/PlayList.cpp:1700-1750` | P |

### 2.2 Playlist file I/O

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| PF-01 | M3U/M3U8 loader with `#EXTINF`, key="value" attrs, BOM/UTF-8 | `Src/playlist/M3ULoader.cpp:141-447` | P |
| PF-02 | PLS loader (`[playlist]`, `FileN`/`TitleN`/`LengthN`) | `Src/playlist/PLSLoader.cpp:71-153` | P |
| PF-03 | B4S/Winamp3 XML loader | `Src/playlist/B4SLoader.cpp:93-126`, `206-233` | D |
| PF-04 | Signature sniffing for extensionless playlists | `Src/Winamp/PlayList.cpp:1271-1303` | P |
| PF-05 | Writers: M3U, M3U8 (BOM+UTF-8), PLS, B4S | `Src/playlist/M3UWriter.cpp:9-42`, `M3U8Writer.cpp:9-39`, `PLSWriter.cpp:8-36`, `B4SWriter.cpp:11-40` | P |
| PF-06 | Format-handler service registry (extension → loader) | `Src/playlist/Handler.cpp:36-210`, `PlaylistManager.cpp:83-109` | PR |
| PF-07 | Count/length a playlist without building it | `Src/playlist/PlaylistCounter.cpp:3-11` | P |
| PF-08 | Nested playlist expansion + base path | `Src/playlist/M3ULoader.cpp:105-122`, `Src/Winamp/WinampPlaylist.cpp:82-83` | P |
| PF-09 | Cloud entries as `#EXT-X-NS-CLOUD:` lines | `Src/playlist/M3ULoader.cpp:386-429`, `PlaylistManager.cpp:252-257` | R |
| PF-10 | Remote playlist URL → temp file → reparse | `Src/Winamp/PlayList.cpp:2054-2074` | D |
| PF-11 | Relative-path canonicalization on load and save | `Src/playlist/M3ULoader.cpp:262-275`, `PlaylistManager.cpp:51-72` | P |
| PF-12 | Extension/filter list strings for open dialogs | `Src/playlist/PlaylistManager.cpp:500-583` | PR |

### 2.3 Named-playlist registry

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| PR-01 | `playlists.xml` registry (filename, title, GUID, songs, seconds, flags) | `Src/playlist/Playlists.h:8-21`, `Playlists.cpp:256-341` | P |
| PR-02 | GUID identity: rename/move/set-GUID/remove with change callbacks | `Src/playlist/Playlists.cpp:616-715` | PR |
| PR-03 | Duplicate-GUID upsert (rename instead of add, returns `-2`) | `Src/playlist/Playlists.cpp:518-547` | PR |
| PR-04 | Registry sort by title/count asc/desc | `Src/playlist/Playlists.cpp:198-254` | P |
| PR-05 | Backup-before-write + settings-path migration | `Src/playlist/Playlists.cpp:96-131`, `280-283` | P |
| PR-06 | Import the live playlist as a saved playlist | `Src/Plugins/Library/ml_playlists/playlists.cpp:169-185` | P |

### 2.4 Classic playlist editor UI

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| UI-01 | Window hit zones and 5-button transport strip in the playlist window | `Src/Winamp/Peui.cpp:40-188` | P |
| UI-02 | Numbered row list, current-row highlight, focus colours | `Src/Winamp/PlayList.cpp:756-792`, `Src/Winamp/panels.blood:pl_panel` | P (exists) |
| UI-03 | Click / Ctrl-click / Shift-range selection | `Src/Winamp/Peui.cpp:do_lb` | P |
| UI-04 | Drag-to-reorder rows | `Src/Winamp/Peui.cpp:do_lb` (swap loop) | P |
| UI-05 | Scrollbar arrows + wheel (optional 2 lines/notch) | `Src/Winamp/Peui.cpp:do_vsb`, `options_playlist.cpp:219-221` | P |
| UI-06 | Right-click context menu tree (Misc/Add/Rem/Sel/List) | `Src/Winamp/Pledit.cpp:119-140`, `144-344` | P |
| UI-07 | "Send To" submenu assembled from other components | `Src/Winamp/Pledit.cpp:219-336` | PR |
| UI-08 | 0–5 star rating on current/selected tracks | `Src/Winamp/Pledit.cpp:434-505` | P |
| UI-09 | Playlist preferences (font, size, numbers, direction, scroll, advance) | `Src/Winamp/options_playlist.cpp:29-233` | PR |
| UI-10 | Windowshade (titlebar-only) mode | `Src/Winamp/Pledit.cpp:383-386`, `387-430` | P |
| UI-11 | Drop files from the OS onto the playlist | `Src/Winamp/Pledit.cpp:1612` | P |
| UI-12 | Inline rename of a playlist row | — **absent from this tree** | A (Winamp edits tags via the File Info dialog instead: `ml_local/editinfo.cpp:38`) |

### 2.5 Sequencing

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| SQ-01 | End-of-track advance policy matrix | `Src/Winamp/PlayQueue.cpp:14-108` | P |
| SQ-02 | Shuffle permutation table + "morph" reshuffle rate | `Src/Winamp/PlayList.cpp:1752-1897` | P |
| SQ-03 | Keep the playing item when sorting/reversing/randomizing | `Src/Winamp/PlayList.cpp:1948-2002` | P |
| SQ-04 | "What plays next" query (for UI preview) | `Src/Winamp/PlayList.cpp:1585-1637` | PR |
| SQ-05 | External override of the next item (`IPC_GET_NEXT_PLITEM`) | `Src/Winamp/wa_ipc.h:2277-2290` | R |

### 2.6 Media library shell

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| ML-01 | Library window: navigation tree + content pane | `Src/Plugins/General/gen_ml/main.cpp:973-998` | PR |
| ML-02 | Plugin tree-node protocol (create view / click / drag / drop) | `Src/Plugins/General/gen_ml/ml.h:94-126` | R |
| ML-03 | Column model: add/remove/reorder/sort, persisted widths | `Src/Plugins/General/gen_ml/fileview.cpp:1228-1370` | P |
| ML-04 | Per-row asynchronous metadata discovery | `Src/Plugins/General/gen_ml/fileview.cpp:673-760` | PR |
| ML-05 | "Send To" menu merge across components | `Src/Plugins/General/gen_ml/sendto.cpp:30-212` | PR |
| ML-06 | Preferences pages registered by plugins | `Src/Plugins/Library/ml_history/Main.cpp:120-127` | R |

### 2.7 Local media database

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| DB-01 | NDE storage engine (table/index/scanner/field) | `Src/nde/nde.h:19-165`, `Database.h:26-46`, `Field.h:55-108` | R (engine) |
| DB-02 | 42-field media schema | `Src/Plugins/Library/ml_local/ml_local.h:68-108` | P (subset) |
| DB-03 | Filename index + short/long-path locate | `ml_local.cpp:1141`, `add.cpp:90-106` | P |
| DB-04 | Background scanner: add/update/remove-missing | `ml_local.h:272-281`, `ml_local.cpp:1189-1202` | P |
| DB-05 | Add-file pipeline (metadata → guess → defaults) | `ml_local/add.cpp:230-429` | P |
| DB-06 | Remove from library vs. move files to Trash | `view_media.cpp:631-680`, `771-780` | P |
| DB-07 | Smart-view query language | `ml_local/queries.txt:1-40`, `queries.cpp` | PR |
| DB-08 | Default smart views + their default columns | `ml_local.cpp:529-584` | P |
| DB-09 | Per-view persistence (`mv_sort_by`, `columnN`, `nbcolumns`) | `ml_local.cpp:560-580` | P |
| DB-10 | Schema migration / reindex flags | `ml_local.cpp:1189-1200` | PR |
| DB-11 | Row cache, sync-on-close, table dirty flag | `ml_local.cpp:1185`, `1211-1234` | R |
| DB-12 | Library item count broadcast | `ml_local.cpp:1202` | PR |
| DB-13 | Fallback flat-file store if SQLite cannot be bound | — (design, see §9) | D |

### 2.8 Metadata / Gracenote

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| MD-01 | Field-name metadata API (`GetExtendedFileInfo("artist")`) | `ml_local/add.cpp:20-24` | P |
| MD-02 | Gracenote CDDB / MusicID / fingerprint objects | `Src/gracenote/api_gracenote.h:30-39`, `GracenoteApi.cpp:410-463` | R |
| MD-03 | Batch auto-tag with per-file match status | `ml_autotag/tagger.h:5-30` | D |
| MD-04 | Guess tags from directory/filename layout | `ml_local/add.cpp:340-386` | P |
| MD-05 | `n/m` parsing for track and disc | `ml_local/add.cpp:285-316` | P |
| MD-06 | Rating written into the file when no library exists | `Src/Winamp/Pledit.cpp:444-459` | D |
| MD-07 | Album-art cache keyed by hash | `ml_local/AlbumArtCache.cpp:232-247` | D |

### 2.9 Podcast / radio

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| PD-01 | Subscription channel model (ttl, autoupdate, autodownload) | `ml_wire/Feeds.h:8-45`, `Cloud.h:9-30` | D |
| PD-02 | `feeds.xml` + `rss.xml` persistence with backups | `ml_wire/Main.cpp:219-243` | D |
| PD-03 | Episode download manager + queue | `ml_wire/DownloadThread.cpp`, `DownloadsDialog.cpp` | D |
| PD-04 | Podcast columns in the media DB | `ml_local.h:95-97`, `add.cpp` podcast fields | P (schema only) |

### 2.10 Online services / browser

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| ON-01 | Embedded MSHTML browser with travel log | `omBrowser/browser.h:33-38`, `156-157` | R |
| ON-02 | Popup policy (`INewWindowManager`) | `omBrowser/browser.h:113-114` | R |
| ON-03 | Service list fetched from `services.winamp.com` | `ml_online/Setup/setupPage.cpp:24` | R |
| ON-04 | JS bridge into the player (`JSAPI2_*`) | `Src/Winamp/JSAPI2_*.cpp` | R |

### 2.11 History

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| HI-01 | History table (lastplay, playcount, title, length, offset) | `ml_history/ml_history.cpp:126-136` | P |
| HI-02 | History view with per-column widths | `ml_history/view_history.cpp:1425-1430` | P |
| HI-03 | Flush the in-progress play on quit | `ml_history/ml_history.cpp:71-87` | P |
| HI-04 | History scripting API | `ml_history/HistoryAPI.cpp` | R |

### 2.12 Bookmarks

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| BK-01 | Classic bookmark store: 2-line pairs in a text file | `Src/Winamp/bookmark.cpp:5-25` | P |
| BK-02 | Bookmark editor with drag-reorder (rewrites the file) | `Src/Winamp/options_bookmarks.cpp:48-160` | P |
| BK-03 | Library bookmarks view (title + URL columns) | `ml_bookmarks/view.cpp:1281-1282` | P |
| BK-04 | "Add current as bookmark" plumbing | `Src/Winamp/bookmark.cpp:19-21` | P |

### 2.13 Queue

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| QU-01 | Next-item override hook consumed at EOF | `Src/Winamp/PlayQueue.cpp:26-34` | R |
| QU-02 | Enqueue (add without starting playback) | `Src/Winamp/main_command.cpp:133-146`, `wa_ipc.h:100-137` | P |
| QU-03 | Explicit "play next" queue UI | — (ships as third-party `gen_jumpex`) | D |

### 2.14 Import/export, auth, cloud

| ID | Feature | Primary source | Verdict |
|---|---|---|---|
| IM-01 | iTunes XML import (43 fields mapped) | `ml_impex/importer.h:9-50` | D |
| IM-02 | Apple plist reader/writer (dict/array/date/data) | `Src/plist/types.h:21-258`, `loader.cpp:1-30` | D |
| AU-01 | AOL account login → session key + token, per-realm storage | `Src/auth/api_auth.h:64-85`, `auth.cpp:25`, `247-290` | R |
| AU-02 | Cloud playlists (`cloud` flag, `cloud_id`, mediahash/metahash) | `Src/playlist/pl_entry.cpp:280-336` | R |
| XX-01 | `wbm` Wasabi manifest tool | `Src/wbm/main.cpp:11-20`, `103-167` | R |
| XX-02 | `plush` software 3D renderer | `Src/Winamp/plush/PLUSH.C` | R |

---

## 3. Playlist model

MacAMP today: `app/playlist.blood:7-17` holds `tracks: Vec<str>`, `ix`, `scroll_offset`, `shuffle`, `repeat`, `seed`, `order: Vec<u64>`, `pos: u64`; `app/main.blood:53-57` mirrors `tracks`/`ix` as a UI snapshot. Everything below is measured against that.

### PL-01 — Playlist entry record

**Source:** `Src/playlist/pl_entry.h:43-58`; construction paths `Src/playlist/pl_entry.cpp:15-111`; destructor `113-122`.

**Behavior.** The modern (v5.6+) entry is a fixed set of nullable wide strings, an integer length, an integer size, two booleans, and an open string map:

```
filename, filetitle,
mediahash, metahash, cloud_id, cloud_status, cloud_devices,
std::map<std::wstring,std::wstring> _extended_infos,
length, size, cached, _is_local_file
```

All strings are reference-counted through `plstring_*` (`PlayList.cpp:26-74`), which are function pointers swapped at runtime for NDE's allocator when `nde.dll` is present (`src/Winamp/PlayList.cpp:79-105`). That indirection exists so the playlist and the media library share one string heap.

**Data model.** Per entry: 2 identity strings + 5 cloud strings + N k=v pairs + 2 ints + 2 bits. No album/artist/genre — Winamp deliberately keeps the playlist dumb and pulls display text from the input plugin at render time.

**Dependencies.** `ifc_plentryinfo` (a COM-ish `Dispatchable` that answers `GetExtendedInfo(name)`), `plstring` allocator, `wchar_t` filenames.

**MacAMP port.** Add `app/track.blood`:

```blood
pub struct Track {
    path: str = ""
    title: str = ""
    length_ms: i64 = -1i64   // -1 = unknown, matches PL-04
    size: i64 = 0i64
    /// True once `title` came from tags (not from the filename).
    cached: bool = false
    /// "local" vs "stream", recomputed on path set (PL-05).
    stream: bool = false
    /// M3U-style attributes (PF-01) such as "tvg-name"; empty for plain files.
    attrs: Vec<(str, str)> = Vec.new()
}
```

Then change `Playlist.tracks: Vec<str>` → `Vec<Track>` and add `pub fn Playlist.path_at(p: Playlist, i: u64) -> std.Option<str>`. Call sites to update: `panels.blood:208` row loop (`s.tracks.get_view(i)` → `s.tracks.get_view(i)` returning `Track`, then `t.path`), `state.blood` snapshot in `main.blood:57`, and `Playlist.next/previous/current` (`playlist.blood:220-266`) which return `str` today.

**Verdict: PORT.**

**GD:** no surface. Length is shown only through PL-12 formatting.

---

### PL-02 — Entry construction from an info bag

**Source:** `Src/playlist/pl_entry.cpp:30-95`; key names at `9-13`; extended-info lookup `167-236`.

**Behavior.** When a loader supplies extended info, the constructor copies five well-known keys plus an IPTV set. Note the asymmetry: the 4-arg constructor maps `tvg-title` → the key **`group-title`** (`58-60`), while the 5-arg constructor reads a literal `group-title` key (`92`). It also only copies tvg fields when `tvg-name` is non-empty (`44-46`, `85-87`) — a guard that quietly drops logos for entries without a channel name. `GetExtendedInfo` has a fast path keyed on `cloud_id` being present (`169-218`); without `cloud_id` it falls through to a linear map scan (`220-232`).

**Data model.** `attrs` is a name→value map with these reserved keys: `mediahash`, `metahash`, `cloud_id`, `cloud_status`, `cloud_devices`, `tvg-id`, `tvg-name`, `tvg-logo`, `group-title`, `ext`.

**Dependencies.** Loader-supplied `ifc_plentryinfo` (M3U `M3UInfo`, PLS `PLSInfo`).

**MacAMP port.** Port only the *stream-relevant* keys into `Track.attrs`: `tvg-name`, `tvg-logo`, `group-title`, `ext`. Skip mediahash/metahash/cloud entirely (AU-02 is rejected). Keep the guard semantics but fix the asymmetry by normalizing `tvg-title` → `group-title` on read in the M3U parser (`parse_m3u_attrs`), not in the track record.

**Verdict: PORT-REDUCED.**

---

### PL-03 — Title sanitation

**Source:** `Src/playlist/pl_entry.cpp:254-270`; the older player-side equivalent is `Src/Winamp/PlayList.cpp:237-265`.

**Behavior.** `SetTitle` strips only *leading* whitespace — `l_title.erase(0, find_first_not_of(" \t\n\r\f\v"))` — and then sets `cached = true`. Trailing whitespace is handled elsewhere: the legacy `pl_entry::SetTitle` walks backwards from the end clearing spaces (`PlayList.cpp:260-264`). An empty/whitespace title becomes a null string, not `""`.

**Data model.** `title` is either a non-empty trimmed string or absent; `cached` means "do not re-read tags for this row".

**Dependencies.** none.

**MacAMP port.** `Track.title` setter: `trim_start()` only, plus trailing trim to match the older behaviour (the union of both is what users see). Set `cached = true` only when the title came from tags or an explicit M3U `#EXTINF` line; leave `cached = false` when it was derived from the filename, so a later metadata pass may upgrade it.

**Verdict: PORT.**

---

### PL-04 — Length sentinel

**Source:** `Src/playlist/pl_entry.cpp:272-278`; read-back at `157-160`; normalization in the loader `Src/playlist/M3ULoader.cpp:98-99`, `PLSLoader.cpp:45-46`; consumer `Src/playlist/PlaylistManager.cpp:301-306` (`length / 1000`).

**Behavior.** Setting a length `<= 0` stores `-1000`, an in-band "unknown" marker. Loaders convert `-1000` back to `-1` before calling `OnFile`. Writers divide by 1000 and emit `#EXTINF:-1,...` for unknown, which is why re-saving an un-scanned playlist writes `-1`.

**Data model.** `int` with three meanings: `>0` milliseconds, `-1` unknown to callers, `-1000` unknown in storage.

**Dependencies.** none.

**MacAMP port.** One meaning: `length_ms: i64 = -1`. When writing `#EXTINF`, emit `-1` for unknown (matches what Winamp writes). Existing MacAMP code already keeps `State.duration_ms` separately; do not conflate.

**Verdict: PORT** (as a single sentinel).

---

### PL-05 — Local vs. stream classification

**Source:** `Src/playlist/pl_entry.cpp:239-252`.

**Behavior.** `_is_local_file = wcsncmp(filename, L"http", 4) != 0`, evaluated only when the path is longer than 4 characters. So `https:`, `http:` are streams; `mms:`, `rtsp:`, `icy:`, `file:` are classified **local**. `isLocal()` (`pl_entry.h:41`) is used to decide whether to stat the file.

**Data model.** one bit, set as a side effect of `SetFilename`.

**Dependencies.** none.

**MacAMP port.** Replace with an explicit classifier used everywhere a path is set:

```blood
pub fn is_stream(path: str) -> bool {
    let p = std.text.lower(path)
    p.starts_with("http://") || p.starts_with("https://")
        || p.starts_with("icy://") || p.starts_with("mms://") || p.starts_with("rtsp://")
}
```

Keep `Track.stream` derived, never authored. This matters for DB-04 (never stat a stream) and PL-13-adjacent behaviour.

**Verdict: PORT** (fixing the scheme list).

---

### PL-06 — Container operations

**Source:** `Src/playlist/Playlist.h:18-42`; `Playlist.cpp:7-230`.

**Behavior.** Straight `std::vector` operations, one entry per call:
- `Clear` deletes entries (`7-13`).
- `OnFile` appends from a loader callback and always returns `LOAD_CONTINUE` (`15-20`).
- `Insert(index, ...)` uses `entries.begin() + index` with **no bounds check** (`27-30`) — an out-of-range index is UB.
- `Remove(item)` guards `size() > item` (`122-126`).
- `Swap` does **not** guard (`99-104`); `Reverse` uses `std::reverse` (`91-97`).
- `Randomize(generator)` uses `std::random_shuffle` with a `generator() % n` adapter (`106-120`).
- `Move` exists only as a commented-out rotate (`220-229`).

**Data model.** `std::vector<pl_entry*>`, owning.

**Dependencies.** `pl_entry` (PL-01).

**MacAMP port.** `Playlist` in `app/playlist.blood` already covers clear/add/remove/next/previous/select/toggle_shuffle. Add the three missing primitives, with the bounds checks Winamp lacks:

```blood
pub fn Playlist.swap(mut p: Playlist, a: u64, b: u64)      // bounds-checked; rebuild() shuffle order
pub fn Playlist.insert(mut p: Playlist, at: u64, move t: Track)
pub fn Playlist.reverse(mut p: Playlist)                    // keeps ix pinned to the same Track
```

`reverse` must preserve the *playing item*, not the index — that is SQ-03, and `Playlist.rebuild()` currently resets `pos` from `ix`, so it already has the hook (`playlist.blood:106-125`).

**Verdict: PORT.**

---

### PL-07 — Locale-aware comparators

**Source:** `Src/playlist/Playlist.cpp:146-198`; player-side duplicates at `Src/Winamp/PlayList.cpp:1899-1947`.

**Behavior.** Three sorts, all case- and width-insensitive via `CompareStringW(LOCALE_USER_DEFAULT, NORM_IGNORECASE|NORM_IGNOREWIDTH)`:
- by title (`148`),
- by *filename* — compares `PathFindFileNameW`, i.e. base name only, so two files with the same name in different folders tie (`154-163`),
- by directory, then filename: finds the last `\`, compares the directory prefix, and if equal falls through to the file comparison (`165-198`). Entries with no directory sort first (`176-183`).

`SortByDirectory` is the only three-way comparator; the other two return `1` unconditionally (`200-219`).

**Data model.** none.

**Dependencies.** Win32 `CompareStringW`, `PathFindFileNameW`.

**MacAMP port.** Use a locale-aware compare through the stdlib if available (`std.text.compare_locale` — confirm in `blood guide std`); otherwise implement a fold-then-compare on lowercased UTF-8 with `std.text.lower`. Three comparators in `app/playlist.blood`:

```blood
priv fn cmp_title(a: Track, b: Track) -> i64
priv fn cmp_file(a: Track, b: Track) -> i64    // base name only, ties keep insertion order
priv fn cmp_dir(a: Track, b: Track) -> i64     // parent, then base name
```

Use a **stable** sort so ties do not scramble the list on every sort — Winamp's `std::sort` is unstable and does scramble, which users perceive as random.

**Verdict: PORT.**

---

### PL-08 — Optional-operation contract

**Source:** `Src/playlist/ifc_playlist.h:53-60`; consumer `Src/playlist/PlaylistManager.cpp:376-390`.

**Behavior.** `Reverse`, `Randomize`, `SortBy*` return `1` if the implementor performed the operation, `PLAYLIST_UNIMPLEMENTED` (1) otherwise, so the caller can do it manually. The `PlaylistManager` wrappers check for `PLAYLIST_UNIMPLEMENTED` and then *do nothing* — both TODOs read "do it the hard way" (`380-381`, `388-389`). So the fallback path is dead code.

**Data model.** none.

**Dependencies.** COM dispatch (`Dispatchable`, `_call`).

**MacAMP port.** Do not port the contract. MacAMP owns the model and the ops; there is no second implementor to negotiate with.

**Verdict: REJECT.**

---

### PL-09 — Insert-at-position via tail save

**Source:** `Src/Winamp/PlayList.cpp:337-376`, `2120-2126`; allocation `502-542`.

**Behavior.** Because the live list is a flat `pl_entry` array, inserting in the middle is done by `PlayList_saveend(position)` (memcpy the tail into `tlist`, shrink `list_size`), appending/loading into the gap, then `PlayList_restoreend()` (memcpy the tail back, grow). `PlayList_insert` (`2120-2126`) does exactly this around `PlayList_appendthing`. Note `saveend` *moves* the tail (ownership transferred), and `restoreend` deliberately does not free the `moreStuff` linked list (`372`).

**Data model.** `pl_entry *list`, `int list_size`, `int malloced_size` grown in 512-entry chunks (`21`, `502-512`).

**Dependencies.** none.

**MacAMP port.** Use `Vec.insert(at, track)` — O(n) memmove, same cost, no ownership dance. The one behaviour worth keeping: after an insert, the *playing row* must still point at the same track (SQ-03), and `scroll_offset` must be clamped (already in `Playlist.clamp_scroll`, `playlist.blood:135-139`).

**Verdict: PORT-REDUCED** (semantics only).

---

### PL-10 — Selection lives in the model

**Source:** `Src/Winamp/PlayList.cpp:378-444`; consumers `Src/Winamp/Peui.cpp:413-500`, `Src/Winamp/Pledit.cpp:465-505`.

**Behavior.** Each entry carries `selected:1`. API: `getselect`, `getselect2` (also copies the filename — used by the multi-select Send To path), `GetNextSelected`, `GetSelectedCount`, `setselect`. Selection is *not* cleared on delete/insert, so Winamp relies on the UI to re-sync; `PlayList_deleteitem` does not touch `selected` (`864-889`). `GetSelectedCount` is a full O(n) scan on every call (`421-432`), which the Send-To builder calls inside a loop.

**Data model.** 1 bit per entry, plus implicit "anchor" state held in the UI (`shiftsel_1`, `Peui.cpp:do_lb`).

**Dependencies.** none.

**MacAMP port.** MacAMP is single-selection (`ix`). Add multi-select as a *view-level* set, not a model bit:

```blood
// app/selection.blood
pub struct Selection {
    anchor: u64 = 0u64
    items: Vec<u64> = Vec.new()   // sorted, deduped
}
pub fn Selection.click(mut s: Selection, i: u64, shift: bool, cmd: bool)
pub fn Selection.clear(mut s: Selection)
pub fn Selection.count(s: Selection) -> u64
```

Rationale: keeping the range anchor out of `Playlist` keeps `Playlist` copyable into tests (`app/playlist_tests.blood`) and matches how Winamp actually behaves (anchor in `Peui`, bits in the list). On delete, rebuild `items` by filtering out the removed index and decrementing higher ones — Winamp forgets to, and its selection desyncs.

**Verdict: PORT.**

**GD:** selected rows use the existing selected background; see §19.

---

### PL-11 — Cached-title flag

**Source:** `Src/Winamp/PlayList.cpp:445-466` (flag), `1058-1120` (`PlayList_gettitle`), `1719-1738` (`GetCachedTitle`), `740-754` (`updateitem`).

**Behavior.** `cached` means "we already asked the decoder for this title". `PlayList_gettitle` has a three-tier fallback: extended title via the title hook (`GetExtendedTitle`, `956-1007`) → wide variant (`GetExtendedTitleW`, `1009-` ) → plain `GetFileInfo` through the input module (`932-954`). With `useID3 == 0` it never touches tags: it returns the URL verbatim for streams, else the base name minus extension (`1104-1118`). `.aip` files force the ID3 path (`1064`).

The expensive path is gated by `config_riol` ("read titles on load"): if off, `PlayList_append_withinfo_curtain` stores the filename-derived title and sets `cached = false` (`1138-1160`), so the first paint is instant and titles fill in lazily.

**Data model.** 1 bit per entry; `_lastlen` thread-global carries the length discovered during the title read (`23`, `925-930`).

**Dependencies.** `in_setmod_noplay`, `InW_GetFileInfo`, `IPC_HOOK_TITLES`, `waHookTitleStruct`.

**MacAMP port.** Keep `Track.cached`. Two behaviours to reproduce:
1. **Fast add**: when a file is added by path, derive `title` from the base name (extension stripped) and set `cached = false`. `app/playlist.blood:46-48` already has `file_label`; add `title_from_path` that also strips a leading `NN ` / `NN.` track prefix (Winamp does *not* strip it — this is a deliberate improvement, note it in the commit).
2. **Lazy upgrade**: a metadata pass (MD-01) fills `title`, `length_ms`, `cached = true` for rows currently visible, in a bounded batch (say 32 rows/tick) driven from the existing `Msg.Tick` path.

Never call tag readers from the draw function; Winamp's `_lastlen` global is a symptom of doing exactly that.

**Verdict: PORT.**

---

### PL-12 — Display formatting

**Source:** `Src/Winamp/PlayList.cpp:756-792` (numbered rows), `679-702` (item + length), `705-720` (ANSI 256-char cap for `fileinfo2`), `838-849` (search string).

**Behavior.** Two independent formats:
- `PlayList_getitem` → `"%d. %s"` plus `" - [%d:%02d]"` when the length is known (`691-699`). **Length is minutes:seconds, not hours** — a 90-minute file shows `90:00`.
- `PlayList_getitem_pl` → number padding chosen by *list size*: `>=10000` → 5 digits, `>=1000` → 4, `>=100` → 3, `>=10` → 2, else 1; with `%05u.` zero-padded or `%5u.` space-padded per `config_zeropadplnum` (`775-787`). This is what keeps the dot column aligned for big lists.

**Data model.** none.

**Dependencies.** `config_shownumsinpl`, `config_zeropadplnum`.

**MacAMP port.** MacAMP currently renders `"${i + 1u64}. ${label}"` unconditionally (`panels.blood` row loop). Replace with:

```blood
pub fn row_label(i: u64, total: u64, title: str, zero_pad: bool) -> str
pub fn clock(seconds: i64) -> str   // "%d:%02d"; negative → ""
```

Width = digits of `total`, minimum 1. Keep `m:ss` (do not switch to `h:mm:ss`) so column widths match the 275 pt skin.

**Verdict: PORT.**

**GD:** monospace 8 pt, row height 19 pt, 224 pt text column inside the 275 pt window (`panels.blood:pl_list`).

---

### PL-13 — Hidden sub-items, curtains, ads

**Source:** `Src/Winamp/PlayList.cpp:114-140` (`more`, `curitems`, `curindex`, `moreStuff`, `ads`), `544-621`, `660-677`, `1192-1252`, `1254-1269` (`_appendcd`); curtain whitelist `Src/Winamp/WinampPlaylist.cpp:29-64`, `142-148`; gating `Src/Winamp/Pledit.cpp:215-217`.

**Behavior.** A "horizontal" playlist entry can own a chain of hidden files (a CD's tracks, a stream's ad break). `PlayList_append_withinfo_hidden` does not add a row; it attaches to the previous row's `moreStuff` and bumps `more`/`curitems`. `PlayList_current_hidden` advances `curindex` and returns 1 so the player can restart without moving the visible cursor (`660-677`). `PlayList_getcurtain` returns an ad URL string for the current sub-item (`605-621`). In `WINAMP_FINAL_BUILD` the whole Send-To submenu is compiled out for hidden/curtain rows (`Pledit.cpp:215-217`), so an ad entry cannot be sent to a device.

`WhitelistOK` (`WinampPlaylist.cpp:29-64`) skips a leading `'a'` — the literal comment is "get passed the ad-fullscreen blob" (`34`) — and then only accepts curtains that begin with `http://www.winamp.com/` (`38-42`) or the literal `javascript:onCommand(...)` (`46-58`), truncating at the first `;`. The curtain slot is a paid-ad surface, and the whitelist exists to keep third parties from using it.

**Data model.** per entry: `more`, `curitems`, `curindex`, `moreitems*` (a hidden list of filename/title/length/curtain/start/end), `ad_data*`.

**Dependencies.** `ad_data`, `moreitems`, Winamp ad config.

**MacAMP port.** **Do not port.** Justification, recorded so this is not re-litigated: hidden sub-items exist to (a) glue multi-track images into one row, (b) rotate ads. (a) is handled on macOS by CUE sheets, which are a *file* concern, not a playlist-row concern; (b) is ad injection. The one salvageable idea — "one row that expands to N tracks" — is UI grouping, and belongs in the library view (ML-03), not in the playlist model.

**Verdict: REJECT.**

---

### PL-14 — Per-item repeat count and A/B trim

**Source:** `Src/Winamp/PlayList.cpp:1353-1389` (`repeatCount`, `repeatCurrent`, `starttime`, `endtime`), applied at `1639-1676`, read back at `1391-1420`; populated from playlist attributes in `Src/Winamp/WinampPlaylist.cpp:114-124`, `178-179`.

**Behavior.** An entry may carry `Repeat=N` and `Start`/`End` in milliseconds. `PlayList_advance(HIDDEN_TRAP)` increments `repeatCurrent` until it equals `repeatCount` before moving on (`1655-1659`). `Start`/`End` are consumed by the decoder to play a sub-range. Both come from `ifc_plentryinfo` keys `Repeat`, `Start`, `End` — i.e. a *playlist file* can encode "play track 3 twice, from 0:30 to 1:00".

**Data model.** `int repeatCount`, `int repeatCurrent`, `unsigned long starttime`, `unsigned long endtime` per entry (or per hidden sub-item).

**Dependencies.** decoder support for sub-range playback.

**MacAMP port.** Defer the whole mechanism, but **reserve the model**: `Track.repeat: u32 = 1u32`, `Track.trim: (i64, i64) = (-1i64, -1i64)` written but unused, so playlists that carry the keys round-trip through M3U without loss. Implementing playback trim requires the decoder to seek; that is engine work, out of this doc's scope.

**Verdict: DEFER** (model fields now, behaviour later).

---

### PL-15 — Current-track title refresh

**Source:** `Src/Winamp/PlayList.cpp:1700-1718` (`PlayList_refreshtitle`), `1739-1750` (`PlayList_UpdateTitle`), `1685-1698` (`getcurrent_tupdate`), `1479-1530` (`getcurrent`).

**Behavior.** When the now-playing text updates (stream metadata, tag edit), `refreshtitle` re-derives the current entry's title and sets `cached`. `getcurrent` builds the display string: it numbers the item, and for hidden sub-items appends the sub-index. There is a guard `g_has_deleted_current` (`859`, `876-877`) so that if the user deletes the playing row, the title is rebuilt from an empty filename instead of reading freed memory.

**Data model.** none beyond PL-01.

**Dependencies.** title hook, decoder metadata.

**MacAMP port.** Add to `Playlist`:

```blood
pub fn Playlist.refresh_current_title(mut p: Playlist, move title: str)
```

called from the metadata/stream-title path. Also port the `deleted current` guard: MacAMP's `Playlist.remove` (`playlist.blood:192-203`) already clamps `ix`, so the crash Winamp guards against cannot occur; note this in the commit instead of adding a flag.

**Verdict: PORT.**

---

## 4. Playlist file formats

### PF-01 — M3U / M3U8 loader

**Source:** `Src/playlist/M3ULoader.cpp:141-447`; line-level helpers `96-125`; attribute object `29-93`.

**Behavior.** Read with `_wfopen(..., L"rt,ccs=UNICODE")` (`146`), so the CRT decodes UTF-16/UTF-8 itself. Then:
- `_utf8 = true` if the name ends in `.m3u8` (`162-163`), or on a UTF-8 BOM (`193-197`).
- `#EXTM3U` sets extended mode (`232-237`) — but only if it is the *first* directive seen (`ext == 0`), so a BOM-prefixed `#EXTM3U` line that fails the prefix test silently disables `#EXTINF` parsing.
- `#UTF8` also forces UTF-8 (`239-244`).
- A non-`#` line is a path. `ASF ` prefix is stripped (`259-260`); a line beginning with a single `\` is re-rooted onto the playlist's directory using the *first two characters of the current line buffer* (`264-274`) — a bug: `buf[0]=rootPath[0]; buf[1]=rootPath[1]` before copying, so it produces `C:\...` correctly only on drive-letter paths.
- `#EXTINF:<seconds> <attrs>,<title>`: the length is parsed with `_wtoi`, then `p` is advanced by *recomputed digit count* (`314-324`), attrs before the first comma are split on `" ` (quote-space) into `k="v"` pairs with all quotes deleted (`344-369`), and everything after the comma is the title (`372-374`).
- `#EXT-X-NS-CLOUD:mediahash=..,metahash=..,...` is parsed with `wcstok` (`386-429`).
- Relative paths are combined and canonicalized in `OnFileHelper` (`105-122`).

**Data model.** Produces `(path, title, length_ms, attrs)` per entry. Length is seconds×1000 (`296`, `301`).

**Dependencies.** `wa_string` (`wa::strings`), CRT wide I/O, `PathCombineW`/`PathCanonicalizeW`.

**MacAMP port.** Existing `parse_m3u` (`app/playlist.blood:51-59`) ignores `#EXTINF` entirely — every entry loses its title and length. Replace with a stateful parser:

```blood
pub fn parse_m3u(move text: str, base: str) -> Vec<Track> {
    // state: pending_len (i64 = -1), pending_attrs (Vec<(str,str)>), pending_title (str)
}
```

Steps: strip BOM (exists, `playlist.blood:19-24`); accept `#EXTM3U` anywhere as "extended"; on `#EXTINF:` take the integer before the first space (or the comma if no attrs), then split attrs on `" ` while tolerating unquoted values, then take the substring after the **first comma that follows the attr block** as title; on a path line emit a `Track` with `length_ms = secs*1000` (clamp negatives to `-1`), `title` set, `cached = true`. Resolve relative paths with the existing `resolve` (`playlist.blood:35-40`).

Deliberate divergences to document: no `ASF ` stripping (dead format); no single-backslash re-rooting (macOS has no drive letters); no cloud directive.

**Verdict: PORT.**

---

### PF-02 — PLS loader

**Source:** `Src/playlist/PLSLoader.cpp:71-153`; extended info `9-41`; helper `43-69`.

**Behavior.** Uses the Win32 profile API against the playlist file itself: `GetPrivateProfileIntA("playlist","NumberOfEntries",0)` (`95`), `"Version"` default 1 (`96`), then for `x` in `1..=N` reads `FileN`, and **only if Version != 0** also `TitleN` and `LengthN` (`106-112`). Empty `FileN` skips the entry. Length is seconds×1000 (`138`). `PLSInfo` resolves any other `keyN` on demand by formatting `"%s%d"` and calling `GetPrivateProfileStringW` against the same file (`15-28`) — so `RepeatN`, `StartN` etc. work without the loader knowing about them.

No `[playlist]` header check, no `NumberOfEntries` sanity, and `Version` defaults to 1, meaning old PLS files without `Version` still get titles.

**Data model.** `FileN`/`TitleN`/`LengthN` (+ any `keyN`) in an INI section.

**Dependencies.** `GetPrivateProfile*` (ANSI), `AutoWide`.

**MacAMP port.** Existing `parse_pls` (`playlist.blood:62-91`) reads `FileN` in numeric order and resolves paths but **drops `TitleN` and `LengthN`**, and sorts by number only (losing file order for anonymous entries — it invents `anon` indices and then sorts, which is why `entries.sort()` is needed). Extend the tuple to `(u64, str, str, i64)` and emit `Track`s. Do not use `entries.sort()` on the whole vector; instead collect into a map keyed by N and then iterate 1..=max, then append anonymous ones in encounter order. Reason: Winamp's profile API reads by key name, so file order never matters; a naive sort changes order for mixed files.

**Verdict: PORT.**

---

### PF-03 — B4S / Winamp3 XML loader

**Source:** `Src/playlist/B4SLoader.cpp:15-24` (callback registration), `93-104` (start tag), `106-126` (end tag), `206-233` (`Load`), `127-205` (dead HTTP path under `#if 0`).

**Behavior.** Registers XML readers for `WasabiXML\playlist\entry\{name,length}` and `WinampXML\playlist\entry\{name,length}`, plus a start/end handler on `entry`. On start, `playstring` has a `file://` or `file:` prefix stripped (`98-101`). On end, `length` is divided by 1000 (`113`) — **but the unit in B4S is already milliseconds and `length` is read with `_wtoi` then divided, so a stored `240000` becomes 240 s; a stored `240` becomes 0 s.** Relative paths are a TODO (`116`). Extended info is a TODO (`118`, `120`).

**Data model.** `<playlist><entry playstring="..."><name>..</name><length>ms</length></entry>`.

**Dependencies.** `obj_xml` service.

**MacAMP port.** Defer. When needed (importing old Winamp3 playlists), implement a 60-line tolerant scanner for `<entry`/`playstring`/`<name>`/`<length>` and treat `<length>` as **milliseconds**. The round-trip bug to know about: the writer receives seconds — `PlaylistManager.cpp:304` and `:306` pass `length / 1000` into `B4SWriter::Write`, which writes the value verbatim at `B4SWriter.cpp:31` — while the loader divides by 1000 again (`B4SLoader.cpp:113`). So Winamp's own save→load loses a factor of 1000, and a third-party file with true millisecond lengths is read as seconds. Read `ms`, warn on values `< 1000`, and do not reproduce the write side until it is decided which unit is authoritative.

**Verdict: DEFER.**

---

### PF-04 — Signature sniffing

**Source:** `Src/Winamp/PlayList.cpp:1271-1303`; dispatcher `1305-1351`.

**Behavior.** For a file with no extension on disk, read 21 bytes and dispatch: `[Reference]` → `.asx`, `[playlist]` (ANSI or UTF-16) → `.pls`, `#EXTM3U` → `.m3u`, `<ASX` → `.asx`, `<?wpl` → `.wpl`, `<?zpl` → `.zpl`; else treat as a media file. `PlayList_appendthing` also resolves `.lnk` shortcuts before sniffing (`1309-1318`).

**Data model.** none.

**Dependencies.** `LoadPlaylistByExtension`.

**MacAMP port.** Port the `.pls`/`.m3u`/`#EXTM3U` cases only (skip ASX/WPL/ZPL — Windows Media formats we will never parse). Where it lives: `app/playlist.blood`, in `parse_playlist` (`100-104`), which today decides by scanning for a `[playlist]` line. Extend to: if the text's first non-whitespace byte is `#` and the first line is `#EXTM3U` → M3U; if a `[playlist]` line appears in the first 20 lines → PLS; otherwise M3U. Skip `.lnk` (no macOS equivalent; aliases are resolved by Finder before drop).

**Verdict: PORT** (reduced).

---

### PF-05 — Playlist writers

**Source:** `Src/playlist/M3UWriter.cpp:9-42`, `M3U8Writer.cpp:9-39`, `PLSWriter.cpp:8-36`, `B4SWriter.cpp:11-40`; selection by extension in `PlaylistManager.cpp:203-217`; call sites `231-317`.

**Behavior.**
- M3U: opens `"wt"`, writes `#EXTM3U\n`, then either `path\n` or `#EXTINF:<secs>,<title>\n<path>\n` (`18`, `26`, `32`). ANSI via `AutoChar`.
- M3U8: writes a UTF-8 BOM (`15`), `#EXTM3U`, then UTF-8 `#EXTINF` lines; has an extra overload that emits `<attrs>` between the length and the comma (`31-34`).
- PLS: `[playlist]`, `FileN=`, optional `TitleN=`/`LengthN=`, then `NumberOfEntries=N` and `Version=2` **at the end** (`14`, `21-35`).
- B4S: `<playlist>`, `<entry playstring="...">` with optional `<name>`/`<length>`; `</playlist>` written with `fputs` (no newline) (`17-37`).

All writers ignore the `ifc_plentry` extended-info bag except through the M3U8 attrs overload, and the manager builds that string itself (`PlaylistManager.cpp:260-297`).

**Data model.** as above.

**Dependencies.** CRT file I/O, `AutoChar(path, CP_UTF8)`.

**MacAMP port.** New `app/playlist_io.blood`:

```blood
pub enum PlFormat { M3u, M3u8, Pls }
pub fn write_playlist(p: Playlist, path: str, fmt: PlFormat) -> Result<(), str> needs { std.sys.Fs }
```

Rules: M3U8 writes a UTF-8 BOM then `#EXTINF:<secs> <attrs>,<title>` (reuse the parser's inverse), M3U writes no BOM and drops attrs, PLS writes `NumberOfEntries`/`Version=2` **first and last** (both are tolerated; Winamp writes last, some players require first — write both to be safe, which is valid INI). Always write absolute paths on save unless the file already sits in a common parent with the tracks, in which case prefer relative (PF-11) — this is what `MakeRelativePathName` does, minus the drive-letter special case (`PlaylistManager.cpp:51-72`).

**Verdict: PORT.**

---

### PF-06 — Format-handler registry

**Source:** `Src/playlist/Handler.cpp:36-210`; enumeration `PlaylistManager.cpp:83-109`, `477-608`; service type `svc_playlisthandler.h`.

**Behavior.** Three handlers register with Wasabi's service manager under `WaSvc::PLAYLISTHANDLER`, each answering `enumerateExtensions`, `SupportedFilename` (extension compare only — `103`, `152` are explicit TODOs to sniff instead), `CreateLoader`, `ReleaseLoader`, `GetName`, `HasWriter`. `M3UHandler` claims `M3U`/`M3U8`; `PLSHandler` claims `PLS`; `B4SHandler` claims `B4S` **and accepts `.BPL`** even though it never enumerates it (`146-149` vs `128-139`), so a `.bpl` file loads but never appears in file dialogs. `GetExtensionList` builds `*.M3U;*.M3U8;...` for filters (`500-531`), and `GetFilterList` builds the double-null-terminated dialog filter (`533-583`).

**Data model.** handler list in the service manager; string lists for dialogs.

**Dependencies.** Wasabi service manager, COM dispatch.

**MacAMP port.** Reject the service architecture; keep a static table:

```blood
pub struct PlHandler { ext: str, name: str, can_write: bool }
pub const PL_HANDLERS: [PlHandler; 4] = [...]
```

Used by: the open dialog's allowed extensions, the save-as format popup, and `parse_playlist` dispatch. Since macOS file panels use UTIs, also declare `public.m3u-playlist`/`.pls`/`.b4s` in the bundle's `Info.plist` (packaging step, see `packaging/`).

**Verdict: PORT-REDUCED.**

---

### PF-07 — Count/length without building the model

**Source:** `Src/playlist/PlaylistCounter.cpp:3-11`; used at `PlaylistManager.cpp:331-373`.

**Behavior.** A loader callback that just increments a counter and accumulates positive lengths. Recursion into nested playlists is a TODO (`5`), so `CountItems` on a playlist that *includes* another playlist under-counts. `GetLengthMilliseconds` casts to `int` and can overflow on huge lists; `GetLongLengthMilliseconds` returns `uint64_t` and is the one the media library uses (`ml_playlists/playlists.cpp:67`).

**Data model.** `{count, length}`.

**Dependencies.** a loader.

**MacAMP port.** Implement as a fold over the parser output rather than a separate pass:

```blood
pub fn scan_playlist(text: str) -> (u64, i64)   // count, total_ms (-1 if any unknown)
```

Reuse inside `parse_m3u` (one pass, return both). This is needed for the "N items, 1:23:45" footer in the playlist editor and library list.

**Verdict: PORT.**

---

### PF-08 — Nested playlists

**Source:** `Src/playlist/M3ULoader.cpp:105-122` (path handling), `Src/Winamp/WinampPlaylist.cpp:73-112` (`OnFile` recursion), `Src/Winamp/PlayList.cpp:2054-2096` (`LoadPlaylistByExtension`).

**Behavior.** Every entry passes through `WinampPlaylist::OnFile`, which first tries `LoadPlaylist(filename, 1, 0)`: if the argument is itself a playlist, its contents are spliced in and the outer entry is dropped (`82-83`). Then directories are expanded recursively (`96-112`). `whattodo = 1` means "append, do not replace, do not start playing", which is why nested loads never clobber the list.

Depth is unbounded — a playlist that includes itself recurses until the stack dies. There is no cycle detection anywhere in these files.

**Data model.** recursion on the file system.

**Dependencies.** PF-06 (extension dispatch), PF-04 (sniffing).

**MacAMP port.** Port with a **depth limit of 8** and a visited-set of canonical paths:

```blood
pub fn expand(move path: str, base: str, depth: u64, seen: Vec<str>) -> Vec<Track> needs { std.sys.Fs }
```

Rules: if `depth >= 8u64` or `seen.contains(canon)` → return a single `Track` for the path (so the user sees the file rather than losing it). This closes a crash the original has.

**Verdict: PORT.**

---

### PF-09 — Cloud entry directives

**Source:** `Src/playlist/M3ULoader.cpp:386-429`; writer `PlaylistManager.cpp:252-257`, `pl_entry.cpp:196-207`.

**Behavior.** `#EXT-X-NS-CLOUD:mediahash=..,metahash=..,cloud_id=..,cloud_status=..,cloud_devices=..` round-trips Winamp's cloud identity through an m3u8. `GetExtendedInfo("cloud")` synthesizes the whole line back for the writer. `cloud_id` must parse as a positive integer to be kept (`pl_entry.cpp:312-316`).

**Data model.** 5 extra strings per entry.

**Dependencies.** Winamp cloud service (dead).

**MacAMP port.** **Reject.** Do not parse, do not preserve. Consequence to state plainly: a cloud-saved playlist from a Winamp account will load as plain paths, with cloud-only entries pointing at unreachable URLs.

**Verdict: REJECT.**

---

### PF-10 — Remote playlists

**Source:** `Src/Winamp/PlayList.cpp:2054-2074`; MIME fallback disabled at `2103-2116`.

**Behavior.** If the target is a URL, download it to `TEMP_FILE` via `httpRetrieveFileW` and re-enter with the same extension, then delete the temp file. If the extension is unknown, the MIME-type path is commented out ("benski> disabled for now"), so a URL that serves a playlist without a matching extension is appended as a *track*, not expanded.

**Data model.** temp file.

**Dependencies.** `httpRetrieveFileW`, Winamp's HTTP stack.

**MacAMP port.** Defer until MacAMP has HTTP (it currently has none in this scope). Design note for later: fetch to `scratch/`, cap at 4 MiB, parse in memory (no temp file), and expand nested playlists with the same depth limit.

**Verdict: DEFER.**

---

### PF-11 — Relative path rewrite on save

**Source:** `Src/playlist/PlaylistManager.cpp:51-72`; player-side `Src/Winamp/PlayList.cpp:2015-2027`; the call is **commented out** at `PlaylistManager.cpp:250`.

**Behavior.** `MakeRelativePathName` uses `PathCommonPrefixW`; if the common prefix is exactly the playlist's directory, it strips it and writes the remainder; otherwise, if the file is on the same root and not UNC, it strips the drive (`"C:\music\x.mp3"` → `"music\x.mp3"`). In `Save`, the relativization call is disabled by a comment, so **Winamp 5 writes absolute paths by default** and only relativizes when a caller does it explicitly.

**Data model.** none.

**Dependencies.** `shlwapi` path helpers.

**MacAMP port.** Implement the useful half: on save, if every track lives under the playlist's parent directory, write paths relative to it; otherwise write absolute. Skip drive-letter logic. Rationale: portable playlist folders are the common macOS case (a folder of files + `list.m3u8`), and Winamp's own commented-out call shows the intent.

**Verdict: PORT.**

---

### PF-12 — Extension and filter strings

**Source:** `Src/playlist/PlaylistManager.cpp:500-583`.

**Behavior.** Builds `*.M3U;*.M3U8;...` (uppercased with `CharUpperBuffW`) and a double-null filter list `"All supported types\0*.ext;...\0<Handler Name>\0*.ext\0...\0"`.

**Data model.** two wide strings.

**Dependencies.** handler enumeration, localization strings.

**MacAMP port.** Skip string surgery; derive from `PL_HANDLERS` at dialog-build time. macOS: use allowed content types, plus an "All Supported" pseudo-type that unions them.

**Verdict: PORT-REDUCED.**

---

## 5. Named playlists (the registry)

### PR-01 — `playlists.xml`

**Source:** `Src/playlist/Playlists.h:8-21`; writer `Playlists.cpp:256-341`; reader `PlaylistsXML.cpp:10-107`; load/migrate `Playlists.cpp:73-144`.

**Behavior.** A UTF-16 XML file at `<settings>/Plugins/ml/playlists/playlists.xml` (`85-90`) listing each saved playlist as one self-closing element:

```xml
<playlist filename="..." title="..." id="{GUID}" songs="N" seconds="S"
          iTunesID="..." cloud="1"/>
```

`filename` is written **relative to the playlists folder** when it lives there (`305-311`); the reader re-joins with `PathIsFileSpecW` + `PathCombineW` (`PlaylistsXML.cpp:65-74`). Before every write the previous file is copied to `playlists.xml.backup` (`283`). `DelayLoad` migrates a legacy `ml/playlists.xml` (`92-104`) and then moves the referenced playlist files into the new `playlists/` subfolder (`114-131`).

Element count and per-playlist `songs`/`seconds` are cached in the XML so the library can show a playlist list without opening files.

**Data model.** `PlaylistInfo { wchar_t filename[MAX_PATH]; wchar_t title[1024]; int length /*sec*/; int numItems; GUID guid; uint64_t iTunesID; int cloud; }`.

**Dependencies.** `obj_xml`, GUID creation (`UuidCreate`), `api_stats` counters.

**MacAMP port.** One registry file, JSON (no XML dependency, easy to diff, easy to repair by hand): `~/Library/Application Support/MacAMP/playlists/index.json`:

```json
{ "version": 1,
  "playlists": [ { "file": "Mix 2026.m3u8", "title": "Mix 2026",
                   "id": "550e8400-...", "songs": 42, "seconds": 3120,
                   "modified": 1735689600 } ] }
```

Blood shape:

```blood
pub struct PlRef {
    file: str = ""      // relative to the index's directory when possible
    title: str = ""
    id: str = ""        // lowercase UUIDv4 text
    songs: u64 = 0u64
    seconds: i64 = -1i64
    modified: i64 = 0i64
}
pub struct PlIndex { version: u64 = 1u64, playlists: Vec<PlRef> = Vec.new() }
```

Write atomically: temp file in the same directory, `rename` over the target (mirrors PR-05's backup intent without the extra file). Store `songs`/`seconds` from PF-07 at save time and refresh lazily.

**Verdict: PORT.**

---

### PR-02 — GUID identity and mutation API

**Source:** `Src/playlist/Playlists.cpp:518-547` (`AddPlaylist`), `587-599` (internal add), `616-628` (`SetGUID`), `630-647` (`RenamePlaylist`), `649-662` (`MovePlaylist`), `687-702` (`RemovePlaylist`), `704-715` (`ClearPlaylists`), `490-516` (`MoveBefore`); change notifications via `WASABI_API_SYSCB` at `535`, `544`, `696-699`, `643`.

**Behavior.** Every playlist has a `GUID` created at add time. `AddPlaylist` with an existing GUID does **not** add: it renames in place and returns `-2` (a sentinel the callers treat as "already there"). Removal fires `PLAYLIST_REMOVED_PRE` *before* the erase and `_POST` after, with the same index — so a listener cannot tell which playlist was removed from the POST event alone. `MovePlaylist` **only changes the stored filename**; the comment says it is the caller's job to move the file (`52`). `MoveBefore` has an off-by-one dance: insert then conditionally bump the erase index (`499-510`).

**Data model.** `GUID` per record; `iterator` counter bumped on any structural change (`513`, `609`, `659`, `698`) so views can detect staleness.

**Dependencies.** `UuidCreate`, `api_syscb`.

**MacAMP port.** Keep IDs (they are the only stable handle once a user renames a file), drop the callback bus in favour of an explicit dirty flag:

```blood
pub fn PlIndex.add(mut x: PlIndex, move r: PlRef) -> Result<u64, str>   // -1/Err on duplicate id
pub fn PlIndex.rename(mut x: PlIndex, i: u64, move title: str) -> bool
pub fn PlIndex.move_before(mut x: PlIndex, from: u64, to: u64)
pub fn PlIndex.remove(mut x: PlIndex, i: u64) -> std.Option<PlRef>
pub fn PlIndex.bump(mut x: PlIndex)          // generation counter, replaces `iterator`
```

Generate IDs with `std.uuid.v4()` **after verifying it exists** in `blood guide std`; otherwise build v4 from `std.rand` bytes and format it by hand.

**Verdict: PORT-REDUCED.**

---

### PR-03 — Duplicate-GUID upsert

**Source:** `Src/playlist/Playlists.cpp:518-547`; cloud variant `549-585`.

**Behavior.** Callers that re-add a playlist they already know (e.g. a re-scan of a synced folder) pass the existing GUID; the call becomes "rename if the title differs". `-2` propagates up as success-with-no-change. `AddCloudPlaylist` additionally forces `cloud = 1` on the existing record before comparing titles (`564-565`).

**Data model.** none extra.

**Dependencies.** PR-02.

**MacAMP port.** Model as an explicit idempotent op rather than a magic return code:

```blood
pub fn PlIndex.upsert(mut x: PlIndex, move r: PlRef) -> (u64, bool)   // (index, changed)
```

**Verdict: PORT-REDUCED.**

---

### PR-04 — Registry sorting

**Source:** `Src/playlist/Playlists.cpp:198-254`.

**Behavior.** `SORT_TITLE_ASCENDING/DESCENDING` compare titles case/width-insensitively; `SORT_NUMBER_*` compare `numItems`. Any sort marks dirty and flushes immediately (`248-251`), i.e. sorting the *view* rewrites the *file order*.

**Data model.** none.

**Dependencies.** PR-01.

**MacAMP port.** Sort in the view only; persist order separately if the user reorders manually. Do not rewrite the index on a sort — Winamp's behaviour makes "sort by name" a destructive action on a hand-curated order.

**Verdict: PORT** (with the fix).

---

### PR-05 — Backup and migration

**Source:** `Src/playlist/Playlists.cpp:96-131`, `280-283`; `PlaylistsXML.cpp:109-127`.

**Behavior.** Two migrations: legacy `ml/playlists.xml` → `ml/playlists/playlists.xml` (file move, then per-playlist file moves), and every flush copies the old file to `.backup`. `DelayLoad` distinguishes three failures: success, `NO_PARSER` (retry later, `134-136`), and everything else (mark loaded-but-empty, `137-140`) — so a corrupt file is silently replaced with an empty list on the next flush.

**Data model.** none.

**Dependencies.** XML service, `CopyFileW`.

**MacAMP port.** Atomic temp+rename (PR-01) plus: on parse failure, rename the bad file to `index.json.corrupt-<timestamp>` and start empty, and surface a one-line error in the library footer. Winamp's silent-empty behaviour has cost users their playlist list; do not reproduce it.

**Verdict: PORT.**

---

### PR-06 — Import the live playlist

**Source:** `Src/Plugins/Library/ml_playlists/playlists.cpp:169-185`; tree wiring `18-49`, `131-167`; length/count backfill `63-79`.

**Behavior.** Forces the player to write `winamp.m3u8` (`IPC_WRITEPLAYLIST`), copies it into the playlists folder under a generated name, adds it to the registry, and back-fills `numItems` (via `CountItems`) and `seconds` (via `GetLongLengthMilliseconds`) if the caller did not supply them (`65-79`). Shift-click suppresses the cloud flag (`183`) — a hidden modifier.

**Data model.** registry record + a new file.

**Dependencies.** PR-01, PR-02, PF-07.

**MacAMP port.** "Save current playlist as…" already needs PF-05; add "Save as named playlist" that writes the file *and* the index record in one action, computing count/length in the same pass (PF-07). No hidden modifiers.

**Verdict: PORT.**

**GD:** the Save sheet should show the derived `N tracks · H:MM:SS` live, because that is the number the library will display.

---

## 6. Classic playlist editor UI

MacAMP's surface today: `panels.blood:208` `pl_panel` — a 275×116 overlay, `skin_image(3)` (`assets/skin/vector/playlist.svg`), title bar, a 58 pt viewport with 19 pt rows (3 fully visible, `PLAYLIST_VISIBLE_ROWS` at `playlist.blood:4`), 14 pt left inset, 224 pt text column, wheel scroll, Up/Down/Enter/Esc/Cmd-P/Cmd-W/Cmd-Q/l/E/? key bindings.

### UI-01 — Window geometry and hit zones

**Source:** `Src/Winamp/Peui.cpp:40-156` (dispatch), `176-188` (transport fan), `214-243` (FILE), `247-293` (MISC), `296-324` (SEL), `326-362` (REM), `364-393` (ADD), `395-411` (scrollbar).

**Behavior.** Geometry is hard-coded arithmetic against `config_pe_width`/`config_pe_height`:
- 5 transport buttons in a row at `(w-144, h-15)..(w-91, h-8)`, each 9–10 pt wide, mapped right-to-left by counting comparisons (`181`), with Shift/Ctrl sending `WINAMP_BUTTONn+100/+110` variants (`170-172`).
- Time display at `(w-87, h-18)..(w-53, h-9)` toggles elapsed/remaining (`194-208`).
- Bottom-left stack, 22×18 each: ADD at x=14, REM at x=43, SEL at x=72, MISC at x=101, FILE at `w-44` (`217`, `250`, `299`, `155-183`).
- List area is `(12, 20)..(w-20, h-38)`; row = `(y-22)/fontheight + pledit_disp_offs` (`186`).
- Scrollbar: up arrow `(w-15,h-36)..(w-7,h-32)`, down `(w-15,h-31)..(w-7,h-27)` (`397-404`).
- Windowshade height 14 disables everything but the titlebar (`75`, `153`).

**Data model.** `config_pe_width`, `config_pe_height`, `pe_fontheight`, `pledit_disp_offs`.

**Dependencies.** skin bitmaps (`draw_pe_*`), `inreg()` hit test.

**MacAMP port.** MacAMP already has the layout in the SVG. Add a `HitMap` to `app/skin_controls.blood` so every zone is data, not arithmetic:

```blood
pub struct Zone { x: f32, y: f32, w: f32, h: f32, msg: Msg }
pub const PL_ZONES: [Zone; 9] = [...]   // add, rem, sel, misc, file, play, pause, stop, next/prev
```

Then `pl_panel` maps pointer position → `Zone` → `Msg`. Keep the *exact* geometry from `playlist.svg` so the skin stays truthful. Note: MacAMP's viewport is 3 rows, Winamp's is `(h-38-20)/fontheight` rows; that is a deliberate MacAMP scale decision, do not "fix" it.

**Verdict: PORT.**

**GD:** see §19.4 for the playlist window specs and the zone table.

---

### UI-02 — Row list rendering

**Source:** `Src/Winamp/PlayList.cpp:756-792`; drawing entry points `Src/Winamp/draw_pe.cpp`; colours from the skin.

**Behavior.** Rows are drawn as `N. Title` with the number width from PL-12, plain green on black; the current row is white-on-blue while the window has focus, white-on-gray when not (MacAMP reproduces exactly this at `panels.blood:pl_list_row`, using `0,0,188` blue and `120,130,138` gray). No zebra striping, no separators, no album art, no per-column layout. Row height is a single global `pe_fontheight`.

**Data model.** none.

**Dependencies.** PL-12, PL-10.

**MacAMP port.** Already correct. Two additions: (1) draw the *playing* row with a distinct marker when it is not the cursor row (Winamp shows a small play triangle in the skin's left gutter); (2) when a track is missing on disk, render it dimmed with a trailing `(missing)` from a stat cache, and never block the draw on `stat` — Winamp simply plays and fails.

**Verdict: PORT.**

**GD:** keep 224 pt column; dim = 45 % alpha of the row ink; missing marker goes after the title in 7 pt.

---

### UI-03 — Selection semantics

**Source:** `Src/Winamp/Peui.cpp:413-500` (`do_lb`), `Src/Winamp/Pledit.cpp:184-206` (right-click selection).

**Behavior.** On press inside the list:
- Ctrl not held and the clicked row is not selected → clear all, then select it.
- Shift held and an anchor exists → clear (unless Ctrl), select the inclusive range from anchor to row, keep the anchor.
- Ctrl held on a selected row → toggle it off; otherwise select it.
- The anchor (`shiftsel_1`) is set on every non-shift click.
- Right-click on an unselected row clears and selects it first, then invalidates and `UpdateWindow`s *before* the menu is shown so the selection is visible under the popup (`209-213`).

**Data model.** anchor + per-row bit (PL-10).

**Dependencies.** none.

**MacAMP port.** `Selection` from PL-10, driven from `pl_panel`'s `on_input` (which today handles `.Down { clicks }` only). Add `Mods` to the handler and implement the four cases above; keep "shift-click selects a range even without a prior anchor" (fall back to `ix` as anchor), which is what users expect and what Winamp approximates.

**Verdict: PORT.**

**GD:** the selected range uses the same blue as the current row; the current row additionally keeps a 1 px white left rule.

---

### UI-04 — Drag to reorder

**Source:** `Src/Winamp/Peui.cpp:413-500` (`do_lb` drag branch, `PlayList_swap` loop); `PlayList_swap` at `Src/Winamp/PlayList.cpp:1555-1564`.

**Behavior.** No ghost image, no insertion line. While the mouse is held and the row under the cursor differs from `move_mpos`, the code walks the selection one row at a time, swapping selected rows with their unselected neighbours, and moves the anchor with them. The result is a block-drag with live reordering, in `O(n)` swaps per row crossed. The playing row is *not* remapped, so dragging the current track away from the cursor makes the highlight jump.

Additionally: if the drag crosses a row such that the last item becomes selected, it stops (`if (!PlayList_getselect(v-1))` guard), which prevents pushing a block past the end.

**Data model.** none; the list is mutated in place.

**Dependencies.** UI-03.

**MacAMP port.** Implement as a move, not repeated swaps:

```blood
pub fn Playlist.move_block(mut p: Playlist, from: Vec<u64>, to: u64)
```

with a 4 pt drag threshold, a 1 px insertion rule drawn between rows, and — the fix — keep `ix` pointing at the same `Track` after the move (SQ-03). No ghost.

**Verdict: PORT.**

**GD:** insertion rule = 1 px solid white at 60 % alpha across the 224 pt column; drag threshold 4 pt; no autoscroll while 3 rows are visible.

---

### UI-05 — Scrolling

**Source:** `Src/Winamp/Peui.cpp:395-411` (arrow zones), `Src/Winamp/Pledit.cpp:1662` (`WM_MOUSEWHEEL`), `options_playlist.cpp:219-221` (`IDC_MOUSE_SCROLL_DOUBLE_LINES`), `src/Winamp/PlayList.cpp:544-570` (`pledit_disp_offs` origin).

**Behavior.** Scroll position is a single integer `pledit_disp_offs` (first visible row), moved by arrow clicks and by the wheel; an option doubles the wheel step. There is no scrollbar thumb drag in this file (the "vsb" zones are arrow buttons only). Drawing derives the visible range from `pledit_disp_offs` and the client height.

**Data model.** one integer.

**Dependencies.** none.

**MacAMP port.** MacAMP already has `scroll_offset` + `clamp_scroll` + `reveal` (`playlist.blood:129-161`) and wheel handling in `pl_panel`. Add `Msg.PlaylistWheel { lines: u64 }` so a future preference can change the step without touching the handler; default 1 row.

**Verdict: PORT.**

---

### UI-06 — Context menu structure

**Source:** `Src/Winamp/Pledit.cpp:119-140` (command routing), `144-344` (menu build); menu resources in `Src/Winamp/resource.h` (`PLCMD_*`, `ID_PE_*`).

**Behavior.** Five top-level menus, reachable both from the main menu and from five bottom buttons: **Misc** (sort by title/file/dir, reverse, randomize, file info, misc options), **Add** (file, directory, URL), **Rem** (remove selected, crop, remove all, remove missing), **Sel** (select all, none, invert), **List** (new/load/save playlist). The right-click in the list builds a *sixth* menu by merging the playlist menu with a Send-To submenu injected by the media library (`219-236`) and a plugin hook (`menufucker`, `259-265`), then dispatches the chosen command id back to the plugin (`264-265`).

**Data model.** command ids; the list of selected rows is read at dispatch time, never captured.

**Dependencies.** `DoTrackPopup`, ML IPC, `top_menu`.

**MacAMP port.** Reject the plugin merge; keep the five groups as a native macOS context menu (`NSMenu` via the Blood UI shell if it exposes menus, else a drawn popup per `app/skin_controls.blood`). Command set to implement now: Sort (title/file/folder), Reverse, Randomize, Remove selected, Crop to selection, Remove all, Select all/none/invert, Add files, Add folder, Save as, Reveal in Finder. Everything else (URL add, file info, remove missing) is deferred with its feature.

**Verdict: PORT-REDUCED.**

**GD:** native-looking popup, 12 pt left padding, one separator per group, no icons except "Reveal in Finder"; disabled items at 40 % ink; the sort submenu checks the active sort.

---

### UI-07 — Send To

**Source:** `Src/Winamp/Pledit.cpp:219-336`; builder `Src/Plugins/General/gen_ml/sendto.cpp:164-212`; command dispatch `223-` ; struct `mlAddToSendToStructW`.

**Behavior.** The playlist asks the library for a menu (`IPC_LIBRARY_SENDTOMENU`), the library asks every ML plugin to add items (`ML_MSG_ONSENDTOBUILD`), then either returns a command id (mode 2) or, if the plugin wants the raw paths, the playlist marshals all selected filenames into one buffer and re-sends (mode 3, `274-320`). Targets in stock Winamp: burn to CD, rip, transcode/format convert, copy to portable device, add to another playlist, add to bookmark. Hidden/curtain rows are excluded from the payload (`284-285`).

**Data model.** `{mode, hwnd, menu_id, data, data_type, build_hMenu}`.

**Dependencies.** gen_ml IPC, device plugins.

**MacAMP port.** Replace with a fixed two-item "Send To" submenu: **Add to Playlist ▸** (list of saved playlists from PR-01, appending rows without switching playback) and **Reveal in Finder**. Skip devices, burn, transcode. The marshalling trick is unnecessary: iterate selection directly.

**Verdict: PORT-REDUCED.**

---

### UI-08 — Ratings from the playlist

**Source:** `Src/Winamp/Pledit.cpp:434-463` (`setCurrentRating`), `465-505` (`setPlRating`), rating menu discovery `238-257`.

**Behavior.** Two targets: the current track and the whole selection. Path 1: `ML_IPC_SETRATING` to the library; if that returns 0 and no library is loaded, write the rating into the file's tag via `in_set_extended_fileinfoW("rating")` + `in_write_extended_fileinfo()`, after a one-time prompt (`448-459`). Path 2: `ML_IPC_PL_SETRATING` per row with a `pl_set_rating {plentry, rating}` struct. Zero means "unrated" and is written as an empty string, not `"0"`.

**Data model.** `int rating` 0..5 in the DB (MAINTABLE_ID_RATING); a tag field otherwise.

**Dependencies.** gen_ml IPC; input-plugin tag writer.

**MacAMP port.** Ratings belong to the library (DB-02), so implement in the library row + playlist row: 5 hot zones in a 60 pt gutter, click sets 1..5, click on the current value clears. Persist to the DB; do not write tags until MD-06 is scheduled.

**Verdict: PORT.**

**GD:** stars drawn as 5 × 11 pt glyphs, filled = row ink, empty = 1 px outline at 35 % alpha; hover previews the value; no labels.

---

### UI-09 — Playlist preferences

**Source:** `Src/Winamp/options_playlist.cpp:29-233`; consumed at `PlayList.cpp:775-787` (numbers/pad), `Peui.cpp:194-208` (elapsed/remaining), `PlayList.cpp:1140` (`config_riol`), `PlayList.cpp:1874-1881` (shuffle morph).

**Behavior.** One dialog: font size (1..999, `IDC_PLFONTSIZE`), custom font toggle + font picker, show track numbers, zero-pad numbers, text direction (auto/LTR/RTL), scrollbar width, double-line wheel, default extension for "add URL", read-titles-on-load, manual playlist advance, shuffle morph rate slider 0..50.

**Data model.** ~10 ini keys under `[Winamp]`.

**MacAMP port.** Split: (a) *visual* options (font size, numbers, zero-pad, direction) into the skin/config model; (b) *behaviour* options (manual advance, read titles on load, wheel lines) into `app/state.blood` as fields with defaults; (c) drop custom font (the skin owns typography), scrollbar width, default extension, morph rate (SQ-02 keeps a fixed 0).

**Verdict: PORT-REDUCED.**

**GD:** if a Preferences window exists, this is a 2-column sheet: "Display" (numbers, zero-pad, font size 7–11 pt, direction) and "Behaviour" (manual advance, read titles on load, wheel lines). Live preview row at the top showing one sample line rendered with the current settings.

---

### UI-10 — Windowshade

**Source:** `Src/Winamp/Pledit.cpp:383-386` (double-click titlebar), `387-430` (shade-aware hit test uses `config_pe_height != 14` everywhere), `Src/Winamp/Peui.cpp:75-87`.

**Behavior.** Shade height is exactly 14 px; in that state only the titlebar and the transport buttons respond. The whole UI is written as "if not shaded, do the rest", so shade is a first-class mode, not an overlay.

**Data model.** `config_pe_height == 14`.

**MacAMP port.** MacAMP's playlist window has no shade mode. Add `State.pl_shaded: bool` and render only `panel_titlebar` + the 3-row list collapsed to 1 row (14 pt at 1× scale is unreadable at MacAMP's 275 pt width; use 22 pt). Keep the same double-click affordance and the same key (`l`).

**Verdict: PORT.**

**GD:** shaded playlist = 275 × 22 pt: title, `N tracks · H:MM:SS` right-aligned in 7 pt mono, no scrollbar.

---

### UI-11 — OS drag-and-drop

**Source:** `Src/Winamp/Pledit.cpp:1612` (`WM_DROPFILES`); file→playlist add path `PlayList.cpp:1678-1683` (`addfromdlg`).

**Behavior.** Dropping files calls `PlayList_addfromdlg` which builds a `WinampPlaylist` and hands the null-delimited list to `playlistManager->LoadFromDialog`; each item is either expanded (playlist/dir) or appended. Drop position is ignored — files always append.

**Data model.** none.

**Dependencies.** PF-06, PF-08.

**MacAMP port.** Accept file/folder drops on `pl_panel` *and* on the main window; expand via PF-08; insert at the drop row when the drop lands inside the list (an improvement over append-always, and it matches Finder semantics). Reject streams dropped as text unless they parse as `http(s)://`.

**Verdict: PORT.**

**GD:** during a drag, outline the list at 1 px white 40 %; show a horizontal insertion rule at the target row.

---

## 7. Sequencing

### SQ-01 — Advance policy at EOF

**Source:** `Src/Winamp/PlayQueue.cpp:14-108`; next-position helper `Src/Winamp/PlayList.cpp:1585-1637`.

**Behavior.** On end-of-file, in order:
1. If converting, finish the conversion and stop (`16-20`).
2. Ask for an override: `IPC_GET_NEXT_PLITEM`; if a plugin returns an index, jump to it and play (`26-34`).
3. Else if the list is non-empty and not "stop after current":
   - **manual advance on** (`config_pladv == 0`): if repeat is off and the current item is not a hidden sub-item, full stop (`39-45`); otherwise replay the same track.
   - **shuffle off**: `advance(1)`; at the end, wrap if repeat, else stop (`46-59`).
   - **shuffle on**: pick a new random position; if it would repeat the same track and the list is longer than 1, draw again (`62-77`). Special case: if the list was just cleared while playing, go to row 0 (`83-87`).
4. Else stop (`93-103`).

The `g_fullstop` global is set to 1 during the decision and 2 before stopping, so that `StopPlaying` can distinguish "natural end" from "user stop" (`23`, `56`, `101`).

**Data model.** flags: `config_pladv`, `config_repeat`, `config_shuffle`, `g_stopaftercur`, `plcleared`.

**Dependencies.** player transport.

**MacAMP port.** MacAMP's `Playlist.next` (`playlist.blood:225-245`) covers sequential/shuffle/repeat but has no manual-advance mode and no stop-after-current. Add an explicit policy function so the matrix is testable in `app/playlist_tests.blood`:

```blood
pub enum OnEnd { Play(u64), Restart, Stop }
pub struct AdvPolicy { manual: bool = false, stop_after_current: bool = false }
pub fn Playlist.on_end(mut p: Playlist, pol: AdvPolicy) -> OnEnd
```

Matrix to implement exactly: manual → `Restart` (unless stop_after_current → `Stop`); sequential, not last → `Play(next)`; sequential, last, repeat → `Play(0)`; sequential, last, no repeat → `Stop`; shuffle → same but via `order`/`pos` with the "same track twice in a row" guard. `Restart` must not re-add to history (HI-03 depends on this).

**Verdict: PORT.**

---

### SQ-02 — Shuffle table and morph

**Source:** `Src/Winamp/PlayList.cpp:1752-1897`.

**Behavior.** Shuffle is a **permutation array** `rnd_rtable[0..ls)` of indices, rebuilt when the list size changes or `rnd_listmodified` is set, and *incrementally patched* on add (`1759-1795`) and delete (`1797-1819`) so the current shuffle order survives edits. On first run it pins the current track at position 0 (`1855-1861`), which is why Winamp resumes shuffle where you left off. When the end is reached with repeat on, it **partially reshuffles**: for each `x`, shuffle within a window of `max(ls * config_shuffle_morph_rate / 100, 2)` (`1874-1881`) — so a morph rate of 50 guarantees half the library plays before any repeat.

**Data model.** `int *rnd_rtable; int rnd_lastls; int rnd_i; int rnd_listmodified;`

**Dependencies.** `warand()`.

**MacAMP port.** MacAMP already has `order: Vec<u64>` + `pos` + seeded RNG (`playlist.blood:106-125`), but rebuilds the permutation from scratch on every add/remove, which loses the "no repeats until the cycle ends" property after an edit. Adopt the incremental patch:

```blood
priv fn Playlist.shuffle_insert(mut p: Playlist, at: u64)   // splice index into order, shift >at
priv fn Playlist.shuffle_remove(mut p: Playlist, at: u64)   // drop + decrement >at
```

and implement morph on wrap: reshuffle with a window of `len/2`. Keep `seed` so a given seed replays identically in tests.

**Verdict: PORT.**

---

### SQ-03 — Keep the playing item across list edits

**Source:** `Src/Winamp/PlayList.cpp:1948-1965` (`PlayList_mark`/`restore`), used by sort `1967-1980`, reverse `1982-1991`, randomize `1993-2002`; also delete `864-889` and swap `1555-1564`.

**Behavior.** Before any reordering, the current row is tagged (`tmp = 1`), the list is reordered, then `list_pos` is set to wherever the tag ended up. Sorting therefore keeps the *track* playing while its row number changes. Delete does the same arithmetic inline (`876-882`) and sets `g_has_deleted_current` if the playing row itself was removed.

**Data model.** 1 bit per entry (`tmp`).

**Dependencies.** none.

**MacAMP port.** MacAMP has the same problem and no solution: `ix` is an index, so sorting jumps playback to a different track. Fix by identity, not by tag:

```blood
// find by path (paths are unique in the list by construction; enforce on add)
priv fn find_track(p: Playlist, path: str) -> std.Option<u64>
pub fn Playlist.sort_by(mut p: Playlist, which: SortBy)
```

Pattern for every reorder: `let cur = p.current_path(); …reorder…; p.ix = find_track(cur) ?? clamp(ix)`. Duplicate paths: Winamp allows them (and `MergePlaylist` dedupes only when merging, `MergePlaylist.cpp:201-226`), so `find_track` must return the *first* match and the list must remember a duplicate ordinal if we later care. For now: first match.

**Verdict: PORT.** This is the highest-value single fix in this document.

---

### SQ-04 — Next-item preview

**Source:** `Src/Winamp/PlayList.cpp:1585-1637`.

**Behavior.** Returns the index that would play next *without* mutating anything, honouring manual advance (returns current), shuffle (peeks `rnd_rtable[rnd_i+1]`), and repeat at the end (`0` or `-1`). Used by the UI to show "next up" in tooltips and by `main_buttons`.

**Data model.** none.

**Dependencies.** SQ-02.

**MacAMP port.** `pub fn Playlist.peek_next(p: Playlist, pol: AdvPolicy) -> std.Option<u64>` — share the body with `on_end` so they cannot diverge. Surface it in the playlist footer (`Next: <title>`) and in the library's "Up Next".

**Verdict: PORT-REDUCED.**

---

### SQ-05 — Next-item override hook

**Source:** `Src/Winamp/wa_ipc.h:2277-2303`; consumer `Src/Winamp/PlayQueue.cpp:26-34`; documentation of intent at `wa_ipc.h:326`.

**Behavior.** Any window may subclass `WM_WA_IPC` and answer `IPC_GET_NEXT_PLITEM` / `IPC_GET_PREVIOUS_PLITEM` with an index, overriding the playlist's decision. This is how the third-party "Jump To File Extra" queue and "play next" features work — the queue itself is **not in this source tree** (`Src/Plugins/General/` contains only crasher, ff, hotkeys, ml, tray).

**Data model.** none in-tree.

**Dependencies.** Win32 message subclassing.

**MacAMP port.** **Reject** the IPC. The capability is worth having, but it must be an in-process queue (QU-03), not a message hook.

**Verdict: REJECT.**

---

## 8. Media library shell

### ML-01 — The library window

**Source:** `Src/Plugins/General/gen_ml/main.cpp:964-971` (control classes), `973-998` (nav tree begin/end update, plugin load), `1000-1007` (minimised mode, show command).

**Behavior.** One top-level window with a **navigation tree on the left and a plugin-owned child window on the right**. Each plugin inserts a tree node during `loadMlPlugins()`; clicking a node sends `ML_MSG_TREE_ONCREATEVIEW` and the returned `HWND` is parented into the right pane. The window can open minimised to a "now playing" strip (`1000-1003`), and is shown from the main player via `WINAMP_SHOWLIBRARY` (`1006`).

Three list controls are registered up front (`964-971`): a smooth-scroll list, a header+icon list, and a folder browser — i.e. every plugin view is one of three widget types.

**Data model.** tree of `{text, invariant id, image, style, context pointer}`; the context pointer is what the plugin receives back on click.

**Dependencies.** `MLNavCtrl` (nu), plugin DLLs, gen_ml IPC.

**MacAMP port.** One window, two panes, no plugin hosting:

```
+-------------------------- MacAMP Library (550 x 232) --------------------------+
| [ Local Media ]  52,318 tracks                          [search____________]  |
+----------------+-------------------------------------------------------------+
| > Local Media  |  #   Title            Artist        Album        Time  ★      |
|   Music        |  1   ...                                                      |
|   Recently...  |                                                             |
| > Playlists    |                                                             |
| > History      |                                                             |
| > Bookmarks    |                                                             |
| > Podcasts     |                                                             |
+----------------+-------------------------------------------------------------+
| 42 selected · 3:12:07                                    [Send To ▾] [Play]  |
+-------------------------------------------------------------------------------+
```

Model: `pub enum LibSection { Music, RecentlyAdded, RecentlyPlayed, TopRated, Playlists, History, Bookmarks, Podcasts }` plus `LibState { section, selected: Selection, scroll, sort: SortBy, filter: str }` in `app/library.blood`. Sidebar is a fixed `Vec<LibSection>`; no plugin registration, no images beyond the 9×9 glyph set.

**Verdict: PORT-REDUCED.**

**GD:** §19.5.

---

### ML-02 — Plugin tree protocol

**Source:** `Src/Plugins/General/gen_ml/ml.h:22-24` (header versions), `97` (`ML_MSG_TREE_ONCREATEVIEW`), `99` (`ML_MSG_TREE_ONCLICK`), `122` (`ML_MSG_ONSENDTOBUILD`), `143` (`ML_MSG_CONFIG`), `463`/`470` (send-to context fields).

**Behavior.** A C ABI: `{version, description, init, quit, messageproc}`. Messages are `WM_ML_IPC` with `param1 = context`, `param2/3` varying; `ML_MSG_TREE_ONCREATEVIEW` returns an `HWND` (0 = "not mine"), `ML_MSG_TREE_ONCLICK` passes an action type, `ML_MSG_ONSENDTOBUILD` mutates an `HMENU`, `ML_MSG_CONFIG` returns a preferences page.

Header versioning is by magic number: `MLHDR_VER 0x17` for 5.66+, `0x16` for 5.64–5.65, `0x15` older, and the loader accepts all three with different string widths (`22-24`, `33-37`).

**Data model.** untyped `intptr_t` context + per-message structs.

**Dependencies.** DLL loading, Win32 messages.

**MacAMP port.** **Reject.** There is nothing to host: MacAMP's library sections are compiled in. The one idea worth keeping is that a *section* is data (`LibSection`) and a *view* is a function over the DB, which the port gets for free.

**Verdict: REJECT.**

---

### ML-03 — Column model

**Source:** `Src/Plugins/General/gen_ml/fileview.cpp:34` (`sortColumn`), `942-946` (toggle direction), `1237-1259` (`FileView_OnSetSort`), `1301-1322` and `1401-1402` (column removal/insertion preserving order), `378` (comparator, English-locale `CompareStringW`).

**Behavior.** Columns are a dynamic array of `{id, width, title}`. Sorting is single-column; clicking the current column flips `bAscending` (`942`). Before any structural change the code saves `sortColumn`, sets it to `(UINT)-1`, changes the columns, then restores it (`1321-1322`, `1401-1402`) — because the sort column is stored as a *column id* that may vanish. Widths and order are persisted per view by name in the plugin's ini.

Comparisons use an explicit **English** locale (`378`), not the user locale — so accented titles sort as if English. That is a bug Winamp shipped with.

**Data model.** `{columns: [{id, width}], sortColumn, bAscending}` per view.

**Dependencies.** header control, ini.

**MacAMP port.** In `app/library.blood`:

```blood
pub struct Col { id: u32, width: f32, title: str }
pub struct LibView {
    cols: Vec<Col> = Vec.new()
    sort_col: u32 = 0u32
    sort_asc: bool = true
    scroll: u64 = 0u64
}
pub fn LibView.on_header_click(mut v: LibView, col: u32)
```

Sort keys per column id, with stable sort and the same ascending toggle. Persist `{sort_col, sort_asc, widths}` in the library config. Use the system locale for comparison (fix the English-locale bug) but keep a plain byte-compare fallback for tests.

**Verdict: PORT.**

**GD:** §19.6.

---

### ML-04 — Asynchronous row metadata

**Source:** `Src/Plugins/General/gen_ml/fileview.cpp` (per-row text/discovery callbacks; the view asks the model for a column's text and the model may return "unknown yet"), `ml_local/fileview_meta.cpp`.

**Behavior.** A list of 50k rows cannot be filled synchronously. The view requests text for *visible* rows only; missing metadata is filled by a background pass that invalidates just those rows. This is the same lazy-fill idea as PL-11, one level up (column text instead of title).

**Data model.** none; the view holds an index into the model's result set.

**Dependencies.** the DB's row cache.

**MacAMP port.** Implement as a per-frame budget, not a thread: on each `Msg.Tick`, resolve metadata for at most 32 rows in the visible window whose `Track.cached` is false. This is the same mechanic as PL-11 and should share the function (`enrich_visible`).

**Verdict: PORT-REDUCED.**

---

### ML-05 — Send-To menu merge

**Source:** `Src/Plugins/General/gen_ml/sendto.cpp` (menu build, add handler, command dispatch); struct and message ids `ml.h:463`, `ml.h:470`, `ml_ipc_0313.h`.

**Behavior.** The library owns a `mlAddToSendToStructW` pipeline: plugins append menu items with a callback, and on selection either handle it themselves or ask for the data (mode 2 returns an id, mode 3 marshals filenames). Items are appended with submenus so the top-level menu stays short.

**Data model.** `{mode, hwnd, menu_id, data, data_type, build_hMenu, context}`.

**Dependencies.** ML IPC, HMENU.

**MacAMP port.** One function builds the menu from a static target table (UI-07). No callbacks, no modes.

**Verdict: PORT-REDUCED.**

---

### ML-06 — Preferences pages from plugins

**Source:** `Src/Plugins/General/gen_ml/ml.h:143` (`ML_MSG_CONFIG`); example `Src/Plugins/Library/ml_history/Main.cpp:120-127`.

**Behavior.** Each plugin returns an `HWND` property sheet page; gen_ml concatenates them into one preferences dialog. Pages can be added/removed at runtime when a plugin loads/unloads.

**Data model.** none.

**Dependencies.** property sheets.

**MacAMP port.** **Reject.** One preferences surface, owned by the app.

**Verdict: REJECT.**

---

## 9. Local media database

### DB-01 — The NDE engine

**Source:** `Src/nde/nde.h:19-63` (signatures, record constants, index constants, filter kinds, permissions), `Src/nde/Database.h:26-46` (the entire public API: `OpenTable`, `CloseTable`), `Src/nde/Field.h` (field type model), `Src/nde/Table.h`, `Src/nde/Index.h`.

**Behavior.** A hand-rolled record store:
- A table is one file with a column-definition record (`FIELDS_RECORD_NUM 0`) and an index-definition record (`INDEX_RECORD_NUM 1`), then variable-length records.
- Fields are typed (`FIELD_STRING`, `FIELD_INTEGER`, `FIELD_INT64`, `FIELD_DATETIME`, `FIELD_LENGTH`, `FIELD_FILENAME`, …) and self-describing inside each record, so adding a column does not rewrite the file.
- Scanners are positional cursors with `First/Next/EOF/GetFieldByID/NewFieldByID`.
- Filtering is a linked list of `FILTER_AND/OR/NOT` nodes applied by the scanner.
- One primary index (`PRIMARY_INDEX 255`) plus secondary indexes by column id.

There is a non-Windows branch (`nde.h:16`, `Database.h:36-40`) with `char*` paths — the engine was ported to POSIX once, which matters: it means the design is portable, not that the code is.

**Data model.** per record: N self-describing fields; per table: column defs + index defs + rows + free list.

**Dependencies.** `nde.dll` or static link; `pfc`/`nu` for strings.

**MacAMP port.** **Reject the engine.** Reasons, in order: (1) it is unversioned binary with no repair path — the ml_local code defends against corruption with `reindex_561`/`reindex_564` flags (`ml_local.cpp:1189-1198`), which is a smell; (2) the whole point of NDE was to avoid shipping a database on 1999 hardware; (3) a 42-column media schema is a textbook relational table.

Use **SQLite** if Blood 0.0.25 can bind `libsqlite3` (macOS ships it; confirm the interop path in `blood guide`). If it cannot, use the flat design in DB-13. Either way the *schema* below is the port, not the engine.

**Verdict: REJECT.**

---

### DB-02 — The media schema

**Source:** `Src/Plugins/Library/ml_local/ml_local.h:68-108` (41 column ids), `ml_local.cpp:1095-1142` (creation, types, index).

**Behavior.** One table, 41 columns, one index on `filename`. Types as created in `CreateFields`:

| ID | Field | Type | Notes |
|---|---|---|---|
| 0 | filename | FILENAME | indexed (`1141`) |
| 1 | title | STRING | |
| 2 | artist | STRING | |
| 3 | album | STRING | |
| 4 | year | INTEGER | |
| 5 | genre | STRING | |
| 6 | comment | STRING | |
| 7 | trackno | INTEGER | |
| 8 | length | LENGTH | **seconds** (`ml_local.h:76`) |
| 9 | type | INTEGER | 0 audio, 1 video |
| 10 | lastupd | DATETIME | db update time |
| 11 | lastplay | DATETIME | |
| 12 | rating | INTEGER | 0–5 |
| 14 | tuid2 | STRING | legacy Gracenote id, "Don't use this anymore!!!" (`:81`) |
| 15 | playcount | INTEGER | |
| 16 | filetime | DATETIME | mtime |
| 17 | filesize | INT64 | **bytes** since 5.7, was KB (`:84`) |
| 18 | bitrate | INTEGER | kbps |
| 19 | disc | INTEGER | |
| 20 | albumartist | STRING | |
| 21 | replaygain_album_gain | STRING | stored as text |
| 22 | replaygain_track_gain | STRING | stored as text |
| 23 | publisher | STRING | |
| 24 | composer | STRING | |
| 25 | bpm | INTEGER | |
| 26 | discs | INTEGER | total |
| 27 | tracks | INTEGER | total |
| 28 | ispodcast | INTEGER | |
| 29 | podcastchannel | STRING | |
| 30 | podcastpubdate | DATETIME | |
| 31 | GracenoteFileID | STRING | |
| 32 | GracenoteExtData | STRING | |
| 33 | lossless | INTEGER | |
| 34 | category | STRING | |
| 35 | codec | STRING | |
| 36 | director | STRING | video |
| 37 | producer | STRING | video |
| 38 | width | INTEGER | video |
| 39 | height | INTEGER | video |
| 40 | mimetype | STRING | |
| 41 | dateadded | DATETIME | |

**Data model.** as tabled. Note two unit traps: `length` is seconds (not ms like the playlist) and `filesize` changed units mid-version.

**Dependencies.** NDE field types.

**MacAMP port.** New file `app/db.blood`, schema subset — drop 31, 32 (Gracenote) and 14 (legacy id); keep the rest:

```sql
CREATE TABLE media (
  id INTEGER PRIMARY KEY,
  path TEXT NOT NULL UNIQUE,          -- absolute, NFC-normalized
  title TEXT, artist TEXT, album TEXT, albumartist TEXT,
  genre TEXT, year INTEGER, trackno INTEGER, disc INTEGER,
  tracks INTEGER, discs INTEGER,
  length_s INTEGER,                    -- seconds, per Winamp
  bitrate INTEGER, codec TEXT, lossless INTEGER,
  size INTEGER, mtime INTEGER, added INTEGER, lastupd INTEGER,
  lastplay INTEGER, playcount INTEGER DEFAULT 0,
  rating INTEGER DEFAULT 0,
  comment TEXT, composer TEXT, publisher TEXT, bpm INTEGER,
  category TEXT, mimetype TEXT,
  width INTEGER, height INTEGER, director TEXT, producer TEXT,
  ispodcast INTEGER DEFAULT 0, podcastchannel TEXT, podcastpubdate INTEGER
);
CREATE INDEX media_path ON media(path);
CREATE INDEX media_artist ON media(artist, album, disc, trackno);
CREATE INDEX media_added ON media(added);
```

Keep `length_s` (seconds) in the DB to match the query language and the `hh:mm:ss` formatter; convert once at the boundary to `Track.length_ms`.

**Verdict: PORT.**

---

### DB-03 — Locate a file in the DB

**Source:** `src/Plugins/Library/ml_local/add.cpp:90-106` (`FindFileInDatabase`), `ml_local.cpp:1141` (index), `remove.cpp:6` (`RemoveFileFromDB`).

**Behavior.** Scans the `filename` index for the exact path; if not found, it retries with the **short (8.3) name** and, on a hit, rewrites the record's filename to the long form (`98-103`). `RemoveFileFromDB` scans the same index and deletes the record. The index is a plain NDE secondary index, so lookup is a linear scan of index entries — fine for 100k rows on 2005 hardware, nothing to preserve.

**Data model.** unique-ish path key (not enforced).

**Dependencies.** NDE scanner.

**MacAMP port.** `UNIQUE` on `path`, plus:

```blood
pub fn Db.find(mut d: Db, path: str) -> std.Option<u64>
pub fn Db.upsert(mut d: Db, move r: Row) -> u64
```

Normalize paths once at every entry point (NFC, `realpath` when the file exists, no trailing slash). Do **not** port 8.3 handling; on APFS that has no meaning. Duplicate detection by `path` also fixes Winamp's ability to hold two rows for the same file after a rename.

**Verdict: PORT** (with normalization).

---

### DB-04 — Scan: add, update, remove-missing

**Source:** `Src/Plugins/Library/ml_local/bgscan.cpp:143` (`ScanFolder`), `223` (`ScanThreadProc`), `305-318` (background single folder), `373-405` (folders via APC), `528`/`703` (`Scan_BackgroundScan`), `716` (`RemoveFiles`), `263-272` (`Scan_Cancel`, `Scan_Kill`), `25` (`SyncTable`), `43` (`SupportedType`), `64` (`CountFolder`).

**Behavior.** A worker thread walks each watched folder with `FindFirstFile/FindNextFile`, filters by a hard-coded extension list (`SupportedType`, `43`), and for each hit calls `addFileToDb` with `onlyupdate` semantics. Progress is reported through `volatile int *scanned/*found` counters, so the UI can show a live count without locking. Cancellation is a Win32 event pair, polled at each directory and each file (`33-41`).

`RemoveFiles` (`716`) is the "remove missing files" pass: for every record, stat the path; if gone, delete the record. It runs as its own APC with its own progress dialog (`842`).

Watchers are not used — scans are on demand or on startup, not on directory change.

**Data model.** folder list in ini; per-record `lastupd`, `filetime`.

**Dependencies.** `FindFirstFile`, thread pool APCs.

**MacAMP port.** `app/scanner.blood`:

```blood
pub struct ScanJob { roots: Vec<str>, remove_missing: bool = false, meta: bool = true, guess: bool = false }
pub struct ScanProgress { scanned: u64, found: u64, removed: u64, done: bool, cancel: bool }
pub fn scan_start(mut s: State, job: ScanJob) needs { std.sys.Fs }
pub fn scan_tick(mut s: State) -> ScanProgress      // drains a bounded batch per frame
```

Do it incrementally on the main thread (200 files/tick) rather than with a thread: the UI must show progress, cancellation must be instant, and Blood's concurrency story is one more thing to get wrong for no benefit at personal-library scale. Walk with a sorted directory listing so results are deterministic; skip dotfiles and packages (`.app`, `.band`) so a scan of `~/Music` cannot wander into an app bundle. Cancellation must leave already-added rows committed — Winamp's does.

Extension list: derive from the decoders MacAMP actually has, and say so in the UI ("Scans for mp3, m4a, flac, ogg, wav, …") rather than shipping a silent list.

**Verdict: PORT.**

**GD:** §19.7 (scan progress strip).

---

### DB-05 — Add-file pipeline

**Source:** `Src/Plugins/Library/ml_local/add.cpp:160` (`addFileToDb`), `177` (`FindFileInDatabase` call), `230-338` (field population), `324` (Gracenote fields), `340-386` (guessing), `399-412` (`IPC_GET_BASIC_FILE_INFOW` fallback), `415-429` (defaults), `23` (metadata getter).

**Behavior.** Ordered steps:
1. Look up the path; if present and `onlyupdate` says so, load the record into the scanner instead of creating one (`177`).
2. Stat for size and mtime (`MAINTABLE_ID_FILESIZE`, `FILETIME`).
3. Read each metadata field by name through the metadata service (`23`: `AGAVE_API_METADATA->GetExtendedFileInfo`). Empty results are skipped so existing values survive.
4. Parse `n/m` into track/disc plus totals.
5. If too few of title/artist/album/track are present, guess from the path (`341`: threshold is 4 missing fields, or 1 when "guess if any" is enabled).
6. Ask the player for basic info as a fallback (`399`) — this is the input plugin's view of the file, which is more reliable than the tag reader for exotic formats.
7. Title defaults to the base name (`415-424`); empty fields are removed from the record (`426-429`) rather than stored as `""`.

**Data model.** one row per file; missing fields absent.

**Dependencies.** AGAVE metadata service, player IPC, `nde_scanner`.

**MacAMP port.** `pub fn enrich(mut d: Db, path: str, opts: EnrichOpts) -> Row`:
- read tags via `sound.files.read_tags` (MD-01 — mp3/FLAC/WAV/AIFF/MP4 are already handled);
- fill only empty fields, never overwrite;
- `length_s` from the decoder or the tag, whichever is present;
- title fallback = base name without extension;
- store `NULL`, not `''`, for missing values so `ISEMPTY` queries (DB-07) behave.

**Verdict: PORT.**

---

### DB-06 — Remove from library vs. delete files

**Source:** `Src/Plugins/Library/ml_local/view_media.cpp:631-680` (`RecycleSelectedItems`), `771-780` (`removeSelectedItems(physical)`), `1839` (menu path); `remove.cpp:6`; `ml_subclass.cpp:37` (`IDM_REMOVE_UNUSED_FILES`).

**Behavior.** Two distinct commands sharing a UI affordance:
- **Remove from library**: DB row deleted, file untouched.
- **Physically delete**: `SHFileOperationW` with `FOF_ALLOWUNDO` — the Recycle Bin, not `DeleteFile`, and then the row is removed. The loop continues on error and does not report partial failure (`674-680`).

**Data model.** none.

**Dependencies.** shell file ops.

**MacAMP port.** `NSFileManager.trashItem` semantics — i.e. move to Trash, never unlink. Two menu items, one confirmation sheet that names the count and shows the *first* path, and it must say "Move to Trash" not "Delete". Partial failures are collected and reported once ("3 of 12 could not be moved").

**Verdict: PORT.**

**GD:** the destructive item is the only red-ink text in the app; see §19.8.

---

### DB-07 — Smart-view query language

**Source:** `Src/Plugins/Library/ml_local/queries.txt:1-70`; parser `queries.cpp`; consumer `view_media.cpp`.

**Behavior.** A small text language, documented in-tree:
- form: `<field> <op> <value> [<logic> <field> <op> <value> ...]`;
- fields include `TYPE, FILENAME, LENGTH, ARTIST, ALBUM, ALBUMARTIST, TITLE, TRACKNO, GENRE, YEAR, COMMENT, COMPOSER, DISC, FILESIZE, FILETIME, LASTUPD, LASTPLAY, RATING, PLAYCOUNT, PUBLISHER, DIRECTOR, PRODUCER, CATEGORY, REPLAYGAIN_*, BITRATE, TRACKS, DISCS, ISPODCAST, PODCASTCHANNEL, PODCASTPUBDATE, LOSSLESS`;
- operators `= != < > <= >= HAS NOTHAS LIKE BEGINS BEGINSLIKE ENDS ISEMPTY ISNOTEMPTY`;
- `LENGTH` accepts `90`, `1:30`, `0:01:30`;
- dates are bracketed and may be relative: `[3 days ago]`, `[yesterday noon]`, `[5 mn before may 30th]`, `[now]`;
- logic: `&& & AND`, `|| | OR`, `! NOT`.

`LIKE` ignores `the` and whitespace — an "intelligent" title match.

**Data model.** parse tree of comparisons; today it is evaluated by NDE scanners with an index hint.

**MacAMP port.** Do **not** port the parser initially. Model the *default* views as typed predicates (DB-08) and add a **simple filter box** that compiles to one `LIKE`-style predicate over title/artist/album (what people actually type). If the query language is wanted later, port it as a compiler to SQL — the grammar above is small enough to do properly in ~200 lines, and `queries.txt` is its spec.

Decision recorded: the relative-date syntax is the only genuinely clever part (`[3 days ago]` staying live as the view re-opens), and DB-08's "Recently added" needs exactly that. So implement **relative dates** in the view definition even though the general language is deferred.

**Verdict: PORT-REDUCED.**

---

### DB-08 — Default smart views

**Source:** `Src/Plugins/Library/ml_local/ml_local.cpp:543-552` (the default table), `566-577` (per-view `mv_sort_by`/`mv_sort_dir`/`columnN`/`nbcolumns`), `529` (audio view when no views exist), `586-590` (auto-add position, save).

**Behavior.** Seven defaults, each with a query, a default sort column, and a default column list (byte-encoded ids, `0xff` terminated):

| View | Query | Sort col | Columns |
|---|---|---|---|
| Audio | `type = 0` | — (added only when none exist, `529`) | — |
| Video | `type = 1` | 10 `LASTPLAY` | 7,1,5,30,6,3,32,8,9,10 |
| Most Played | `playcount > 0` | 9 `PLAYCOUNT` | 9,0,1,2,3,10 |
| Recently Added | `dateadded > [3 days ago]` | 33 `DATEADDED` | 33,0,1,2,3 |
| Recently Modified | `lastupd > [3 days ago]` | 11 `LASTUPD` | 11,0,1,2,3 |
| Recently Played | `lastplay > [2 weeks ago]` | 10 `LASTPLAY` | 10,9,0,1,2,3 |
| Never Played | `playcount = 0 \| playcount isempty` | 0 `ARTIST` | 0,1,2,3 |
| Top Rated | `rating >= 3` | 8 `RATING` | 8,9,0,1,2,3 |

Note the column-id space here is `MEDIAVIEW_COL_*` (`ml_local.h:366-400`), **not** `MAINTABLE_ID_*` — e.g. 33 is `DATEADDED` and 30 is `DIRECTOR`, whereas in the table id space 30 is `podcastpubdate`. Confusing the two is the easiest bug to make when reading this code.

**Data model.** per view: `{name, query, sort_by, sort_dir, columns[], image}`; persisted as one `.m3u`-adjacent metafile per view in `Plugins/ml/queries/`.

**Dependencies.** DB-07 parser, DB-09 persistence.

**MacAMP port.** Hard-code as `LibSection` → definition:

```blood
pub struct LibQuery {
    title: str = ""
    /// SQL fragment, no user input.
    where_sql: str = ""
    order_by: str = ""
    cols: Vec<u32> = Vec.new()
}
pub const LIB_VIEWS: [LibQuery; 7] = [...]
```

Keep Winamp's *choices* (including "recently added = last 3 days", which is a slightly odd window) but fix two things: "Never Played" must not exclude rows whose `playcount` is NULL (use `COALESCE(playcount,0) = 0`), and "Top Rated" at `>= 3` is fine but show the star column.

**Verdict: PORT.**

**GD:** §19.5 (the sidebar labels are these seven plus the non-DB sections).

---

### DB-09 — Per-view persistence

**Source:** `ml_local.cpp:560-577`; loader `makemetafn`/`makeQueryString` in the same file.

**Behavior.** For each view a small ini-like file holds `mv_sort_by`, `mv_sort_dir`, `column0..N`, `nbcolumns`. The query string itself is the *filename* of the metafile (a hash/escaped form), which is why renaming a view does not change its file.

**Data model.** `{sort_by, sort_dir, columns[], count}`.

**Dependencies.** `C_Config`.

**MacAMP port.** Store in one JSON blob alongside other app config: `"views": {"RecentlyAdded": {"sort_col": 33, "asc": false, "widths": [120, 200, ...]}}`. Keyed by the enum name, not by a hashed filename. Migration: if a key is missing, fall back to the `LIB_VIEWS` default.

**Verdict: PORT.**

---

### DB-10 — Schema migration by reindex flags

**Source:** `ml_local.cpp:1189-1200` (`reindex_561`, `reindex_564`), `1182-1186` (`OpenTable`, `EnableRowCache`, `CreateFields`), `1211-1234` (close/sync).

**Behavior.** Because NDE could add columns but not compute new values, each schema change is paired with a one-shot "reindex" ini flag: if unset, delete and rebuild the table (or re-read every file), then set it. `reindex_564` is a second pass after `reindex_561` because 5.61's pass was incomplete.

**Data model.** flag per schema generation.

**Dependencies.** NDE.

**MacAMP port.** `user_version` pragma (SQLite) plus explicit `ALTER TABLE` migrations in an ordered list; run inside one transaction and abort the app's DB open on failure with a message pointing at the file. Never delete the library to migrate.

**Verdict: PORT-REDUCED.**

---

### DB-11 — Row cache and sync

**Source:** `ml_local.cpp:1185` (`EnableRowCache`), `25` (bgscan `SyncTable`), `1211-1234` (close), `ml_local.cpp:1202`-adjacent dirty flag.

**Behavior.** NDE keeps recently read rows in memory because random reads from a flat file are slow; the table is explicitly synced on close and after bulk scans. A crash loses recent writes — the code has no journal.

**Data model.** none.

**Dependencies.** NDE.

**MacAMP port.** **Reject.** SQLite in WAL mode gives the same cache and, unlike NDE, survives a crash.

**Verdict: REJECT** (superseded by DB-01's replacement).

---

### DB-12 — Library stats broadcast

**Source:** `ml_local.cpp` (item count pushed after scans), `api_stats`.

**Behavior.** After a scan the plugin increments counters and the app broadcasts them (`IPC_UPDATE_URL`-adjacent stats), so the main window can show "52,318 tracks" without querying.

**Data model.** counters.

**Dependencies.** `api_stats`.

**MacAMP port.** Compute on demand: `SELECT COUNT(*), SUM(length_s) FROM media` cached in `State.lib_stats` and invalidated after any scan/add/remove. One query, no bus.

**Verdict: PORT-REDUCED.**

---

### DB-13 — Fallback store if SQLite is unavailable

**Source:** none (design response to DB-01).

**Behavior.** If Blood 0.0.25 cannot bind `libsqlite3`, the DB must still work.

**Data model.** Two files in `~/Library/Application Support/MacAMP/library/`:
- `media.journal` — append-only JSONL, one row per add/update/delete (`{"op":"u","path":...,"title":...}`), fsync per batch;
- `media.snapshot` — full compacted JSON array, written atomically by temp+rename every N (e.g. 500) journal entries or on quit.
At startup: load snapshot, replay journal, compact if the journal exceeds the snapshot size.

**Dependencies.** `std.json` (verify presence; otherwise a hand-rolled line reader — the records are flat and machine-written).

**MacAMP port.** Same public functions as the SQLite path (`find/upsert/remove/query`), selected at compile time by one constant so views do not care.

**Verdict: DEFER** (only if the SQLite binding does not exist).

---

## 10. Metadata and Gracenote

### MD-01 — Field-name metadata API

**Source:** `ml_local/add.cpp:20-24` (the getter), `260-322` (per-field calls), `ml_local.h` `DB_FIELDNAME_*` constants.

**Behavior.** One call, `GetExtendedFileInfo(path, "artist", buf, len)`, with a fixed vocabulary of field names shared between the tag reader, the DB columns, and the query language. `DB_FIELDNAME_replaygain_track_gain` is a *column name* used as a metadata name — the vocabulary is really "whatever the readers agree on".

**Data model.** string fields in, string out; numbers converted at the call site.

**Dependencies.** AGAVE metadata service → input plugins.

**MacAMP port.** The reader already exists: `sound/files/tags.blood:90` `pub fn read_tags(path: str) -> Tags needs { std.sys.Fs } fails { std.sys.IoError }`, scanning ID3 (mp3), FLAC, RIFF/WAVE, AIFF and MP4 (`scan`, `tags.blood:93-130`), with `Tags` at `tags.blood:35-53` holding `format, title, artist, album, album_artist, year, track, disc, seconds, has_cover, cover, lyrics, lines`. Do **not** write a second tag reader. The DB needs seven fields it lacks, so extend `sound.Tags`:

```blood
// sound/files/tags.blood, in struct Tags
pub genre: str = ""
pub comment: str = ""
pub composer: str = ""
pub publisher: str = ""
pub bpm: u64 = 0
pub track_total: u64 = 0
pub disc_total: u64 = 0
```

Then one adapter in `app/db.blood` maps `Tags` → a media row (`seconds` × 1000 → `length_s`), and `codec`/`lossless` are derived from `Tags.format` (`Format.name` already exists, `tags.blood:9-19`) rather than stored twice. `year` is a `str` in `Tags` and an `INTEGER` in the schema: parse at the boundary, keep non-numeric years out of the integer column and in `comment` instead.

**Verdict: PORT** (extend the existing reader; no new module).

---

### MD-02 — Gracenote

**Source:** `Src/gracenote/api_gracenote.h:3-12` (purpose comment), `30-39` (API), `45-60` (dispatch codes); `GracenoteApi.cpp` (`GetCDDB`, `GetMusicID`, `CreateFingerprint`, config); `Src/gracenote/*.dll`, `*.tlh` (8 shipped binaries); consumers `ml_autotag`, `ml_local/add.cpp:324`, `Pldedit` rating path.

**Behavior.** The API exists to guarantee every plugin builds Gracenote COM objects with the *same* configuration (its own comment, `6-11`): client id, locale, cache dir, device id. `CreateFingerprint` drives the decoder through `api_decodefile` to feed PCM to `ICDDBMusicIDManager3`, with a `killswitch` pointer checked per chunk so a UI cancel aborts mid-file. Lookup is COM over HTTP to Gracenote's SDK servers.

**Data model.** fingerprint text + `ICddbFileInfo` (a COM struct of ~20 metadata fields); `GracenoteFileID`/`GracenoteExtData` columns persisted per row.

**Dependencies.** `gnsdk*.dll`, COM, `api_decodefile`, an HTTPS stack, a client id that must be licensed.

**MacAMP port.** **Reject.** Gracenote's consumer SDK and service are gone, and the licence is not transferable. If tag lookup is ever wanted, the design is: compute a Chromaprint/AcoustID fingerprint in-process, POST to AcoustID, map the response to `Tags` (MD-01). That is a 1-day job when wanted, and it is *not* a port of this code. Record this so nobody re-opens the DLL directory.

**Verdict: REJECT.**

---

### MD-03 — Batch auto-tag

**Source:** `Src/Plugins/Library/ml_autotag/tagger.cpp`, `tagger.h`, `metadata.cpp`, `main.cpp`.

**Behavior.** A modeless list of files with per-file states: querying, match found, no match, already tagged, error, plus "lookup by" (fingerprint vs. existing tags) and a per-row apply. Applying writes tags through the *input plugin's* tag writer, then asks the library to re-read the file. Cancel is honoured per file.

**Data model.** `{files[], results[], lookupMode, applyMode}`.

**Dependencies.** MD-02, tag writers, DB.

**MacAMP port.** **Defer** with MD-02. Keep the *shape* in mind: the list-of-rows-with-per-row-state pattern is the same one the scanner progress uses, and it is the right pattern for any future batch operation.

**Verdict: DEFER.**

---

### MD-04 — Guess tags from the path

**Source:** `ml_local/add.cpp:340-386`.

**Behavior.** When too few fields are known, split the filename backwards on `\ / .` and `-` to infer artist/album/title: first strip the extension, then walk back through the directory components, treating the immediate parent as album and the one above as artist (`346-376`). Alternatively `guessTitles(filename, &tn, &artist, &album, &title)` (`376`) does the same with a track-number-aware heuristic. The threshold (`341`) is "4 of title/artist/album/track missing", or 1 if the user enabled "guess if any".

**Data model.** none.

**Dependencies.** none.

**MacAMP port.** `pub fn guess_tags(path: str) -> Tags` with the same right-to-left walk, but stop at the scan root (never treat `/Users/name/Music` as artist "name") and never guess for files whose name has no separator. Guessing is opt-in, and guessed fields are marked so a later real read overwrites them — Winamp cannot tell guessed values from real ones, which is why bad guesses persist forever.

**Verdict: PORT.**

---

### MD-05 — `n/m` parsing

**Source:** `ml_local/add.cpp:285-316` (track/disc splitting, totals).

**Behavior.** `"3/12"` sets `trackno = 3` and `tracks = 12`; a bare `"3"` sets only `trackno`. Same for disc. Values are clamped and non-numeric input yields nothing rather than 0.

**Data model.** two pairs of integers.

**Dependencies.** none.

**MacAMP port.** `pub fn parse_pair(v: str) -> (i64, i64)`; one function used for track and disc.

**Verdict: PORT.**

---

### MD-06 — Rating written into the file

**Source:** `Src/Winamp/Pledit.cpp:434-463` (fallback path when no library is present).

**Behavior.** If the library IPC fails, Winamp offers (once, then remembers) to write the rating into the file's tag through `in_set_extended_fileinfoW` + `in_write_extended_fileinfo`. Rating 0 is written as an empty value. There is no rollback if the write fails halfway.

**Data model.** tag field `rating`.

**Dependencies.** input-plugin tag writer.

**MacAMP port.** **Defer.** Ratings live in the DB (§UI-08). Tag writing is a separate, riskier feature (it can corrupt files) and needs its own audit of MacAMP's tag writer. When it lands: one setting "also write ratings into files", off by default, and never write without a successful re-read.

**Verdict: DEFER.**

---

### MD-07 — Album art cache

**Source:** `Src/Plugins/Library/ml_local/AlbumArtCache.cpp` (hash-keyed cache of extracted art).

**Behavior.** Art is extracted from the file (or a `folder.jpg` sibling) and cached on disk keyed by a hash of the album/path, so scrolling a list of 10k albums does not re-decode images. Missing art is negatively cached with a timestamp.

**Data model.** `{hash → png}` on disk; `{key → {path, mtime}}` in memory.

**Dependencies.** decoder art extraction.

**MacAMP port.** **Defer** until the library shows art. When it does: cache at `Library/Caches/art/<sha1-of-key>.png`, cap the cache at 200 MB with LRU eviction, and negative-cache for 24 h.

**Verdict: DEFER.**

---

## 11. Podcasts and radio

### PD-01 — Subscription channel model

**Source:** `Src/Plugins/Library/ml_wire/Feeds.h:8-50`; `Cloud.h`; `Item.h`; `ifc_podcast.h`.

**Behavior.** A `Channel` is an RSS/Atom feed with: `ttl`, `updateTime`, `lastUpdate`, `autoUpdate`, `useDefaultUpdate`, `autoDownload`, `autoDownloadEpisodes`, `needsRefresh`, `{url, title, link, description}`, and a `std::vector<RSS::Item>`. Sorting exists by title, media URL, media time, date, media size (`Feeds.h:16`).

`Cloud` owns the channel list, the refresh thread, and per-channel refresh (`Cloud.h`).

**Data model.** channels persisted as `feeds.xml`; downloaded episode metadata as `rss.xml`.

**Dependencies.** feed parser (`FeedParse.cpp`, `AtomParse.cpp`), HTTP, thread pool.

**MacAMP port.** **Defer.** When wanted: `Channel { url, title, link, description, ttl, last_update, auto_update, auto_download, items }` in `app/podcasts.blood`, one JSON file. Skip `useDefaultUpdate`/`needsRefresh` — those exist to work around AOL's update policy.

**Verdict: DEFER.**

---

### PD-02 — Feed persistence and migration

**Source:** `Src/Plugins/Library/ml_wire/Main.cpp:69` (feeds backup comment), `83` (rss backup comment), `219-243` (paths: `Plugins/ml/feeds/{feeds,rss}.xml` plus `.backup`, migrating from `Plugins/ml/{feeds,rss}.xml`).

**Behavior.** Two XML files, each written with a `.backup` sibling, and one-way migration from the old flat location. The comments say the backup exists "to cope with it being wiped randomly" (`69`, `83`) — i.e. the writer was known to truncate.

**Data model.** as above.

**Dependencies.** XML service.

**MacAMP port.** If PD-01 lands: one `podcasts.json`, atomic write (PR-01 pattern). No backup file — atomic rename already means the old file survives a crash.

**Verdict: DEFER.**

---

### PD-03 — Episode downloads

**Source:** `Src/Plugins/Library/ml_wire/DownloadThread.cpp`, `DownloadManager.cpp`, `DownloadStatus.cpp`, `DownloadsDialog.cpp`, `BackgroundDownloader.cpp`.

**Behavior.** A download queue with per-item state, resume, a modal-ish progress window with a cancel per item, and "add to library when complete" (`Main.cpp:428-432`: `ML_IPC_DB_ADDORUPDATEFILEW` then `ML_IPC_DB_UPDATEITEMW` then `SYNCDB`). Downloads go to a podcast directory that is also a scan root.

**Data model.** `{url, local path, bytes done, state, channel, item guid}`.

**Dependencies.** HTTP, DNS, disk space checks.

**MacAMP port.** **Defer.** This is a network feature and belongs with the streaming work, not with the library model.

**Verdict: DEFER.**

---

### PD-04 — Podcasts in the media DB

**Source:** `ml_local.h:95-97` (columns 28–30), `ml_wire/Main.cpp:424-439` (populating `podcastpubdate`, then registering the view).

**Behavior.** Podcast episodes are ordinary media rows with `ispodcast=1`, `podcastchannel`, `podcastpubdate`; the "Podcasts" smart view is registered *lazily*, the first time an episode is added (`434-439`, `ispodcast = 1`).

**Data model.** three columns (already in DB-02).

**MacAMP port.** Keep the columns. Registering a section lazily is a nice touch but unnecessary when the section list is static; instead show the Podcasts section always and let it be empty, with one line of explanatory text.

**Verdict: PORT** (schema only).

---

## 12. Online services and the embedded browser

### ON-01 — The browser control

**Source:** `Src/omBrowser/browser.h:33-38` (inherits `HTMLContainer2`, `IDropTarget`, `IProtectFocus`, `IHTMLOMWindowServices`, `INewWindowManager`), `40-48` (back/forward/stop/refresh commands), `57-63` (`UiFlags`: disable scroll, disable context menu, dialog mode, disable host CSS), `157` (`GetTravelLog`), `browser.cpp:1504-1516` (`TravelLogHelper`).

**Behavior.** Winamp's "Online Media" and all AOL service pages are HTML rendered by **MSHTML inside an IE control**, hosted in a window that looks like Winamp. The host supplies: navigation commands, a travel log (back/forward history with titles), drag-drop, focus protection, and CSS injection so the web page matches the skin.

**Data model.** `{history entries: url, title, time; current index}`.

**Dependencies.** IE/`mshtml.dll`, `HTMLContainer2`, `nu`.

**MacAMP port.** **Reject.** There is no MSHTML on macOS, and the pages it hosted (AOL Radio, Shoutcast store, Winamp.com) no longer exist. If service browsing is ever wanted, it is a `WKWebView` with a whitelist and no skin injection — a different feature with a different threat model.

**Verdict: REJECT.**

---

### ON-02 — Popup policy

**Source:** `browser.h:113-114` (`INewWindowManager::EvaluateNewWindow`), `browser.cpp` implementation.

**Behavior.** Every `window.open` from a hosted page is intercepted and either allowed, opened in the same window, or blocked, based on the host's policy (user gesture, target, service whitelist). Blocked popups increment a counter shown in the status bar.

**Data model.** policy flags per service.

**Dependencies.** `INewWindowManager`.

**MacAMP port.** **Reject** with ON-01.

**Verdict: REJECT.**

---

### ON-03 — Service directory

**Source:** `Src/Plugins/Library/ml_online/common.cpp:252` (`http://services.winamp.com/svc/action?action=%s`), `serviceHelper.cpp:706` (`/svc/default.php` discovery), `846` (`/svc/details?svc_id=%u`), `483` (`/svc/rating?...`), `Setup/setupPage.cpp:24` (`FEATURED_SERVICES_URL .../svc/default`).

**Behavior.** The online-services pane is a *directory* fetched from Winamp's servers: discover featured services, fetch per-service details, post ratings, and each service is a GUID + a root URL + an icon. Nothing is compiled in; the whole feature set changes server-side without an app update.

**Data model.** `{services: [{guid, name, url, icon, rating}]}`.

**Dependencies.** that server (dead), HTTP, XML.

**MacAMP port.** **Reject.** The directory is a remote kill switch: when the server went away, the feature became an empty pane. MacAMP must not have any surface whose content depends on a Winamp-operated endpoint.

**Verdict: REJECT.**

---

### ON-04 — Script bridge

**Source:** `Src/Winamp/JSAPI2_*.cpp` (playlist, bookmarks, podcasts, …), `Src/omBrowser` `GetExternal` (`browser.h:87`), `ml_wire/JSAPI2_*`.

**Behavior.** Hosted pages get a JavaScript object graph (`window.external.*`, later `winamp.*`) that can read and mutate the playlist, bookmarks, and library. This is how the web UI and the services pages drove the player. Each plugin exposes its own sub-API.

**Data model.** IDispatch objects mirroring internal interfaces.

**Dependencies.** MSHTML scripting, `Dispatchable`.

**MacAMP port.** **Reject.** No embedded web content, no script surface.

**Verdict: REJECT.**

---

## 13. History

### HI-01 — History table

**Source:** `Src/Plugins/Library/ml_history/ml_history.h:11-16` (columns), `ml_history.cpp:126-136` (creation), `138-177` (open, `recent.dat` at `166`), `89-124` (`RetypeFilename` migration for records stored with the pre-5.5 type).

**Behavior.** A separate NDE table, `recent.dat`, with six columns: `lastplay` (datetime), `playcount` (integer), `title`, `length` (integer), `filename` (filename type, indexed), `offset` (integer). One row per file (not per play) — playing a file again updates `lastplay`/`playcount` rather than appending. `offset` stores the position within the track when it was last played, which is what makes "resume where you stopped" possible.

`RetypeFilename` (`89`) rewrites filename fields that were stored as plain strings before the field type changed — another migration-by-pass.

**Data model.** 6 columns, keyed by filename.

**Dependencies.** NDE.

**MacAMP port.** **Merge into the media table**, do not create a second store: `lastplay`, `playcount` already exist in DB-02, and `offset` should be added (`resume_offset_ms INTEGER`). A "History" view is then just `SELECT … WHERE lastplay > 0 ORDER BY lastplay DESC` — which is exactly what DB-08's "Recently Played" is, except unfiltered by date.

Adding `resume_offset_ms` to DB-02 is an amendment to this document, not a new feature: the history model *is* the play-state model.

**Verdict: PORT** (as columns).

---

### HI-02 — History view

**Source:** `ml_history/view_history.cpp` (list, `sortResults` at `204-208`), `ml_history/Main.cpp:44-69` (tree insert).

**Behavior.** A plain list view using the same column machinery as the library (ML-03), sorted by any of the six columns, with the tree node added at init and removed at quit.

**Data model.** none extra.

**Dependencies.** ML-03.

**MacAMP port.** A `LibSection.History` reusing the library list widget; columns `Played, Title, Artist, Length, Plays`. Double-click plays; Return plays; context menu has "Remove from history" only.

**Verdict: PORT.**

**GD:** §19.9.

---

### HI-03 — Flush the in-progress play on quit

**Source:** `ml_history/ml_history.cpp:71-87` (`history_quit`), timer bookkeeping in the same file, `Main.cpp:135-139`.

**Behavior.** The plugin does not write a history row when playback starts. It remembers `last_history_fn`, `last_play_pos`, and `last_timer`, and on quit writes the row **only if** the play position is greater than the last recorded timer value (`75-78`) — i.e. the track was actually played for a while, not just skipped. `history_onFile(filename, position)` then does the upsert.

The consequence: kill the process and the play is lost; skip a track after 2 seconds and it is (correctly) not counted.

**Data model.** `{fn, pos, timer}` in memory.

**Dependencies.** a timer.

**MacAMP port.** Same rule, implemented as a debounce:

```blood
pub struct PlayLedger {
    path: str = ""
    started_ms: u64 = 0u64
    last_commit_ms: u64 = 0u64
    committed: bool = false
}
pub fn ledger_tick(mut l: PlayLedger, s: State, d: Db)
```

Commit rules: record the play when the track has played ≥ 30 s **or** ≥ 50 % of its length, whichever comes first (this is what Winamp approximates with its timer comparison, and it is what every scrobbler does). Commit on track change, on pause-then-quit, and on app quit. Never commit for `OnEnd.Restart` (SQ-01) — a repeated track is one play.

**Verdict: PORT.**

---

### HI-04 — History scripting API

**Source:** `ml_history/HistoryAPI.cpp`, `api__ml_history.h`.

**Behavior.** A dispatch API letting other components enumerate history and add records.

**Data model.** none.

**Dependencies.** COM dispatch.

**MacAMP port.** **Reject.**

**Verdict: REJECT.**

---

## 14. Bookmarks

### BK-01 — The bookmark store

**Source:** `Src/Winamp/bookmark.cpp:5-25` (classic writer), `Src/Plugins/Library/ml_bookmarks/bookmark.cpp:10-32` (`BookmarkWriter`), `Main.cpp:44-49` (`IPC_ADDBOOKMARK`/`IPC_ADDBOOKMARKW` handler).

**Behavior.** A **plain text file**, two lines per bookmark: filename, then title. Opened `"a+t"` for append and `"wt"` for rewrite. ANSI only — `fprintf("%s\n%s\n")` (`24-27`), so a path with non-ANSI characters is mangled. Appending sends the same pair, null-separated, through `IPC_ADDBOOKMARK` so the library view can refresh without re-reading the file (`bookmark.cpp:19`).

`wParam == 666` is special-cased in the ML handler (`Main.cpp:45`) — a sentinel meaning "refresh only, do not add". Undocumented anywhere else.

**Data model.** `[(path, title)]`, order = file order, no ids.

**Dependencies.** none.

**MacAMP port.** Do not keep a text file with this format. Keep the *record*:

```blood
pub struct Bookmark { path: str = "", title: str = "", offset_ms: i64 = -1i64, added: i64 = 0i64 }
```

Store in the library DB (a `bookmarks` table) or `bookmarks.json`. Add `offset_ms` — "bookmark this moment" is the feature users actually want from a player, and the classic Winamp bookmark is just a saved *file*. Winamp's own history table already stores an offset (HI-01), so the data exists; it was never joined to bookmarks.

Import: read the legacy two-line format once, pairing lines in order, skipping blank lines, and tolerating a trailing unmatched line (Winamp would store it as a title-less entry and then crash on read).

**Verdict: PORT** (new format, migration from the old one).

---

### BK-02 — Bookmark editor

**Source:** `Src/Winamp/options_bookmarks.cpp` (dialog, drag-reorder rewriting the whole file through a temp file).

**Behavior.** A list with Add / Edit / Remove / Reorder. Because the store has no ids, a reorder is implemented by rewriting the entire file in the new order via `TEMP_FILE` then replacing — and if the app dies between the two writes, the bookmarks are gone.

**Data model.** none.

**Dependencies.** BK-01.

**MacAMP port.** No separate editor window: bookmarks are a `LibSection`, edited in place (rename via the same inline-rename path the playlists use). Reorder is a DB column (`sort_order`), not a file rewrite.

**Verdict: PORT-REDUCED.**

---

### BK-03 — Bookmarks view

**Source:** `Src/Plugins/Library/ml_bookmarks/view.cpp:1281-1282` (two columns: title, filename/URL), `78` (Send-To entry "Add to bookmarks"), `237` (browse-for-entry dialog).

**Behavior.** A list with exactly two columns — **Title** and **Filename/URL** — sorted by either, with add/edit/remove, drag-reorder, and a Send-To integration. The columns are wide fixed defaults (`col_width1`, `col_width2`), not persisted per user in this file.

**Data model.** none.

**Dependencies.** BK-01, ML-03.

**MacAMP port.** `LibSection.Bookmarks` with columns `Title, Path, Time` (Time added for the offset case). Double-click plays from the offset.

**Verdict: PORT.**

**GD:** §19.9.

---

### BK-04 — Add the current item

**Source:** `Src/Winamp/bookmark.cpp:5-25`; menu entry point `WINAMP_EDIT_BOOKMARKS` handled at `ml_bookmarks/Main.cpp:50-54`.

**Behavior.** "Add current" writes the playing file's path and its current display title. There is no offset capture and no duplicate check, so pressing it twice gives two identical bookmarks.

**Data model.** none.

**Dependencies.** the playing item.

**MacAMP port.** "Bookmark This Track" (Cmd-D) and "Bookmark This Position" (Cmd-Shift-D): the first stores the path with `offset_ms = -1`, the second stores the current `pos_ms`. Both dedupe on `(path, offset_ms)`.

**Verdict: PORT.**

---

## 15. Queue

### QU-01 — The next-item override hook

**Source:** `Src/Winamp/wa_ipc.h:326` (documentation), `2277-2303` (`IPC_GET_NEXT_PLITEM 636`, `IPC_GET_PREVIOUS_PLITEM`), consumer `Src/Winamp/PlayQueue.cpp:26-34`.

**Behavior.** At end of file the player asks the window chain "do you want to choose the next item?"; the first plugin to answer with a valid index wins. The hook is defined but the *queue* is not: `Src/Plugins/General/` contains only `crasher`, `ff`, `hotkeys`, `ml`, `tray` — the "play next" queue everyone associates with Winamp is **gen_jumpex**, a third-party plugin not in this tree.

Consequence for the audit: this source cannot tell us how the queue UI behaves. Anything beyond the hook contract would be invention.

**Data model.** none in-tree.

**Dependencies.** Win32 message subclassing.

**MacAMP port.** **Reject** the hook. See QU-03 for what to build instead.

**Verdict: REJECT.**

---

### QU-02 — Enqueue semantics

**Source:** `Src/Winamp/main_command.cpp` (button/idle handling), `wa_ipc.h` (`IPC_ENQUEUEFILE`, `IPC_PLAYLIST_ADD` with `play = -1`), `ml_playlists/...` (`main_playQuery` with enqueue flag), `PlayList.cpp:1305-1351` (`appendthing` with `whattodo`).

**Behavior.** Three distinct add verbs, and the distinction is load-bearing:
- **add** (`whattodo = 1`): append, do not play, do not disturb the current item;
- **enqueue** (`IPC_ENQUEUEFILE`): append and mark to play after the current item;
- **play** (`whattodo = 0`): replace and start.

Every caller in the library uses one of these three; there is no fourth.

**Data model.** `whattodo` per call.

**Dependencies.** none.

**MacAMP port.** MacAMP's `Playlist.add` is "append, do not play" already. Add the enqueue verb explicitly:

```blood
pub enum AddMode { Append, Enqueue, ReplaceAndPlay }
pub fn Playlist.add_many(mut p: Playlist, move items: Vec<Track>, mode: AddMode)
```

`Enqueue` = append **and** set `p.queued.push(index)`; the queue is consumed by `on_end` before the normal advance (SQ-01).

**Verdict: PORT.**

---

### QU-03 — "Play next" queue

**Source:** none in-tree (ABSENT — third-party `gen_jumpex`).

**Behavior.** Not auditable from this source. What the hook contract implies: a queue of upcoming indices, consumed one per track end, skipping items already played, surviving playlist edits, and cleared on playlist replace.

**Data model.** proposed `queued: Vec<u64>` of playlist indices.

**Dependencies.** SQ-01, SQ-03.

**MacAMP port.** **Defer** the UI, build the model hook now, because `on_end` must consult it:

```blood
pub fn Playlist.enqueue_next(mut p: Playlist, i: u64)   // dedupe; no-op if already queued
pub fn Playlist.take_queued(mut p: Playlist) -> std.Option<u64>  // pops the head, remapping indices
```

Rules to honour when the UI lands: an item queued twice is queued once; deleting a queued item removes it; sorting must remap queued indices exactly like `ix` (SQ-03); the queue is *not* persisted across launches.

**Verdict: DEFER** (model now, UI later).

---

## 16. Import/export, auth, cloud, and rejected subsystems

### IM-01 — iTunes library import

**Source:** `Src/Plugins/Library/ml_impex/importer.h:8-60` (43 field ids), `itunesxml.cpp`, `importer.cpp`; `ITUNES_FILENAME_HEADER` at `:6`.

**Behavior.** Reads iTunes' `iTunes Music Library.xml` (an Apple plist), maps 43 iTunes keys onto media-table columns, and strips `file://localhost/` from locations (`:6`). Ratings are scaled: iTunes 0–100 → Winamp 0–5. Play counts and last-played dates are imported. `IT_SKIPCOUNT`/`IT_SKIPDATE`/`IT_ITUNESU` have no destination and are dropped.

**Data model.** iTunes dict → one media row per track.

**Dependencies.** `Src/plist`, `ml_ipc`.

**MacAMP port.** **Defer**, but note the value: on macOS the equivalent import is *Music.app*, whose library is `~/Music/Music/Media.localized/Library.musicdb` — a binary/plist derivative that changes per OS release. Importing from Music.app is fragile by design. If an importer is wanted, import **M3U/PLS playlists exported from Music** (PF-01/PF-02) rather than reverse-engineering the database. That path needs no new code.

**Verdict: DEFER.**

---

### IM-02 — Apple plist reader/writer

**Source:** `Src/plist/types.h:21-31` (type enum: key, dict, integer, string, date, array, real, raw, boolean), `34-48` (base), `53-60` (key), `loader.cpp` (streaming XML → objects), `writer.cpp`.

**Behavior.** A complete plist implementation: a `plistData` base with a virtual `getString`, a `plistKey` that owns its child, a dict (ordered keys), an array, and typed scalars. The loader is a SAX-style state machine over `obj_xml`. It exists solely for the iTunes importer and iPod-era device support.

**Data model.** in-memory tree.

**Dependencies.** `obj_xml`, `bfcstring`.

**MacAMP port.** **Defer.** If ever needed, macOS has native plist parsing — a Blood binding to `NSPropertyListSerialization` beats re-porting this. Note also: this is *XML* plists only. Modern `binary:` plists (what macOS actually writes for app preferences) are not handled by this code at all.

**Verdict: DEFER.**

---

### AU-01 — Account login

**Source:** `Src/auth/api_auth.h:16-52` (result codes), `57-85` (API), `Src/auth/auth.cpp` (AOL login endpoint, long-term token request, per-realm credential storage, HMAC-signed redirects), `Src/auth/sha2.cpp`, `hmac.c`.

**Behavior.** Logs a user into an AOL screen-name account, stores `{session_key, token, expire, username}` per **realm** (a realm is a GUID identifying which subsystem owns the credentials, so Winamp Cloud and the store could log in separately), and derives a signed URL for web handoff via `ClientToWeb`.

The result-code table (`16-52`) is the most informative part: it distinguishes invalid credentials, unconfirmed account, SecurID required, and 4 kinds of parameter format error — i.e. a real auth product with real failure modes.

**Data model.** `{session_key[256], token[256], expire, context[512], status}` per realm.

**Dependencies.** AOL auth service (dead), XML parser, HMAC-SHA256, HTTPS.

**MacAMP port.** **Reject.** No accounts. If scrobbling or cloud sync ever lands, it uses an OAuth2 device flow against a live service, which shares nothing with this code but the concept of a stored token.

**Verdict: REJECT.**

---

### AU-02 — Cloud identity on playlist entries

**Source:** `Src/playlist/pl_entry.cpp` (cloud fields, `GetExtendedInfo("cloud")` synthesis), `Src/playlist/Playlists.cpp:549-585` (`AddCloudPlaylist`), `cloud` flag in `Playlists.h:17`, `MEDIAVIEW_COL_CLOUD` (`ml_local.h:400`).

**Behavior.** Entries can carry `cloud_id`, `cloud_status`, `cloud_devices`, `mediahash`, `metahash`, and a playlist record can be flagged `cloud=1`. The intent was a locker service: hashes identify the audio, `cloud_id` identifies a server-side copy, and the playlist survives across devices.

**Data model.** 5 strings per entry + 1 bit per playlist.

**Dependencies.** Winamp cloud (dead).

**MacAMP port.** **Reject.** No columns, no parsing, no round-trip. Do not add a `cloud` column "just in case" — a schema column that is always empty is a lie about capability.

**Verdict: REJECT.**

---

### XX-01 — `wbm`

**Source:** `Src/wbm/main.cpp:11-20` (manifest layout: magic, service GUID, fourcc, name, test string), `103-167` (CLI).

**Behavior.** A build-time tool that writes a binary manifest of "which services does this Wasabi component provide", so the loader can find them without instantiating the DLL. `0xdeadbeef` magic, then repeated records.

**MacAMP port.** **Reject.** No component model.

**Verdict: REJECT.**

---

### XX-02 — `plush`

**Source:** `Src/Winamp/plush/PLUSH.C`, `RENDER.C`, `MAT.C`, `MATH.C`, `OBJ.C`, `PF_*.C`, `READ_3DS.C`.

**Behavior.** A software 3D rasterizer with texture and lighting pipelines, used for the "plush" 3D visualizations. It has nothing to do with the "plush" bento skin, and nothing to do with playlists or libraries.

**MacAMP port.** **Reject.**

**Verdict: REJECT.**

---

## 17. Cross-cutting data model map

| Winamp concept | Where | MacAMP type | Storage |
|---|---|---|---|
| playlist entry | `pl_entry` / `pl_entry` (v5) | `Track` | in `Playlist`, saved only inside playlist files |
| live playlist | `list[]` in `PlayList.cpp` | `Playlist` | `winamp.m3u8` equivalent: `session.m3u8` in App Support |
| saved playlist record | `PlaylistInfo` | `PlRef` | `playlists/index.json` |
| playlist file | `.m3u/.m3u8/.pls/.b4s` | — | files on disk |
| media row | MAINTABLE | `Row` | SQLite `media` |
| smart view | query + metafile | `LibQuery` | `LIB_VIEWS` const + view config |
| history record | `recent.dat` | `Row.lastplay/playcount/offset` | same `media` table |
| bookmark | 2-line text | `Bookmark` | `bookmarks` table |
| podcast channel | `Channel` | `Channel` | `podcasts.json` (deferred) |
| queue | third-party | `Playlist.queued` | memory only |
| auth session | `AuthResults` | — | rejected |

Identity rules, stated once because they are the source of most bugs in this area:

1. **A playlist entry is identified by its path**, not by an index. Every reorder must remap by path (SQ-03).
2. **A saved playlist is identified by its UUID**, not its filename (PR-02).
3. **A media row is identified by its path**, normalized NFC + `realpath` where possible (DB-03).
4. **A track's play state lives in exactly one place**: the media row. The playlist holds display copies only.

---

## 18. Port sequence

Ordered so that each phase is shippable and testable, and so that later phases do not force rework of earlier ones.

**Phase 0 — model hygiene (no UI).** `Track` struct (PL-01), `length_ms` sentinel (PL-04), `is_stream` (PL-05), `Playlist.swap/insert/reverse` (PL-06), stable comparators (PL-07), `sort_by` preserving the playing row (SQ-03). Tests in `app/playlist_tests.blood` covering every one. *Exit:* `blood test` green; sorting a 50-track list while playing track 30 keeps playing the same file.

**Phase 1 — file I/O.** Stateful M3U parser with `#EXTINF` (PF-01), PLS with titles/lengths (PF-02), sniffing (PF-04), writers (PF-05), relative paths (PF-11), nested expansion with depth limit (PF-08), count/length scan (PF-07). *Exit:* load→save→load round-trips a mixed playlist byte-identically in content; a playlist including itself does not hang.

**Phase 2 — playlist editor interactions.** `Selection` (PL-10, UI-03), drag-reorder (UI-04), context menu (UI-06), row formatting (PL-12), missing-file dimming (UI-02), OS drop (UI-11), windowshade (UI-10). *Exit:* every documented gesture works with a 3-row viewport and is keyboard-reachable.

**Phase 3 — sequencing.** `AdvPolicy` + `on_end` (SQ-01), incremental shuffle (SQ-02), `peek_next` (SQ-04), ledger/history commit (HI-03). *Exit:* a truth table test over {manual, stop-after, repeat, shuffle} × {mid, last, single} passes.

**Phase 4 — library store.** `app/db.blood` schema (DB-02), open/migrate (DB-10), find/upsert (DB-03), enrich (DB-05), guessing (MD-04/MD-05), tags (MD-01). *Exit:* 10k files scanned; reopen is instant; no row is lost on forced quit.

**Phase 5 — library UI.** Window with sidebar + list (ML-01), column model (ML-03), default views (DB-08), per-view persistence (DB-09), lazy enrichment (ML-04), filter box (DB-07 reduced), footer stats (DB-12). *Exit:* 50k rows scroll at 60 fps with metadata filling in.

**Phase 6 — playlists as documents.** Registry (PR-01), UUIDs (PR-02), save-as (PR-06), Send-To add-to-playlist (UI-07), import of the live playlist. *Exit:* a saved playlist reopens with its titles intact and its row in the index.

**Phase 7 — history, bookmarks, queue.** History columns + view (HI-01/HI-02), bookmarks with offsets (BK-01…BK-04), `AddMode.Enqueue` + queue model (QU-02/QU-03). *Exit:* play counts survive relaunch; bookmark-at-position resumes within 1 s.

**Phase 8 (deferred by design).** Podcasts (PD-*), ratings into tags (MD-06), album art (MD-07), remote playlists (PF-10), B4S (PF-03), Music.app import (IM-01).

Nothing in phases 0–7 depends on a network call, a plugin loader, or an embedded browser. That is the whole point of the ordering.

---

## 19. Graphic design brief

Scope: every surface this document adds or changes. The existing skin is the law; nothing below invents a new palette.

### 19.1 Foundations (taken from the existing app, not invented)

| Token | Value | Source |
|---|---|---|
| canvas | `#000000` | `skin.blood` background |
| ink (primary) | `#00FF00` | playlist row text |
| ink (hot/current) | `#FFFFFF` | current row text |
| select fill (focused) | `#0000BC` | current row background |
| select fill (unfocused) | `#788A8A`-ish gray (120,130,138) | `panels.blood` unfocused row |
| rule / chrome | 1 px, ink at 25 % | skin vectors |
| mono face | 8 pt row, 7 pt secondary, 6 pt minimum | `panels.blood` text sizes |
| row height | 19 pt | `panels.blood` list |
| gutter | 14 pt left inset | `panels.blood` |

Rules: no anti-aliased gradients, no rounded corners beyond the skin's 2 px, no shadows, no icons other than the 9×9 glyph set, no colour outside this table except the single destructive red (`#C03030`) used only by "Move to Trash" confirmations.

### 19.2 Type ramp

| Use | Size | Weight | Case |
|---|---|---|---|
| Window title | 8 pt | bold | as-typed |
| Section header | 7 pt | bold | uppercase, 0.5 pt tracking |
| Row primary | 8 pt | regular | as-typed |
| Row secondary (artist · album) | 7 pt | regular | as-typed |
| Numeric columns | 7 pt monospace, right-aligned | regular | — |
| Footer stats | 7 pt | regular | — |
| Empty-state copy | 7 pt | regular, 60 % ink | sentence case |

All text is monospaced (the skin's face). Numbers are tabular by construction.

### 19.3 Scale

The base grid is the 275 × 116 playlist window. New surfaces are integer multiples: 550 × 232 (library), 275 × 232 (side panels). Render at 1× and 2×; at 1.5× snap every coordinate to the nearest even pixel so 1 px rules stay 1 px. Never scale type independently of the grid.

### 19.4 Playlist editor additions (275 × 116)

Existing zones are unchanged. Additions:

| Element | Geometry | Spec |
|---|---|---|
| playing-row marker | 4 × 7 pt at x=6, vertically centred | solid triangle, ink; suppressed when row == cursor row |
| insertion rule | x 14→238, 1 px | white 60 %, drawn on top of row background |
| missing-file marker | after title, 7 pt | text `(missing)`, ink at 45 % |
| selection fill | row rect, x 14→238 | `#0000BC`; cursor row keeps 1 px white left rule at x=14 |
| shaded mode | 275 × 22 | title left, `N tracks · H:MM:SS` right in 7 pt |

Interaction: hover changes nothing (Winamp has no hover states — do not add them); press states are the skin's existing button bitmaps; drag threshold 4 pt.

### 19.5 Library window (550 × 232)

```
row 0        1 px rule
rows 1-13    header strip, 12 pt: section title (8 pt bold) + right-aligned item count (7 pt)
row 14       1 px rule
cols 0-119   sidebar (120 pt): 8 pt section rows, 18 pt tall, 8 pt indent,
             active row = 1 px white left rule + ink at full; inactive = 70 % ink
col 120      1 px vertical rule
cols 121-549 content list
row 218      1 px rule
rows 219-231 footer, 12 pt: "42 selected · 3:12:07" left, [Send To ▾] [Play] right
```

Content list columns: number column 26 pt right-aligned, then Title (flex), Artist (120), Album (120), Time (36, right), Rating (60). Header row 14 pt with 1 px underline; sort arrow is a 5 × 3 pt triangle, ink, 2 pt after the label. Alternating rows: **none** (Winamp never striped). Row separators: **none**. Empty state: one 7 pt line centred in the content pane, e.g. `No tracks. Add a folder to start.` plus the key hint `⌘O`.

Sidebar sections, in order: `LOCAL MEDIA` (Music, Recently Added, Recently Played, Most Played, Top Rated, Never Played), `PLAYLISTS`, `HISTORY`, `BOOKMARKS`, `PODCASTS`.

### 19.6 Column headers and sorting

Click = sort by that column ascending; click again = descending; a third click returns to the view's default order. The active column shows the arrow and full ink; inactive headers are 60 % ink. Widths are draggable with no minimum below 24 pt; double-click on a divider fits the widest visible cell, capped at 300 pt. Persisted per view (DB-09).

### 19.7 Scan progress

A 232 × 44 strip, not a modal: `Scanning… 3,412 files` left, a 1 px-tall progress bar across the full width at 40 % ink with a solid ink fill, `Cancel` right in 7 pt. The bar is determinate when the folder count is known, indeterminate (a 12 pt sliding segment) otherwise. On completion the strip becomes `4,109 tracks · 3 days ago` for 4 seconds, then collapses. No spinner, no shadow.

### 19.8 Destructive actions

One confirmation sheet: title `Move 12 items to Trash?`, body listing the first 3 paths in 7 pt at 70 % ink plus `and 9 more`, buttons `Cancel` (default) and `Move to Trash` in `#C03030`. Never a red button without the word "Trash" in it, and never a destructive action on Return.

### 19.9 History and bookmarks panels

Both are the library list at 275 × 232 with three columns only:

- History: `Played` (60, right, `YYYY-MM-DD` or `HH:MM` for today), `Title` (flex), `Plays` (36, right). Row height 18 pt (denser than the playlist, because there is no number column).
- Bookmarks: `Title` (flex), `Path` (120, truncated in the middle with `…`), `Time` (36, right, from `offset_ms`, blank when absent).

Both show a 1 px rule under the header and nothing else. Double-click plays.

### 19.10 Menus

Native macOS menu appearance, but the *content* follows Winamp's grouping: Sort ▸, Reverse, Randomize, ─, Add Files…, Add Folder…, ─, Remove Selected, Crop, Remove All, ─, Select All / None / Invert, ─, Save As…, Reveal in Finder. Separators only between groups. Checkmarks on the active sort and on Select All when everything is selected. Disabled items 40 % ink. No icons.

### 19.11 States and motion

- Hover: no visual change (Winamp has none).
- Focus: current row keeps its blue fill when focused, gray when not — the focus state is the *colour of the fill*, nothing else.
- Motion: none. No fades, no slides, no easing. The only animation permitted is the marquee for over-long titles in the main window, which already exists.
- Redraw: immediate on state change; no debounce on selection, 16 ms coalescing on metadata fill.

### 19.12 Accessibility floor

Text at 7 pt is small on purpose; the app must therefore (a) honour the system reduce-transparency/contrast preference by raising inactive ink from 70 % to 90 %, (b) never encode state in colour alone — the playing row has a triangle, the sorted column has an arrow, the missing file has a word, (c) keep every action reachable from the keyboard, and (d) expose the row list to VoiceOver as a table with column headers, not as a canvas.

---

## 20. Not covered

Explicitly outside this document, with the reason, so nobody assumes it was audited:

1. **Playback engine, decoders, output.** Not in scope. Files read only to confirm *what the playlist expects from them* (`in_setmod_noplay`, `InW_GetFileInfo`).
2. **`Src/Plugins/Library/ml_pmp`** (portable devices: iPod/Android sync, transcoding, playlist copy). Device sync is a separate audit; it shares only the playlist *serializer* with this one.
3. **`Src/Plugins/Library/ml_disc`, `ml_burn`** (CD rip and burn). Out of scope.
4. **`Src/Plugins/Library/ml_plg`** (playlist *generator*: builds a playlist from a query and ratings). Adjacent to this audit — it consumes DB-02/DB-07 — but it is a feature of its own and was not read line by line.
5. **`Src/Plugins/Library/ml_cloud`** and `ml_downloads` (store downloads). Cloud is rejected wholesale (AU-02, ON-03).
6. **`Src/Winamp/main.cpp`, `main_*.cpp`** beyond the enqueue path. Window management, IPC dispatch, and the main-window UI belong to the shell audit.
7. **`Src/Winamp/api_*.cpp`** (the service manager plumbing). Interface-only; not a playlist feature.
8. **`Src/tagz`, `Src/id3v2`, `Src/apev2`, `Src/albumart`.** Tag parsing internals. MD-01 defines the *contract* MacAMP needs; which parser fills it is a decoder-layer decision and needs its own audit (these are ~40k lines).
9. **`Src/nde/*` internals** (Table.cpp, Index.cpp, Scanner.cpp, Field.cpp). Only the API surface and constants were read, because the engine is rejected (DB-01).
10. **`Src/omBrowser` beyond `browser.h`.** 200+ files of MSHTML hosting; rejected at the interface level (ON-01).
11. **`Src/auth` beyond `api_auth.h` and the login flow.** Rejected (AU-01).
12. **`Src/Winamp/plush`.** Rejected (XX-02); it is a 3D rasterizer.
13. **`Src/wbm`.** Rejected (XX-01); build tooling.
14. **`Src/plist` writer.** Reader types were reviewed (IM-02); the writer was not.
15. **Localization.** All strings come from language packs (`WASABI_API_LNGSTRINGW`). MacAMP strings should be hard-coded English first; the l10n strategy is a separate decision.
16. **The `Qt/` directory at the repo root.** Not investigated; appears to be unrelated packaging.
17. **Winamp's own `gen_jumpex` queue.** Absent from this tree (QU-01/QU-03), so its UI and semantics are not described anywhere in this document beyond the hook contract.

---

## Appendix A — File inventory reviewed

| File | Lines | Role |
|---|---|---|
| `Src/playlist/pl_entry.h/.cpp` | 122 / 337 | v5 entry record |
| `Src/playlist/Playlist.h/.cpp` | 43 / 230 | entry container |
| `Src/playlist/PlaylistManager.h/.cpp` | 44 / 640 | load/save service, dir walk |
| `Src/playlist/Playlists.h/.cpp` | 72 / 716 | saved-playlist registry |
| `Src/playlist/PlaylistsXML.cpp` | 127 | registry parser |
| `Src/playlist/M3ULoader.cpp` | 447 | M3U/M3U8 |
| `Src/playlist/PLSLoader.cpp` | 153 | PLS |
| `Src/playlist/B4SLoader.cpp` | 233 | B4S |
| `Src/playlist/M3UWriter.cpp` `M3U8Writer.cpp` `PLSWriter.cpp` `B4SWriter.cpp` | 42 / 39 / 36 / 40 | writers |
| `Src/playlist/Handler.cpp` | 210 | format handler registration |
| `Src/playlist/PlaylistCounter.cpp` | 11 | count/length |
| `Src/playlist/ifc_playlist.h` | 60 | interface |
| `Src/playlist/SPlaylist.cpp` | 32 | script wrapper |
| `Src/Winamp/PlayList.cpp` | 2126 | the real playlist model + ops |
| `Src/Winamp/Pledit.cpp` | 1662+ | playlist window + menus + ratings |
| `Src/Winamp/Peui.cpp` | 791 | hit zones, drag, scroll |
| `Src/Winamp/PlayQueue.cpp` | 108 | EOF advance policy |
| `Src/Winamp/WinampPlaylist.cpp` | 228 | per-entry load, nesting, ext info |
| `Src/Winamp/MergePlaylist.cpp` | 247 | merge with dedupe |
| `Src/Winamp/bookmark.cpp` | 25 | classic bookmark writer |
| `Src/Winamp/options_bookmarks.cpp` | 160+ | bookmark editor |
| `Src/Winamp/options_playlist.cpp` | 233 | playlist preferences |
| `Src/Winamp/wa_ipc.h` | 2300+ | IPC contract (queue hook) |
| `Src/Plugins/General/gen_ml/main.cpp` `fileview.cpp` `sendto.cpp` | 1172 / 1900+ / 212 | library shell |
| `Src/Plugins/Library/ml_local/ml_local.cpp` `ml_local.h` | 1394 / 403 | media DB + default views |
| `Src/Plugins/Library/ml_local/add.cpp` `bgscan.cpp` `view_media.cpp` `remove.cpp` | 478 / 870+ / 1900+ / 20 | add/scan/remove |
| `Src/Plugins/Library/ml_local/queries.txt` | 70 | query language spec |
| `Src/Plugins/Library/ml_history/*` | 289+ | history |
| `Src/Plugins/Library/ml_bookmarks/*` | 1511 (view) | bookmarks |
| `Src/Plugins/Library/ml_wire/*` | ~20k | podcasts (deferred) |
| `Src/Plugins/Library/ml_online/*` | ~15k | services (rejected) |
| `Src/Plugins/Library/ml_impex/*` | ~2k | iTunes import (deferred) |
| `Src/nde/nde.h` `Database.h` `Field.h` | 168 / 48 / 120 | DB engine API |
| `Src/gracenote/*` | ~1k + 8 DLLs | Gracenote (rejected) |
| `Src/omBrowser/browser.h` | 226 | browser control (rejected) |
| `Src/auth/api_auth.h` | 144 | accounts (rejected) |
| `Src/plist/types.h` `loader.cpp` | 262 / ~400 | plist (deferred) |
| `Src/wbm/main.cpp` | 167 | manifest tool (rejected) |
| `Src/Winamp/plush/*` | ~6k | 3D renderer (rejected) |

Line counts are `wc -l` on the files as shipped. "160+", "870+", "1900+" mark files whose exact length was not needed for the analysis; every citation in the body is to the specific lines read.

## Appendix B — Open questions for the next audit

1. Which of the 35 `MEDIAVIEW_COL_*` columns belong in the first library release? (The schema in DB-02 supports all of them; the *default* column sets in DB-08 are the decision.)
2. Does Blood 0.0.25 expose a SQLite binding? (Decides DB-01 vs DB-13.)
3. Does the Blood UI shell expose native menus, or must menus be drawn? (Decides UI-06.)
4. Can Blood read extended attributes / Finder tags? (Would beat guessing in MD-04.)
5. Does `sound/files/files.blood` expose the decoded bitrate and codec string, or must those come from `read_tags`? (DB-02 has columns for both; nothing in the audit filled them.)


