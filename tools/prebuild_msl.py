#!/usr/bin/env python3
"""Pre-translate converted .frag presets into .metal + .json metadata files for MacAMP's Metal GPU engine."""
import glob
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glsl_to_msl import translate


def extract_meta(frag_text):
    m = re.search(r"/\*\s*@milk-meta\s*\n(.*?)\n\*/", frag_text, re.S)
    if m:
        try:
            return json.loads(m.group(1))
        except Exception:
            pass
    return {}


def prebuild_dir(src_dir, dst_dir):
    os.makedirs(dst_dir, exist_ok=True)
    files = sorted(glob.glob(os.path.join(src_dir, "*.frag")))
    ok = 0
    for f in files:
        base = os.path.splitext(os.path.basename(f))[0]
        txt = open(f, errors="replace").read()
        msl, _ = translate(txt)
        meta = extract_meta(txt)
        with open(os.path.join(dst_dir, base + ".metal"), "w") as mf:
            mf.write(msl)
        with open(os.path.join(dst_dir, base + ".json"), "w") as jf:
            json.dump(meta, jf)
        ok += 1
    print(f"Prebuilt {ok} .metal + .json presets into {dst_dir}")


if __name__ == "__main__":
    prebuild_dir(sys.argv[1], sys.argv[2])
