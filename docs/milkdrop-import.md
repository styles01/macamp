# Converting your own MilkDrop (`.milk`) presets for MacAMP

MacAMP ships a native Metal MilkDrop-style visualizer and a MilkDrop preset converter.
To keep licensing clean, **MacAMP does not distribute Winamp/MilkDrop factory presets**
(either `.milk` files or converted versions): Winamp's license allows private use and study,
not redistribution, and individual presets are also copyrighted by their authors.

If you **already have** a MilkDrop preset library on your machine (from your own Winamp /
MilkDrop install, projectM presets you downloaded, or preset packs whose license allows you
to use them locally), you can convert them yourself in one step. The converted presets stay
on your machine in your user Library folder.

---

## What you need

- **macOS** with Python 3 (already present with Xcode / Command Line Tools: `/usr/bin/python3`).
- A folder containing `.milk` preset files (subfolders, nested author folders and uppercase `.MILK` extensions are all walked recursively) — standalone `.frag` GLSL files and folders containing them also work.
- **No `pip` packages are needed**, and you do **not** need Xcode's Metal compiler during conversion.
  MacAMP compiles the generated Metal shader source on your GPU when it loads each preset.

---

## Two ways to run the converter

### Option A — The easiest way: the double-clickable Mac wrapper (no Terminal commands needed)

If you have a built or downloaded `MacAMP.app`, it includes a small Mac launcher script inside its bundle:

```text
MacAMP.app/Contents/Resources/tools/milkdrop/import-milkdrop.command
```

1. In Finder, navigate to `MacAMP.app` → right-click → **Show Package Contents** → `Contents` → `Resources` → `tools` → `milkdrop`.
2. Double-click **`import-milkdrop.command`**.
   - First time only, macOS may block an unsigned script: right-click `import-milkdrop.command` → **Open** → confirm **Open**.
3. A **folder picker window** pops up. Choose your `.milk` presets folder and click **Choose**.
4. A Terminal window shows progress and a summary when done (a full ~558-preset library converts in one batch).

If you cloned the repo instead, the same file is at `tools/import-milkdrop.command`.

### Option B — Command line (recommended for custom options)

From the MacAMP repository root:

```bash
python3 tools/import_milkdrop.py "/path/to/your/milk/presets"
```

Or against the scripts bundled inside `MacAMP.app` (works from any working directory):

```bash
python3 "/Applications/MacAMP.app/Contents/Resources/tools/milkdrop/import_milkdrop.py" "/path/to/your/milk/presets"
```

You can pass **several folders or individual files at once** — for a full library of **~600 MilkDrop presets**, point it at the root folder of your preset pack and it recursively converts every subfolder in one command:

```bash
# Entire preset library (~600 presets across subfolders):
python3 tools/import_milkdrop.py "/path/to/Milkdrop2/presets"

# Several preset folders plus standalone .frag files, with Metal compile verification:
python3 tools/import_milkdrop.py "/path/to/Milkdrop2/presets" "/path/to/Extra Pack" my_shader.frag --verify --jobs 8
```

### Useful flags

Run `python3 tools/import_milkdrop.py --help` for the full list. Most useful:

| Flag | What it does |
| --- | --- |
| `--out DIR` | Write `.metal` + `.json` presets to a custom directory instead of MacAMP's default preset folder. |
| `--limit N` | Convert only the first `N` presets — handy for testing a preset pack quickly. |
| `--keep-frag` | Also keep the intermediate GLSL `.frag` files (written to `<out>/_frag/`) so you can inspect or edit them. |
| `--overwrite` | Allow overwriting existing `.metal` files with the same base name in `--out`. By default, duplicate names are **not** overwritten — they get disambiguated names like `Preset (Subfolder)` or `Preset (Subfolder 2)`. |
| `--verify` | After conversion, compile-check every generated shader pass with `xcrun metal -c` and print the exact pass rate (slower; requires Command Line Tools). |
| `--jobs N` | Number of parallel workers used by `--verify` (default `8`). |

**Example — quick 20-preset test with verification:**

```bash
python3 tools/import_milkdrop.py "/path/to/presets" --limit 20 --verify
```

---

## Importing a few presets without Terminal (in-app `OPEN` button and drag-and-drop)

Inside the **Visualization** window (`Alt+V`):

