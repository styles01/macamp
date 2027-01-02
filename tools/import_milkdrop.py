#!/usr/bin/env python3
"""
Import MilkDrop (.milk) presets into MacAMP's native Metal visualizer.

MacAMP does not ship Winamp/MilkDrop factory presets (their license does not allow
redistribution). If you own or have a MilkDrop preset library locally, point this
script at your .milk folder and it converts presets locally into .metal + .json
files that MacAMP compiles natively on the GPU.

Requires only Python 3 (standard library). No pip packages, no Metal toolchain needed
during conversion (MacAMP compiles the generated Metal source when loading presets).

Examples:
  python3 tools/import_milkdrop.py /path/to/Milkdrop2/presets
  python3 tools/import_milkdrop.py "/Users/you/Downloads/My Presets" /path/to/more/presets
  python3 tools/import_milkdrop.py presets --out ~/Desktop/ConvertedPresets --limit 20
"""
import argparse
import concurrent.futures
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import milk_to_frag  # noqa: E402
from prebuild_msl import prebuild_dir  # noqa: E402

DEFAULT_OUT = Path.home() / "Library" / "Application Support" / "MacAMP" / "Presets" / "Metal"


def collect_milk_files(sources, limit=None):
    """Recursively find .milk and .frag files (case-insensitive extension), sorted deterministically."""
    files = []
    for src in sources:
        p = Path(src).expanduser()
        if not p.exists():
            raise SystemExit("Source path not found: {}".format(p))
        if p.is_file():
            if p.suffix.lower() in (".milk", ".frag"):
                files.append(p.resolve())
            continue
        found = []
        for root, dirs, names in os.walk(str(p)):
            dirs.sort(key=lambda s: s.lower())
            for fn in sorted(names, key=str.lower):
                if os.path.splitext(fn)[1].lower() in (".milk", ".frag"):
                    found.append(Path(root) / fn)
        files.extend(found)
    files.sort(key=lambda x: str(x).lower())
    dedup_in = []
    seen_paths = set()
    for f in files:
        k = str(f)
        if k not in seen_paths:
            seen_paths.add(k)
            dedup_in.append(f)
    if limit is not None and limit > 0:
        dedup_in = dedup_in[:limit]
    return dedup_in


def assign_output_names(files, existing_stems=None):
    """Assign unique output base names, disambiguating same-name presets from different subfolders."""
    used = {}
    if existing_stems:
        for st in existing_stems:
            used[st.lower()] = None
    result = []
    for f in files:
        base = f.stem
        key = base.lower()
        if key not in used:
            used[key] = f
            result.append((f, base))
        else:
            parent = f.parent.name or "Imported"
            cand = "{} ({})".format(base, parent)
            n = 2
            while cand.lower() in used:
                cand = "{} ({} {})".format(base, parent, n)
                n += 1
            used[cand.lower()] = f
            result.append((f, cand))
    return result


def verify_metal_outputs(metal_dir, jobs):
    """Optional `xcrun metal -c` compile verification of generated .metal files (both passes)."""
    import subprocess

    msl_files = sorted(Path(metal_dir).glob("*.metal"))
    tasks = []
    for m in msl_files:
        for macro in ("MD_PASS_WARP", "MD_PASS_COMP"):
            tasks.append((m, macro))

    def compile_one(t):
        m, macro = t
        with tempfile.NamedTemporaryFile(suffix=".air", delete=False) as tf:
            out_air = tf.name
        try:
            r = subprocess.run(
                ["xcrun", "metal", "-c", "-Wno-everything", "-D{}=1".format(macro), str(m), "-o", out_air],
                capture_output=True,
                text=True,
            )
            return None if r.returncode == 0 else (m.name, macro, r.stderr.strip()[:200])
        finally:
            try:
                os.unlink(out_air)
            except OSError:
                pass

    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        errors = [e for e in ex.map(compile_one, tasks) if e is not None]
    total = len(tasks)
    return total, errors


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Batch convert local MilkDrop .milk presets and standalone .frag shaders into native Metal presets for MacAMP.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "Default output folder scanned first by MacAMP:\n"
            "  ~/Library/Application Support/MacAMP/Presets/Metal\n\n"
            "After converting, open the Visualization window in MacAMP (Alt+V or menu -> VISUALIZER).\n"
            "If it is already open, press L inside it to rescan the preset library."
        ),
    )
    parser.add_argument("sources", nargs="+", help="One or more .milk/.frag files or folders containing them (recursive, all subfolders).")
    parser.add_argument("--out", default=str(DEFAULT_OUT), help="Output directory for .metal + .json presets (default: %(default)s).")
    parser.add_argument("--keep-frag", action="store_true", help="Keep intermediate .frag GLSL files in <out>/_frag/ (useful for debugging).")
    parser.add_argument("--verify", action="store_true", help="Also run `xcrun metal -c` on every generated shader pass (requires Xcode command-line tools; slower).")
    parser.add_argument("--jobs", type=int, default=8, help="Parallel workers for --verify (default: 8).")
    parser.add_argument("--limit", type=int, default=None, help="Convert at most this many presets (useful for a quick test).")
    parser.add_argument("--overwrite", action="store_true", help="Allow overwriting existing .metal files with the same base name in the output folder.")
    args = parser.parse_args(argv)

    t0 = time.time()
    milk_files = collect_milk_files(args.sources, args.limit)
    if not milk_files:
        print("No .milk or .frag files found in: {}".format(", ".join(args.sources)), file=sys.stderr)
        return 2

    out_dir = Path(args.out).expanduser().resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    if args.keep_frag:
        frag_dir = out_dir / "_frag"
        frag_dir.mkdir(parents=True, exist_ok=True)
        cleanup_tmp = False
        tmp_ctx = None
    else:
        tmp_ctx = tempfile.TemporaryDirectory(prefix="macamp-milk-frag-")
        frag_dir = Path(tmp_ctx.name)
        cleanup_tmp = True

    existing_stems = [] if args.overwrite else [p.stem for p in out_dir.glob("*.metal")]
    pairs = assign_output_names(milk_files, existing_stems)
    ok = 0
    imported_bases = []
    failures = []

    default_meta = {
        "title": "",
        "decay_default": 0.98,
        "gamma_default": 1.0,
        "wave_speed": 1.0,
        "warp_speed": 1.0,
        "warp_scale": 1.0,
        "flags": {"wave_alpha": 0.3, "wave_r": 0.4, "wave_g": 0.9, "wave_b": 1.0, "wave_mode": 0, "wave_dots": 0, "wave_thick": 0, "wave_additive": 1, "wrap": 1},
        "scalars": {},
        "shapes": {},
        "waves": {},
        "default_motion": {"zoom": 1.0, "zoomexp": 1.0, "rot": 0.0, "warp": 0.0, "cx": 0.5, "cy": 0.5, "dx": 0.0, "dy": 0.0, "sx": 1.0, "sy": 1.0},
    }
    for src, base in pairs:
        dst = frag_dir / (base + ".frag")
        try:
            if src.suffix.lower() == ".frag":
                meta = dict(default_meta)
                meta["title"] = base
                raw_frag = src.read_text(errors="replace")
                dst.write_text("/* @milk-meta\n" + json.dumps(meta) + "\n*/\n" + raw_frag)
                good, msg = True, "ok"
            else:
                good, msg = milk_to_frag.convert_preset_file(str(src), str(dst))
        except Exception as exc:  # keep batch going on individual malformed presets
            good, msg = False, "exception: {}".format(exc)
        if good and dst.exists():
            ok += 1
            imported_bases.append(base)
        else:
            failures.append((src.name, str(msg or "conversion failed")))

    # Translate .frag -> .metal (+ extract metadata .json). Writes alongside into out_dir.
    prebuilt_before = len(list(out_dir.glob("*.metal")))
    prebuild_dir(str(frag_dir), str(out_dir))
    metal_count = len(list(out_dir.glob("*.metal")))

    if tmp_ctx is not None:
        tmp_ctx.cleanup()

    elapsed = time.time() - t0
    print("")
    for b in imported_bases:
        print("MACAMP_IMPORTED_BASE=" + b)
    print("MacAMP MilkDrop preset import complete in {:.1f}s".format(elapsed))
    print("  Preset files found:     {}".format(len(milk_files)))
    print("  Converted to shader:    {}".format(ok))
    print("  Failed conversions:     {}".format(len(failures)))
    print("  Shaders written now:     {}".format(ok))
    print("  Total .metal in output: {}".format(metal_count))
    print("  Output folder:          {}".format(out_dir))

    if failures:
        print("\nPresets skipped (these use constructs outside the current translator subset):")
        for name, reason in failures[:15]:
            print("  - {}: {}".format(name[:70], reason[:110]))
        if len(failures) > 15:
            print("  ... and {} more".format(len(failures) - 15))

    if args.verify:
        print("\nVerifying Metal shaders with xcrun metal (both warp and composite passes)...")
        total, errs = verify_metal_outputs(str(out_dir), max(1, args.jobs))
        passed = total - len(errs)
        print("  Metal compile pass rate: {}/{} passes ({:.2f}%)".format(passed, total, 100.0 * passed / max(1, total)))
        for fname, macro, msg in errs[:10]:
            print("  - {} [{}]: {}".format(fname, macro, msg.replace("\n", " ")[:140]))
        print("  Note: MacAMP automatically substitutes a fallback composite pass if one ever fails at runtime.")

    print("\nLoad in MacAMP:")
    print("  1. Open MacAMP and open the Visualization window (Alt+V, or menu -> VISUALIZER).")
    print("  2. If the Visualization window is already open, press L inside it to rescan the preset library.")
    print("  3. Space / N = next preset, Tab / M = preset browser, O or OPEN = import more presets, F / Enter = fullscreen.")
    return 0 if ok > 0 else 3


if __name__ == "__main__":
    sys.exit(main())