- Click **`OPEN`** in the top bar or press **`O`** (while the Vis window is focused — `O` on the Main window still cycles the classic LCD visualizer) to open a native multi-select file dialog for `.milk` and `.frag` files. Converted presets land in `~/Library/Application Support/MacAMP/Presets/Metal`, are loaded into the library immediately, and the newly imported preset is selected for you.
- **Drag and drop `.milk` or `.frag` files** from Finder straight onto the Visualization window. Preset drops are converted locally and selected; audio files dropped on Vis still go to your music playlist as usual. (Drag-and-drop handles dropped preset files — to convert an **entire folder of ~600 presets** with all subfolders, use `import-milkdrop.command` or the batch script above.)

## Where MacAMP looks for presets

On launch or rescan, MacAMP's Metal visualizer merges `.metal` presets from these folders **in this order**, skipping duplicate preset names:

1. **`~/Library/Application Support/MacAMP/Presets/Metal`** — the default output of `import_milkdrop.py` (your imported presets appear first!).
2. **`~/Library/Application Support/MacAMP/Presets/FactoryFragMetal`** — a local prebuilt conversion folder, if you used one.
3. **`assets/presets`** (inside `MacAMP.app/Contents/Resources/assets/presets` in the app bundle) — MacAMP's original bundled presets, which are freely redistributable and always included.

Each preset is a pair of files with the same base name:
- `Preset Name.metal` — the Metal shader source (compiled on your GPU when selected; compiled shaders are cached so switching back is instant).
- `Preset Name.json` — preset metadata and EEL per-frame / per-point scripts run by MacAMP's CPU EEL engine.

## How to load and use imported presets in MacAMP

1. Open the **Visualization** window with **`Alt+V`** (`Option+V`) or main menu → **`VISUALIZER`**.
2. If the Visualization window is already open while you run the importer, **press `L` inside the Visualization window** to rescan the library (you do not need to restart MacAMP). Closing and reopening the window with `Alt+V` also rescans automatically.
3. Inside the Visualization window:
   - `Space` / `N` / `→` — next preset (with 0.85 s crossfade and preset-name banner)
   - `P` / `←` — previous preset
   - `R` — random preset
   - `Tab` / `M` or `PRESETS (M)` button — open/close preset browser (`↑`/`↓` or `PageUp`/`PageDown` navigate, `Enter` or click row to load, `Esc` closes unchanged)
   - `OPEN` button or `O` — native `.milk` / `.frag` import dialog (or drag `.milk`/`.frag` files onto the window)
   - `L` — rescan preset library (reloads merged preset list without restarting)
   - `F` / `Enter` (browser closed) / **double-click** / macOS green button — fullscreen
   - `Esc` — leave fullscreen (does not close the window)
   - `Alt+V` — close the Visualization window

## Editing intermediate shaders or importing standalone `.frag` files

Standalone `.frag` files (including Shadertoy-style `mainImage(out vec4 fragColor, in vec2 fragCoord)` shaders) can be passed **directly** to `import_milkdrop.py` alongside `.milk` files — the batch tool wraps them with default metadata and converts them to `.metal` + `.json` in one run:

```bash
python3 tools/import_milkdrop.py /path/to/my_shader.frag
```

You can also pass `--keep-frag` to keep intermediate `.frag` files from `.milk` conversions, or use `glsl_to_msl.py` directly if you want custom `.json` metadata:

```bash
python3 - <<'EOF'
import sys
sys.path.insert(0, "tools")  # or .../MacAMP.app/Contents/Resources/tools/milkdrop
from glsl_to_msl import translate

glsl = open("my_shader.frag").read()
msl, _ = translate(glsl)
open("my_shader.metal", "w").write(msl)
open("my_shader.json", "w").write('{"title":"My Shader","flags":{"wave_alpha":0.25}}')
EOF
```

Drop the resulting `my_shader.metal` and `my_shader.json` into `~/Library/Application Support/MacAMP/Presets/Metal` and press `L` in the Visualization window.

## Coverage and licensing notes

- The converter translates MilkDrop `.milk` INI/scalar settings, EEL `init` / `per_frame` / `per_pixel` / custom shape and wave scripts, and the HLSL subset used by MilkDrop 2 `warp_shader` / `comp_shader` (`shader_body { ... }`).
- A local **558-preset** MilkDrop library converts **558/558 presets** and **558/558** (1116/1116 shader passes) compile both custom Metal warp and composite passes directly on Apple's Metal compiler. MacAMP also keeps a runtime default-composite fallback for extra robustness. Large libraries (~550–600+ presets) work best through `import-milkdrop.command` or `import_milkdrop.py` (single batch process), while individual presets can be dropped or opened in-app.
- Conversion is **local-only on your computer**. Converted factory presets should not be committed to public repositories or re-uploaded unless you have permission from their copyright holders. If you share presets publicly, stick to presets with an explicit permissive license and include that license's notice.
