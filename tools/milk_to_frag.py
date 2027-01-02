import re
#!/usr/bin/env python3
"""Convert MilkDrop .milk presets into GLSL .frag fragment shaders.

Self-contained per preset:
  - Leading /* @milk-meta {...} */ JSON block holds preset scalars, init/per-frame EEL
    strings (executed once per frame by the host's CPU EEL VM), custom wave/shape
    scripts, per-pixel variable -> uniform-slot mapping, and user var uniform slots.
  - Pure GLSL fragment body: milk_warp(uv), milk_comp(uv, warped_rgb), plus mainImage.

Modes via #define:
  - Default (standalone / Shadertoy): mainImage runs warp then comp on iChannel0.
  - MD_PASS_WARP : feedback warp pass only (writes to feedback target).
  - MD_PASS_COMP : composite pass only (iChannel0 holds warped + wave-composited frame).

Pure Python stdlib.
"""
import json
import math
import os
import re
import sys

# ---------------------------------------------------------------------------
# .milk container
# ---------------------------------------------------------------------------

def _join_numbered(d):
    """MilkDrop joins numbered lines with linefeed marker (` or \\x01), strips // and \\\\ comments."""
    if not d:
        return ""
    raw = "".join(d[k] + "\x01" for k in sorted(d))
    out = []
    in_comment = False
    i = 0
    n = len(raw)
    while i < n:
        ch = raw[i]
        if in_comment:
            if ch in ("\x01", "`"):
                in_comment = False
                out.append(" ")
        else:
            nxt = raw[i + 1] if i + 1 < n else ""
            if (ch == "\\" and nxt == "\\") or (ch == "/" and nxt == "/"):
                in_comment = True
                i += 1
            elif ch in ("`", "\x01"):
                out.append(" ")
            else:
                out.append(ch)
        i += 1
    return "".join(out)


def _is_num(s):
    try:
        float(s.strip())
        return True
    except ValueError:
        return False


def parse_milk_container(text):
    text = text.lstrip("\ufeff")
    kv = {}
    for raw in text.splitlines():
        s = raw.strip()
        if not s or s.startswith("[") or "=" not in s:
            continue
        k, v = s.split("=", 1)
        kv[k.strip().lower()] = v

    def num_list(prefix):
        out = {}
        for k, v in kv.items():
            if k.startswith(prefix + "_"):
                t = k[len(prefix) + 1:]
                if t.isdigit():
                    out[int(t)] = v
        return _join_numbered(out)

    # Init aliases: per_frame_init_N or init_N
    init_vals = {}
    for k, v in kv.items():
        for pref in ("per_frame_init_", "init_"):
            if k.startswith(pref):
                t = k[len(pref):]
                if t.isdigit():
                    # per_frame_init takes precedence only if init_ not already set
                    init_vals[int(t)] = v

    scalars = {}
    for k, v in kv.items():
        if _is_num(v):
            scalars[k] = float(v)

    waves = {}
    shapes = {}
    for k, v in kv.items():
        m = re.match(r"wave(?:_code|code)?_(\d+)_(.+)$", k)
        if m:
            waves.setdefault(int(m.group(1)), {})[m.group(2)] = _clean_sub_code(m.group(2), v)
            continue
        m = re.match(r"shape(?:_code|code)?_(\d+)_(.+)$", k)
        if m:
            shapes.setdefault(int(m.group(1)), {})[m.group(2)] = _clean_sub_code(m.group(2), v)

    return {
        "scalars": scalars,
        "init": _join_numbered(init_vals),
        "per_frame": num_list("per_frame"),
        "per_pixel": num_list("per_pixel"),
        "warp_hlsl": _join_hlsl(kv, "warp"),
        "comp_hlsl": _join_hlsl(kv, "comp"),
        "waves": waves,
        "shapes": shapes,
    }


def _clean_sub_code(sub, v):
    sl = sub.lower()
    if sl.startswith(("per_frame", "per_point", "init")) or sl.startswith("code"):
        # These are numbered lines joined below by _collect_sub_eel; raw here
        return v
    if _is_num(v):
        return float(v)
    return v


def _collect_sub_eel(subkv, kind_prefixes):
    by_num = {}
    for k, v in subkv.items():
        kl = k.lower()
        for pref in kind_prefixes:
            if kl.startswith(pref):
                tail = kl[len(pref):]
                if tail.isdigit():
                    by_num[int(tail)] = v
    return _join_numbered(by_num)


def _join_hlsl(kv, prefix):
    d = {}
    for k, v in kv.items():
        if k.startswith(prefix + "_"):
            t = k[len(prefix) + 1:]
            if t.isdigit():
                d[int(t)] = v
    if not d:
        return ""
    # HLSL lines separated by backtick marker
    return "\n".join(d[k] for k in sorted(d)).replace("`", "\n")


# Normalize custom wave/shape code strings which used backtick separators:
def normalize_sub_codes(milk):
    out_w = {}
    for ix, skv in milk["waves"].items():
        clean = dict(skv)
        # Re-collect raw numbered entries from original keys preserved? They are keyed per_point1 etc.
        # Convert numbered per_pointN / per_frameN / initN values that contain ` or line pieces:
        for kind, prefs in (("per_point", ("per_point",)), ("per_frame", ("per_frame",)), ("init", ("init",))):
            by_num = {}
            for sk, sv in list(skv.items()):
                sl = sk.lower()
                for p in prefs:
                    if sl.startswith(p):
                        t = sl[len(p):]
                        if t.isdigit():
                            by_num[int(t)] = str(sv)
            if by_num:
                clean["eel_" + kind] = _join_numbered(by_num)
        out_w[ix] = clean
    out_s = {}
    for ix, skv in milk["shapes"].items():
        clean = dict(skv)
        for kind, prefs in (("per_frame", ("per_frame",)), ("init", ("init",))):
            by_num = {}
            for sk, sv in list(skv.items()):
                sl = sk.lower()
                for p in prefs:
                    if sl.startswith(p):
                        t = sl[len(p):]
                        if t.isdigit():
                            by_num[int(t)] = str(sv)
            if by_num:
                clean["eel_" + kind] = _join_numbered(by_num)
        out_s[ix] = clean
    return out_w, out_s


# ---------------------------------------------------------------------------
# EEL lexer & Pratt parser
# ---------------------------------------------------------------------------

class EelError(Exception):
    pass


TOKEN_RE = re.compile(r"""
    (?P<ws>\s+) |
    (?P<num>(?:\d+\.\d*|\.\d+|\d+)(?:[eE][+-]?\d+)?) |
    (?P<id>[A-Za-z_][A-Za-z_0-9]*) |
    (?P<str>"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*') |
    (?P<op>\+=|-=|\*=|/=|%=|\^=|==|!=|<=|>=|&&|\|\||[+\-*/%^=<>!&|?:(),;])
""", re.X)


def eel_tokenize(src):
    toks = []
    pos = 0
    n = len(src)
    while pos < n:
        m = TOKEN_RE.match(src, pos)
        if not m:
            pos += 1
            continue
        pos = m.end()
        kind = m.lastgroup
        if kind == "ws":
            continue
        val = m.group(kind)
        if kind == "str":
            # NSEEL treats string literals as comments (value 0)
            toks.append(("num", "0"))
        else:
            toks.append((kind, val))
    toks.append(("end", ""))
    return toks


BP = {
    ";": (1, 2),
    "=": (3, 3), "+=": (3, 3), "-=": (3, 3), "*=": (3, 3), "/=": (3, 3), "%=": (3, 3), "^=": (3, 3), "&=": (3, 3), "|=": (3, 3),
    "?": (5, 5),
    "||": (7, 8), "|": (7, 8),
    "&&": (9, 10), "&": (9, 10),
    "==": (11, 12), "!=": (11, 12),
    "<": (13, 14), ">": (13, 14), "<=": (13, 14), ">=": (13, 14),
    "+": (15, 16), "-": (15, 16),
    "*": (17, 18), "/": (17, 18), "%": (17, 18),
    "^": (21, 20),
}
ASSIGN_OPS = {"=", "+=", "-=", "*=", "/=", "%=", "^=", "&=", "|="}


class Parser:
    def __init__(self, src):
        self.toks = eel_tokenize(src)
        self.i = 0

    def peek(self):
        return self.toks[self.i]

    def next(self):
        t = self.toks[self.i]
        self.i += 1
        return t

    def parse_program(self):
        return self.parse_expr(0)

    def parse_expr(self, min_bp=0):
        kind, val = self.next()
        if kind == "end":
            node = ("num", "0")
        elif val == "(":
            node = self.parse_expr(0)
            if self.peek()[1] == ")":
                self.next()
        elif val == "-":
            node = ("unary", "-", self.parse_expr(19))
        elif val == "+":
            node = self.parse_expr(19)
        elif val == "!":
            node = ("unary", "!", self.parse_expr(19))
        elif kind == "num":
            node = ("num", val)
        elif val == ";":
            node = ("num", "0")
        elif kind == "id":
            name = val.lower()
            if self.peek()[1] == "(":
                self.next()
                args = []
                while self.peek()[1] != ")" and self.peek()[0] != "end":
                    args.append(self.parse_expr(0))
                    if self.peek()[1] == ",":
                        self.next()
                    else:
                        break
                if self.peek()[1] == ")":
                    self.next()
                node = ("call", name, args)
            else:
                node = ("var", name)
        else:
            raise EelError(f"unexpected token {kind} {val!r}")

        while True:
            k, op = self.peek()
            if k != "op" or op not in BP:
                break
            lbp, rbp = BP[op]
            if lbp < min_bp:
                break
            self.next()
            if op == "?":
                texpr = self.parse_expr(0)
                if self.peek()[1] == ":":
                    self.next()
                fexpr = self.parse_expr(rbp)
                node = ("ternary", node, texpr, fexpr)
            elif op == ";":
                if self.peek()[0] == "end" or self.peek()[1] in (")",):
                    node = ("seq", node, ("num", "0"))
                else:
                    rhs = self.parse_expr(lbp)
                    node = ("seq", node, rhs)
            else:
                rhs = self.parse_expr(rbp)
                node = ("bin", op, node, rhs)
        return node


READONLY_BUILTINS = {
    "time", "fps", "frame", "progress",
    "bass", "mid", "treb", "vol", "bass_att", "mid_att", "treb_att", "vol_att",
    "meshx", "meshy", "pixelsx", "pixelsy", "aspectx", "aspecty",
} | {f"q{i}" for i in range(1, 33)}

PV_VARS = {"x", "y", "rad", "ang"}

MOTION_VARS = ["zoom", "zoomexp", "rot", "warp", "cx", "cy", "dx", "dy", "sx", "sy"]

# Fixed uniform slots in u_p[256]:
FIXED_SLOTS = {
    "time": 0, "fps": 1, "frame": 2, "progress": 3,
    "bass": 4, "mid": 5, "treb": 6, "vol": 7,
    "bass_att": 8, "mid_att": 9, "treb_att": 10, "vol_att": 11,
    "meshx": 12, "meshy": 13, "pixelsx": 14, "pixelsy": 15,
    "aspectx": 16, "aspecty": 17,
}
for _i in range(1, 33):
    FIXED_SLOTS[f"q{_i}"] = 20 + _i - 1
# Motion inputs after per-frame EEL:
for _i, _m in enumerate(MOTION_VARS):
    FIXED_SLOTS["pf_" + _m] = 60 + _i
# Preset static/effect params in u_p[72..95]:
# u_p[72]=decay, u_p[73]=gamma, u_p[74]=echo_zoom, u_p[75]=echo_alpha, u_p[76]=echo_orient_x, u_p[77]=echo_orient_y,
# u_p[78]=brighten, u_p[79]=darken, u_p[80]=solarize, u_p[81]=invert, u_p[82]=darken_center, u_p[83]=wrap,
# u_p[84]=warp_speed, u_p[85]=warp_scale, u_p[86]=hue_shader, u_p[87]=fshader
DYN_USER_BASE = 96  # dynamic per-pixel vars start here (up to 255)

READ_SLOT_NAMES = {
    "decay": 72, "gamma": 73, "echo_zoom": 74, "echo_alpha": 75, "echo_orient": 76,
    "wrap": 83, "wave_a": 100 - 4, "wave_r": 101 - 4, "wave_g": 102 - 4, "wave_b": 103 - 4,
    "wave_x": 104 - 4, "wave_y": 105 - 4, "wave_mystery": 106 - 4, "wave_mode": 107 - 4,
}


class PPEmitter:
    def __init__(self, user_slots):
        self.user_slots = user_slots  # name -> u_p slot for per-frame initial value of dynamic vars
        self.mutable = set()  # names of local float vars `v_<name>` active in per-pixel
        self.tmp_i = 0

    def fresh(self):
        self.tmp_i += 1
        return f"__t{self.tmp_i}"

    def var(self, name):
        if name in PV_VARS:
            return f"pv_{name}"
        if name in self.mutable:
            return f"v_{name}"
        if name in FIXED_SLOTS:
            return f"u_p[{FIXED_SLOTS[name]}]"
        if name in READ_SLOT_NAMES:
            return f"u_p[{READ_SLOT_NAMES[name]}]"
        # Custom vars not assigned in per-vertex are uninitialized scratch (0.0); per-frame vars bridge only via q1..q32 (FIXED_SLOTS).
        return "0.0"

    def collect_assigned(self, node, out):
        if not isinstance(node, tuple):
            return
        tag = node[0]
        if tag == "bin" and node[1] in ASSIGN_OPS:
            lhs = node[2]
            if lhs[0] == "var":
                out.add(lhs[1])
            self.collect_assigned(node[3], out)
            return
        if tag in ("seq", "ternary", "unary", "call"):
            for ch in node[1:]:
                if isinstance(ch, tuple):
                    self.collect_assigned(ch, out)
                elif isinstance(ch, list):
                    for a in ch:
                        self.collect_assigned(a, out)
        elif tag == "bin":
            self.collect_assigned(node[2], out)
            self.collect_assigned(node[3], out)

    def collect_read_vars(self, node, out):
        if not isinstance(node, tuple):
            return
        if node[0] == "var":
            out.add(node[1])
            return
        for ch in node[1:]:
            if isinstance(ch, tuple):
                self.collect_read_vars(ch, out)
            elif isinstance(ch, list):
                for a in ch:
                    self.collect_read_vars(a, out)

    def bin(self, op, a, b):
        table = {
            "+": f"(({a}) + ({b}))", "-": f"(({a}) - ({b}))", "*": f"(({a}) * ({b}))",
            "/": f"md_div({a}, {b})", "%": f"md_mod({a}, {b})", "^": f"md_pow({a}, {b})",
            "==": f"md_equal({a}, {b})", "!=": f"(1.0 - md_equal({a}, {b}))",
            "<": f"md_below({a}, {b})", ">": f"md_above({a}, {b})",
            "<=": f"(1.0 - md_above({a}, {b}))", ">=": f"(1.0 - md_below({a}, {b}))",
            "&&": f"md_band({a}, {b})", "&": f"md_band({a}, {b})",
            "||": f"md_bor({a}, {b})", "|": f"md_bor({a}, {b})",
        }
        return table.get(op, f"(({a}) + ({b}))")

    def assign_stmts(self, target, op, rhs):
        if op == "=": return f"{target} = {rhs};"
        if op == "+=": return f"{target} = ({target}) + ({rhs});"
        if op == "-=": return f"{target} = ({target}) - ({rhs});"
        if op == "*=": return f"{target} = ({target}) * ({rhs});"
        if op == "/=": return f"{target} = md_div({target}, {rhs});"
        if op == "%=": return f"{target} = md_mod({target}, {rhs});"
        if op == "^=": return f"{target} = md_pow({target}, {rhs});"
        if op == "&=": return f"{target} = md_band({target}, {rhs});"
        if op == "|=": return f"{target} = md_bor({target}, {rhs});"
        return f"{target} = {rhs};"

    def emit_val(self, node, pre):
        """Return GLSL float expression string, appending side-effect lines to `pre`."""
        tag = node[0]
        if tag == "num":
            try:
                v = float(node[1])
            except ValueError:
                return "0.0"
            if math.isnan(v) or math.isinf(v):
                return "0.0"
            txt = f"{v:.8g}" if v != 0.0 else "0"
            if "." not in txt and "e" not in txt and "E" not in txt:
                txt += ".0"
            return txt
        if tag == "var":
            return self.var(node[1])
        if tag == "unary":
            a = self.emit_val(node[2], pre)
            if node[1] == "-": return f"(-{a})"
            return f"md_bnot({a})"
        if tag == "ternary":
            c = self.emit_val(node[1], pre)
            t = self.emit_val(node[2], pre)
            f = self.emit_val(node[3], pre)
            return f"((abs({c}) > 0.00001) ? ({t}) : ({f}))"
        if tag == "seq":
            self.emit_stmt(node[1], pre)
            return self.emit_val(node[2], pre)
        if tag == "bin":
            op = node[1]
            if op in ASSIGN_OPS:
                lhs = node[2]
                rhs = self.emit_val(node[3], pre)
                if lhs[0] == "var":
                    tgt = self.var(lhs[1])
                    pre.append(self.assign_stmts(tgt, op, rhs))
                    return tgt
                if lhs[0] == "call" and lhs[1] in ("megabuf", "gmegabuf") and lhs[2]:
                    idx = self.emit_val(lhs[2][0], pre)
                    pre.append(f"md_mem_write({idx}, {rhs});")
                    return f"md_mem_read({idx})"
                return rhs
            a = self.emit_val(node[2], pre)
            b = self.emit_val(node[3], pre)
            return self.bin(op, a, b)
        if tag == "call":
            name = node[1]
            if name == "loop":
                # Value-position loop: run body via temp accumulator
                n = self.emit_val(node[2][0], pre) if node[2] else "1.0"
                acc = self.fresh()
                pre.append(f"float {acc} = 0.0;")
                pre.append(f"for (float {acc}_i = 0.0; {acc}_i < min(floor({n}), 5000.0); {acc}_i += 1.0) {{")
                body_pre = []
                last = "0.0"
                for a in node[2][1:]:
                    last = self.emit_val(a, body_pre)
                pre.extend("    " + l for l in body_pre)
                pre.append(f"    {acc} = {last};")
                pre.append("}")
                return acc
            args = [self.emit_val(a, pre) for a in node[2]]
            return self.call(name, args)
        return "0.0"

    def call(self, name, args):
        n = len(args)
        a0 = args[0] if n > 0 else "0.0"
        a1 = args[1] if n > 1 else "0.0"
        a2 = args[2] if n > 2 else "0.0"
        if name == "if" and n >= 2:
            f = a2 if n >= 3 else "0.0"
            return f"((abs({a0}) > 0.00001) ? ({a1}) : ({f}))"
        m1 = {
            "sqr": f"(({a0}) * ({a0}))", "bnot": f"md_bnot({a0})",
            "sign": f"(({a0}) > 0.00001 ? 1.0 : (({a0}) < -0.00001 ? -1.0 : 0.0))",
            "int": f"trunc({a0})", "sin": f"sin({a0})", "cos": f"cos({a0})", "tan": f"tan({a0})",
            "asin": f"asin(clamp({a0}, -1.0, 1.0))", "acos": f"acos(clamp({a0}, -1.0, 1.0))",
            "atan": f"atan({a0})", "abs": f"abs({a0})", "sqrt": f"sqrt(max({a0}, 0.0))",
            "exp": f"exp(clamp({a0}, -50.0, 50.0))", "log": f"log(max({a0}, 1e-12))",
            "log10": f"(log(max({a0}, 1e-12)) * 0.43429448)", "floor": f"floor({a0})", "ceil": f"ceil({a0})",
            "sinh": f"sinh({a0})", "cosh": f"cosh({a0})", "tanh": f"tanh({a0})",
        }
        if name in m1:
            return m1[name]
        if name in ("above", "below", "equal", "sigmoid", "pow", "min", "max"):
            g = {"above": "md_above", "below": "md_below", "equal": "md_equal",
                 "sigmoid": "md_sigmoid", "pow": "md_pow"}.get(name, name)
            return f"{g}({a0}, {a1})"
        if name == "atan2":
            return f"atan({a0}, {a1})"
        if name == "rand":
            return f"md_rand({a0}, pv_px, u_seed)"
        if name in ("band",): return f"md_band({a0}, {a1})"
        if name in ("bor",): return f"md_bor({a0}, {a1})"
        if name in ("megabuf", "gmegabuf"):
            return f"md_mem_read({a0})"
        return "0.0"

    def emit_stmt(self, node, out):
        if node[0] == "seq":
            self.emit_stmt(node[1], out)
            self.emit_stmt(node[2], out)
            return
        if node[0] == "bin" and node[1] in ASSIGN_OPS:
            lhs = node[2]
            if lhs[0] == "var":
                rhs = self.emit_val(node[3], out)
                out.append(self.assign_stmts(self.var(lhs[1]), node[1], rhs))
                return
            if lhs[0] == "call" and lhs[1] in ("megabuf", "gmegabuf") and lhs[2]:
                idx = self.emit_val(lhs[2][0], out)
                rhs = self.emit_val(node[3], out)
                out.append(f"md_mem_write({idx}, {rhs});")
                return
        # General expression or loop statements via loop helper
        if node[0] == "call" and node[1] == "loop":
            pre = []
            n = self.emit_val(node[2][0], pre) if node[2] else "1.0"
            out.extend(pre)
            iv = self.fresh()
            out.append(f"for (float {iv} = 0.0; {iv} < min(floor({n}), 5000.0); {iv} += 1.0) {{")
            for a in node[2][1:]:
                self.emit_stmt(a, out)
            # Reindent body added after for header
            out.append("}")
            # Indent inner lines between for and closing
            for k in range(len(out) - 2, -1, -1):
                if out[k].startswith("for (float " + iv):
                    break
                out[k] = "    " + out[k]
            return
        pre = []
        self.emit_val(node, pre)
        out.extend(pre)


GLSL_HELPERS = r"""// ---- MilkDrop EEL math helpers (GLSL) ----
float md_div(float a, float b) { return abs(b) > 1e-12 ? a / b : 0.0; }
float md_mod(float a, float b) { return abs(b) > 1e-9 ? a - trunc(a / b) * b : 0.0; }
vec2 md_mod(vec2 a, vec2 b) { return a - b * floor(a / b); }
vec3 md_mod(vec3 a, vec3 b) { return a - b * floor(a / b); }
vec4 md_mod(vec4 a, vec4 b) { return a - b * floor(a / b); }
float md_above(float a, float b) { return a > b + 0.00001 ? 1.0 : 0.0; }
float md_below(float a, float b) { return a < b - 0.00001 ? 1.0 : 0.0; }
float md_equal(float a, float b) { return abs(a - b) <= 0.00001 ? 1.0 : 0.0; }
float md_bnot(float a) { return abs(a) <= 0.00001 ? 1.0 : 0.0; }
float md_band(float a, float b) { return (abs(a) > 0.00001 && abs(b) > 0.00001) ? 1.0 : 0.0; }
float md_bor(float a, float b) { return (abs(a) > 0.00001 || abs(b) > 0.00001) ? 1.0 : 0.0; }
float md_sigmoid(float x, float c) { float t = 1.0 + exp(clamp(-x * c, -60.0, 60.0)); return t > 0.00001 ? 1.0 / t : 0.0; }
float md_pow(float a, float b) {
    float base = max(abs(a), 1e-12);
    float p = pow(base, clamp(b, -32.0, 32.0));
    if (a < 0.0 && abs(fract(b)) < 0.0001) {
        int bi = int(floor(abs(b) + 0.5));
        return (bi % 2 == 0) ? p : -p;
    }
    return a < 0.0 ? -p : p;
}
float md_hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}
float md_rand(float x, vec2 px, vec2 seed) {
    float n = max(floor(x), 1.0);
    return md_hash12(px + seed * 137.0) * n;
}
"""


# ---------------------------------------------------------------------------
# HLSL (MilkDrop include.fx / shader_body) -> GLSL translation
# ---------------------------------------------------------------------------

HLSL_SAMPLER_IDS = {
    "sampler_main": 0, "sampler_fc_main": 0, "sampler_pc_main": 0, "sampler_fw_main": 0, "sampler_pw_main": 0,
    "sampler_FC_main": 0, "sampler_PC_main": 0, "sampler_FW_main": 0, "sampler_PW_main": 0,
    "sampler_blur1": 2, "sampler_blur2": 3, "sampler_blur3": 4,
    "sampler_noise_lq": 5, "sampler_noise_lq_lite": 5, "sampler_noise_mq": 6, "sampler_noise_hq": 7,
    "sampler_noisevol_lq": 6, "sampler_noisevol_hq": 7,
}

# Well-known preset image textures -> IDs >= 16 (mapped by basename in host texture table)
KNOWN_IMAGE_NAMES = [
    "image415", "cells", "clouds", "clouds2", "facade01", "heart", "kaite", "lichen",
    "manyfish", "onefish", "paper", "prayerwheel", "ruin", "seaweed", "sky",
    "smalltiled_colors3", "smalltiled_electric_nebula", "smalltiled_ensign_meat",
    "smalltiled_lizard_scales", "sunrise", "wrenches", "rose", "web", "worms", "shub1",
]
for _i, _nm in enumerate(KNOWN_IMAGE_NAMES):
    for _pref in ("sampler_", "sampler_fc_", "sampler_fw_", "sampler_pw_", "sampler_pc_"):
        HLSL_SAMPLER_IDS[_pref + _nm] = 16 + _i

# Extra sampler names sometimes written directly by presets
HLSL_SAMPLER_IDS.update({
    "sampler_rand00": 16, "sampler_rand00_smalltiled": 16, "sampler_rand01": 21,
    "sampler_grad3": 20, "sampler_pic": 18, "sampler_pw_noise_lq": 5,
    "sampler_fc_clouds": HLSL_SAMPLER_IDS["sampler_clouds"],
    "sampler_fc_clouds2": HLSL_SAMPLER_IDS["sampler_clouds2"],
    "sampler_fc_heart": HLSL_SAMPLER_IDS["sampler_heart"],
    "sampler_fc_seaweed": HLSL_SAMPLER_IDS["sampler_seaweed"],
    "sampler_fc_sunrise": HLSL_SAMPLER_IDS["sampler_sunrise"],
    "sampler_fw_clouds": HLSL_SAMPLER_IDS["sampler_clouds"],
    "sampler_fw_lichen": HLSL_SAMPLER_IDS["sampler_lichen"],
    "sampler_fw_wrenches": HLSL_SAMPLER_IDS["sampler_wrenches"],
})


def hlsl_to_glsl_code(src):
    # Remove // comments (after backtick expansion)
    src = src.replace("`", "\n")
    src = re.sub(r"\bsampler\s+\w+\s*=\s*sampler_state\s*\{[^}]*\}\s*;?", "", src, flags=re.S)
    lines = []
    for l in src.splitlines():
        l = re.sub(r"//.*$", "", l)
        lines.append(l)
    s = "\n".join(lines)
    s = re.sub(r"\bsampler\s+\w+\s*;?", "", s)

    # Remove HLSL preprocessor defines if present (handled via helper functions)
    s = re.sub(r"^\s*#.*$", "", s, flags=re.M)

    # Sampler arguments inside tex2D / tex3D / tex2d / tex3d -> integer IDs (first pass with regex)
    def repl_tex(m):
        fn = m.group(1)
        samp = m.group(2)
        rest = m.group(3)
        sid = HLSL_SAMPLER_IDS.get(samp, 16)
        return f"md_tex({sid}, {rest}"
    # Match tex2D( sampler_name, ... ) keeping balanced parens via simple scanner below
    out = []
    i = 0
    n = len(s)
    while i < n:
        m = re.match(r"\b(tex2D|tex2d|tex3D|tex3d|GetBlur1|GetBlur2|GetBlur3|GetMain|GetPixel)\s*\(", s[i:])
        if m:
            fname = m.group(1)
            j = i + m.end()
            # collect arguments to balanced ')'
            depth = 1
            args = []
            cur = []
            while j < n and depth > 0:
                ch = s[j]
                if ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth == 0:
                        break
                if ch == "," and depth == 1:
                    args.append("".join(cur))
                    cur = []
                else:
                    cur.append(ch)
                j += 1
            args.append("".join(cur))
            j += 1  # skip ')'
            args_t = [hlsl_to_glsl_code(a).strip() for a in args]
            if fname in ("GetMain", "GetPixel") and args_t:
                out.append(f"md_tex(0, {args_t[0]}).xyz")
            elif fname == "GetBlur1" and args_t:
                out.append("md_getblur(2, " + args_t[0] + ")")
            elif fname == "GetBlur2" and args_t:
                out.append("md_getblur(3, " + args_t[0] + ")")
            elif fname == "GetBlur3" and args_t:
                out.append("md_getblur(4, " + args_t[0] + ")")
            elif fname in ("tex3D", "tex3d"):
                sid = HLSL_SAMPLER_IDS.get(args_t[0], 6)
                uv = args_t[1] if len(args_t) > 1 else "vec3(0.5)"
                out.append(f"md_tex3d({sid}, {uv})")
            elif args_t:
                sid = HLSL_SAMPLER_IDS.get(args_t[0], 16)
                uv = args_t[1] if len(args_t) > 1 else "vec2(0.5)"
                out.append(f"md_tex({sid}, {uv})")
            i = j
            continue
        out.append(s[i])
        i += 1
    s = "".join(out)

    # Types & intrinsics token replacement (longest first)
    type_map = [
        (r"\bfloat4x3\b", "mat3x4"), (r"\bfloat3x4\b", "mat4x3"),
        (r"\bfloat2x2\b", "mat2"), (r"\bfloat3x3\b", "mat3"), (r"\bfloat4x4\b", "mat4"),
        (r"\bfloat2x3\b", "mat2x3"), (r"\bfloat3x2\b", "mat3x2"),
        (r"\bfloat4\b", "vec4"), (r"\bfloat3\b", "vec3"), (r"\bfloat2\b", "vec2"),
        (r"\bhalf4\b", "vec4"), (r"\bhalf3\b", "vec3"), (r"\bhalf2\b", "vec2"), (r"\bhalf\b", "float"), (r"\bfloat1\b", "float"), (r"\bfloat1x1\b", "float"),
        (r"\bdword\b", "int"), (r"\buint\b", "int"),
        (r"\btex2D\b", "md_tex"), (r"\btex2d\b", "md_tex"),
        (r"\bfrac\b", "fract"), (r"\blerp\b", "md_lerp"), (r"\bsaturate\b", "md_sat"),
        (r"\brsqrt\b", "inversesqrt"),
    ]
    s = re.sub(r"\bfloat2x2\s*\(", "md_hlsl_mat2(", s)
    for pat, rep in type_map:
        s = re.sub(pat, rep, s)
    s = re.sub(r"\bint\s*\(", "int(", s)
    # HLSL allows implicit scalar/vector truncation on typed assignments; wrap RHS in typed overload helpers.
    # Map HLSL include.fx variable names directly to uniform slots (no #define collisions).
    h_vars = {
        "time": "(u_p[0])", "fps": "(u_p[1])", "frame": "(u_p[2])", "progress": "(u_p[3])",
        "bass": "(u_p[4])", "mid": "(u_p[5])", "treb": "(u_p[6])", "vol": "(u_p[7])",
        "bass_att": "(u_p[8])", "mid_att": "(u_p[9])", "treb_att": "(u_p[10])", "vol_att": "(u_p[11])",
        "aspect": "(u_c0)", "texsize": "(u_texsize4)", "hue_shader": "(u_p[86])",
        "_c0": "(u_c0)",
        "_c2": "(vec4(u_p[0], u_p[1], u_p[2], u_p[3]))",
        "_c3": "(vec4(u_p[4], u_p[5], u_p[6], u_p[7]))",
        "_c4": "(vec4(u_p[8], u_p[9], u_p[10], u_p[11]))",
        "_qa": "(vec4(u_p[20], u_p[21], u_p[22], u_p[23]))",
        "_qb": "(vec4(u_p[24], u_p[25], u_p[26], u_p[27]))",
        "_qc": "(vec4(u_p[28], u_p[29], u_p[30], u_p[31]))",
        "_qd": "(vec4(u_p[32], u_p[33], u_p[34], u_p[35]))",
        "_qe": "(vec4(u_p[36], u_p[37], u_p[38], u_p[39]))",
        "_qf": "(vec4(u_p[40], u_p[41], u_p[42], u_p[43]))",
        "_qg": "(vec4(u_p[44], u_p[45], u_p[46], u_p[47]))",
        "_qh": "(vec4(u_p[48], u_p[49], u_p[50], u_p[51]))",
        "blur1_min": "(u_p[164])", "blur1_max": "(u_p[165])", "blur2_min": "(u_p[166])", "blur2_max": "(u_p[167])",
        "blur3_min": "(u_p[168])", "blur3_max": "(u_p[169])",
    }
    for qi in range(1, 33):
        h_vars[f"q{qi}"] = f"(u_p[{19+qi}])"
    # Exclude names declared locally or as parameters inside this HLSL snippet so shadowing works
    declared_local = set()
    for mloc in re.finditer(r"\b(?:float|vec2|vec3|vec4|mat2|mat3|int)\s+([^;{}]+);", s):
        for part in mloc.group(1).split(","):
            left = part.split("=")[0].strip()
            left = re.sub(r"\[.*\]", "", left).strip()
            if re.match(r"^[A-Za-z_]\w*$", left):
                declared_local.add(left.lower())
    # Also exclude function parameter names: `type name` inside parens of function headers
    for mfn in re.finditer(r"\b(?:float|vec2|vec3|vec4|mat2|mat3|int)\s+([A-Za-z_]\w*)\s*\(([^)]*)\)\s*\{", s):
        for pseg in mfn.group(2).split(","):
            toks = re.findall(r"[A-Za-z_]\w*", pseg)
            if len(toks) >= 2:
                declared_local.add(toks[-1].lower())
    active_hvars = {k: v for k, v in h_vars.items() if k not in declared_local}
    if active_hvars:
        pat_h = re.compile(r"\b(" + "|".join(re.escape(k) for k in sorted(active_hvars, key=len, reverse=True)) + r")\b")
        # Do not replace inside declarations of our own function signatures (param names like time? already in declared_local)
        s = pat_h.sub(lambda m: active_hvars[m.group(1)], s)
    conv_fn = {"float": "md_f", "vec2": "md_v2", "vec3": "md_v3", "vec4": "md_v4"}
    s = re.sub(r"\blum\s*(\([^)]*\))\s*(?![{;])", r"md_milk_lum\1", s)
    known = {"ret": "vec3", "uv": "vec2", "uv_orig": "vec2"}
    fixed_lines = []
    for ln in s.splitlines():
        # Only process simple single-line statements (skip function headers/control lines ending with '{' or containing 'for')
        st = ln.strip()
        md = re.match(r"^\s*(float|vec2|vec3|vec4)\s+([A-Za-z_]\w*)\s*=\s*(.+);\s*$", ln)
        if md and "(" not in st.split("=")[0] and not st.startswith(("if", "for", "while", "return")):
            typ, nm, rhs = md.group(1), md.group(2), md.group(3).strip()
            known[nm.lower()] = typ
            fn = conv_fn[typ]
            ln = ln[:md.start(3)] + f"{fn}({rhs})" + ln[md.end(3):]
        else:
            ma = re.match(r"^\s*([A-Za-z_]\w*)\s*=\s*(.+);\s*$", ln)
            if ma and not st.startswith(("if", "for", "while", "return")) and "+" not in ma.group(0).split("=")[0]:
                nm = ma.group(1).lower()
                typ = known.get(nm)
                if typ:
                    rhs = ma.group(2).strip()
                    fn = conv_fn[typ]
                    ln = ln[:ma.start(2)] + f"{fn}({rhs})" + ln[ma.end(2):]
        # Scalar .x swizzle unwrap for known float vars (HLSL allows scalar.x)
        for kname, ktyp in known.items():
            if ktyp == "float":
                ln = re.sub(r"\b" + re.escape(kname) + r"\.x\b", kname, ln)
        ln = re.sub(r"(\+\+|--)\s*;\s*\)", r"\1)", ln)
        ln = ln.replace(";;)", ");")
        fixed_lines.append(ln)
    return "\n".join(fixed_lines)


def split_hlsl_prelude_and_body(hlsl_src):
    """MilkDrop custom shader text = [optional helper functions] + `shader_body` { ... }."""
    norm = hlsl_src.replace("`", "\n").replace("\x01", "\n")
    m = re.search(r"\bshader_body\s*\{", norm)
    if not m:
        # No shader_body wrapper: treat whole text as body if short, else prelude+body attempt
        return "", norm.strip()
    prelude = norm[:m.start()]
    # Body from m.end()-1 (the '{') to matching closing brace (last '}') accounting braces
    b0 = m.end() - 1
    depth = 0
    j = b0
    while j < len(norm):
        if norm[j] == "{":
            depth += 1
        elif norm[j] == "}":
            depth -= 1
            if depth == 0:
                break
        j += 1
    body = norm[b0 + 1:j]
    # Discard trailing shader_body closing comment or PS version tags
    return prelude, body


# ---------------------------------------------------------------------------
# Preset -> .frag assembly
# ---------------------------------------------------------------------------

def get_scalar(s, names, default):
    for n in names:
        if n in s:
            return float(s[n])
    return default


def convert_preset_file(src_path, dst_path):
    raw = open(src_path, "r", errors="replace").read()
    milk = parse_milk_container(raw)
    waves, shapes = normalize_sub_codes(milk)
    s = milk["scalars"]

    warp_hlsl_raw = milk["warp_hlsl"]
    comp_hlsl_raw = milk["comp_hlsl"]
    has_warp_hlsl = "shader_body" in warp_hlsl_raw
    has_comp_hlsl = "shader_body" in comp_hlsl_raw

    # Per-pixel EEL translation -> GLSL inside milk_warp
    pp_src = milk["per_pixel"]
    motion_names = MOTION_VARS
    user_slots = {}
    dyn_init_lines = []
    assigned_set = set()
    read_set = set()
    body_lines = []

    # Reserve dynamic user slot allocator starting at DYN_USER_BASE; skip FIXED_SLOTS/READ_SLOT_SLOTS already used (100.. used for wave vars)
    # Shift wave READ slots to fixed high indices 176.. to keep 96..175 clean for user vars (80 slots)
    READ_SLOT_NAMES.update({
        "wave_a": 176, "wave_r": 177, "wave_g": 178, "wave_b": 179,
        "wave_x": 180, "wave_y": 181, "wave_mystery": 182, "wave_mode": 183,
        "ob_size": 184, "ob_r": 185, "ob_g": 186, "ob_b": 187, "ob_a": 188,
        "ib_size": 189, "ib_r": 190, "ib_g": 191, "ib_b": 192, "ib_a": 193,
        "mv_a": 194, "mv_r": 195, "mv_g": 196, "mv_b": 197,
    })

    if pp_src.strip():
        try:
            tree = Parser(pp_src).parse_program()
            em_tmp = PPEmitter({})
            em_tmp.collect_assigned(tree, assigned_set)
            em_tmp.collect_read_vars(tree, read_set)
        except EelError as e:
            return False, f"per_pixel parse error: {e}"

    # User vars referenced in per_pixel (read or assigned) excluding fixed/builtin/PV/motion -> assigned dynamic slots
    dyn_names = sorted(n for n in (assigned_set | read_set)
                       if n not in FIXED_SLOTS and n not in PV_VARS
                       and n not in MOTION_VARS and n not in READ_SLOT_NAMES)
    slot_alloc = DYN_USER_BASE
    for n in dyn_names:
        if slot_alloc >= 176:
            break
        user_slots[n] = slot_alloc
        slot_alloc += 1

    em = PPEmitter(user_slots)
    em.mutable.update(assigned_set | set(MOTION_VARS))
    init_decl_lines = []
    for mn in MOTION_VARS:
        idx = MOTION_VARS.index(mn)
        init_decl_lines.append(f"    float v_{mn} = u_p[{FIXED_SLOTS['pf_' + mn]}];")
    for n in sorted(assigned_set):
        if n in MOTION_VARS or n in PV_VARS:
            continue
        if n in FIXED_SLOTS:
            init_decl_lines.append(f"    float v_{n} = u_p[{FIXED_SLOTS[n]}];")
        elif n in READ_SLOT_NAMES:
            init_decl_lines.append(f"    float v_{n} = u_p[{READ_SLOT_NAMES[n]}];")
        else:
            init_decl_lines.append(f"    float v_{n} = 0.0;")
    # Run per-pixel emission
    _emit_stmt_tree(tree, em, body_lines) if pp_src.strip() else None

    # Build GLSL warp function
    warp_lines = [
        "    vec2 pv_px = uv_top * u_texsize;",
        "    float m_time = u_p[0];",
        "    float decay = u_p[72];",
        "    float gamma = u_p[73];",
        "    float ax = u_aspect.x, ay = u_aspect.y;",
        "    float mx = (uv_top.x - 0.5) * 2.0;",
        "    float my = -(uv_top.y - 0.5) * 2.0;",
        "    float pv_rad = sqrt(mx * mx * ax * ax + my * my * ay * ay);",
        "    float pv_ang = (mx * mx + my * my < 1e-14) ? 0.0 : atan(my * ay, mx * ax);",
        "    float pv_x = mx * 0.5 * ax + 0.5;",
        "    float pv_y = my * -0.5 * ay + 0.5;",
        "    float zoom = u_p[60], zoomexp = u_p[61], rot = u_p[62], warp = u_p[63], cx = u_p[64], cy = u_p[65], dx = u_p[66], dy = u_p[67], sx = u_p[68], sy = u_p[69];",
    ]
    if body_lines or init_decl_lines:
        # Use separate local block scope so v_* do not shadow float zoom etc.
        warp_lines.append("    {")
        warp_lines.extend("    " + l.strip() for l in init_decl_lines)
        warp_lines.extend("    " + l for l in body_lines)
        warp_lines.extend([
            "        zoom = v_zoom; zoomexp = v_zoomexp; rot = v_rot; warp = v_warp; cx = v_cx; cy = v_cy; dx = v_dx; dy = v_dy; sx = v_sx; sy = v_sy;",
            "    }",
        ])
    warp_lines.extend([
        "    float fWarpTime = m_time * u_p[84];",
        "    float fWarpScaleInv = 1.0 / max(u_p[85], 1e-5);",
        "    vec4 wf = vec4(11.68 + 4.0 * cos(fWarpTime * 1.413 + 10.0),",
        "                    8.77 + 3.0 * cos(fWarpTime * 1.113 + 7.0),",
        "                   10.54 + 3.0 * cos(fWarpTime * 1.233 + 3.0),",
        "                   11.49 + 4.0 * cos(fWarpTime * 0.933 + 5.0));",
        "    float fZoom2 = md_pow(max(zoom, 1e-5), md_pow(max(zoomexp, 1e-5), pv_rad * 2.0 - 1.0));",
        "    float fZoom2Inv = 1.0 / max(fZoom2, 1e-8);",
        "    float u = mx * ax * 0.5 * fZoom2Inv + 0.5;",
        "    float v = -my * ay * 0.5 * fZoom2Inv + 0.5;",
        "    u = (u - cx) / (abs(sx) > 1e-6 ? sx : 1.0) + cx;",
        "    v = (v - cy) / (abs(sy) > 1e-6 ? sy : 1.0) + cy;",
        "    u += warp * 0.0035 * sin(fWarpTime * 0.333 + fWarpScaleInv * (mx * wf.x - my * wf.w));",
        "    v += warp * 0.0035 * cos(fWarpTime * 0.375 - fWarpScaleInv * (mx * wf.z + my * wf.y));",
        "    u += warp * 0.0035 * cos(fWarpTime * 0.753 - fWarpScaleInv * (mx * wf.y - my * wf.z));",
        "    v += warp * 0.0035 * sin(fWarpTime * 0.825 + fWarpScaleInv * (mx * wf.x + my * wf.w));",
        "    float u2 = u - cx, v2 = v - cy;",
        "    float cr = cos(rot), sr = sin(rot);",
        "    u = u2 * cr - v2 * sr + cx;",
        "    v = u2 * sr + v2 * cr + cy;",
        "    u -= dx;",
        "    v -= dy;",
        "    u = (u - 0.5) * (1.0 / ax) + 0.5;",
        "    v = (v - 0.5) * (1.0 / ay) + 0.5;",
        "    vec3 col = md_sample_warp_prev(u, v, u_p[83]);",
        "    col *= decay;",
    ])

    # Last two lines of warp_lines compute col from (u, v) and multiply decay; strip them into milk_mesh_uv.
    mesh_uv_lines = list(warp_lines)
    while mesh_uv_lines and ("md_sample_warp_prev" in mesh_uv_lines[-1] or mesh_uv_lines[-1].strip().startswith("col *=") or mesh_uv_lines[-1].strip().startswith("col =")):
        mesh_uv_lines.pop()
    hlsl_prelude_w = ""
    if has_warp_hlsl:
        import sys as _sys
        if str(__file__.rsplit("/", 1)[0]) not in _sys.path:
            _sys.path.insert(0, str(__file__.rsplit("/", 1)[0]))
        from hlsl_expr import translate_hlsl_snippet
        hlsl_prelude_w, body_w_g = translate_hlsl_snippet(warp_hlsl_raw)
        body_w_g_local = re.sub(r"(?<![\w.])u_p\[", "u_m[", body_w_g)
        # Wrap custom warp body into milk_warp_custom replacing default warp
        warp_custom_fn = f"""
vec3 milk_warp_custom(vec2 uv_warped, vec2 uv_orig_top) {{
    vec2 uv = uv_warped;
    vec2 uv_orig = uv_orig_top;
    float ax_c = u_p[16]; float ay_c = u_p[17];
    float dx_c = (uv_orig_top.x - 0.5) * 2.0;
    float my_c = (0.5 - uv_orig_top.y) * 2.0;
    float rad = sqrt(dx_c * dx_c * ax_c * ax_c + my_c * my_c * ay_c * ay_c);
    float ang = (abs(dx_c) + abs(my_c) < 1e-7) ? 0.0 : atan(my_c * ay_c, dx_c * ax_c);
    float u_m[176];
    for (int mi = 0; mi < 176; mi++) u_m[mi] = u_p[mi];
    vec3 hue_c = 0.5 + 0.5 * cos(vec3((uv_orig_top.x - 0.5) * 2.5, (uv_orig_top.y - 0.5) * 2.5, 0.0) + vec3(0.0, 2.094, 4.189) + u_p[0] * 0.4);
    vec3 ret = vec3(0.0);
{body_w_g_local}
    return ret;
}}
"""
    else:
        warp_custom_fn = ""

    comp_lines = [
        "    float gamma = u_p[73];",
        "    float echo_alpha = u_p[75];",
        "    float echo_zoom = max(u_p[74], 1e-4);",
        "    vec2 uv_echo = (uv_top - 0.5) * (1.0 / echo_zoom) * vec2(u_p[76], u_p[77]) + 0.5;",
        "    vec3 col = (echo_alpha > 0.001) ? mix(md_tex(0, uv_top).xyz, md_tex(0, uv_echo).xyz, echo_alpha) : md_tex(0, uv_top).xyz;",
        "    col *= gamma;",
        "    vec3 hue_c = 0.5 + 0.5 * cos(vec3((uv_top.x - 0.5) * 2.5, (uv_top.y - 0.5) * 2.5, 0.0) + vec3(0.0, 2.094, 4.189) + u_p[0] * 0.4);",
        "    float hue_amt = u_p[87];",
        "    if (hue_amt > 0.001) col *= mix(vec3(1.0), hue_c, clamp(hue_amt, 0.0, 1.0));",
        "    if (u_p[78] > 0.5) col = sqrt(max(col, 0.0));",
        "    if (u_p[79] > 0.5) col = col * col;",
        "    if (u_p[80] > 0.5) col = col * (1.0 - col) * 4.0;",
        "    if (u_p[81] > 0.5) col = vec3(1.0) - col;",
        "    if (u_p[82] > 0.5) { float cdx = (uv_top.x - 0.5) * 2.0 * u_aspect.x; float cdy = (uv_top.y - 0.5) * 2.0 * u_aspect.y; float crd = sqrt(cdx*cdx + cdy*cdy); col *= (1.0 - 0.09375 * max(0.0, 1.0 - crd / 0.10)); }",
        "    return clamp(col, 0.0, 1.0);",
    ]

    comp_custom_fn = ""
    hlsl_prelude_c = ""
    if has_comp_hlsl:
        import sys as _sys
        if str(__file__.rsplit("/", 1)[0]) not in _sys.path:
            _sys.path.insert(0, str(__file__.rsplit("/", 1)[0]))
        from hlsl_expr import translate_hlsl_snippet
        hlsl_prelude_c, body_c_g = translate_hlsl_snippet(comp_hlsl_raw)
        body_c_g_local = re.sub(r"(?<![\w.])u_p\[", "u_m[", body_c_g)
        comp_custom_fn = f"""
vec3 milk_comp_custom(vec2 uv_top) {{
    vec2 uv = uv_top;
    vec2 uv_orig = uv_top;
    float ax_c = u_p[16]; float ay_c = u_p[17];
    float dx_c = (uv_top.x - 0.5) * 2.0;
    float my_c = (0.5 - uv_top.y) * 2.0;
    float rad = sqrt(dx_c * dx_c * ax_c * ax_c + my_c * my_c * ay_c * ay_c);
    float ang = (abs(dx_c) + abs(my_c) < 1e-7) ? 0.0 : atan(my_c * ay_c, dx_c * ax_c);
    float u_m[176];
    for (int mi = 0; mi < 176; mi++) u_m[mi] = u_p[mi];
    vec3 hue_c = 0.5 + 0.5 * cos(vec3((uv_top.x - 0.5) * 2.5, (uv_top.y - 0.5) * 2.5, 0.0) + vec3(0.0, 2.094, 4.189) + u_p[0] * 0.4);
    vec3 ret = vec3(0.0);
{body_c_g_local}
    return clamp(ret, 0.0, 4.0);
}}
"""

    # Build metadata JSON (for host CPU per-frame EEL interpreter and pass parameters)
    meta = {
        "source": os.path.basename(src_path),
        "title": "",
        "has_warp_hlsl": has_warp_hlsl,
        "has_comp_hlsl": has_comp_hlsl,
        "init_eel": milk["init"],
        "per_frame_eel": milk["per_frame"],
        "per_pixel_eel": pp_src,
        "user_slots": user_slots,
        "motion_vars": MOTION_VARS,
        "fixed_slots": FIXED_SLOTS,
        "default_motion": {m: get_scalar(s, [m], {"zoom": 1.0, "zoomexp": 1.0, "rot": 0.0, "warp": 0.01,
                                                    "cx": 0.5, "cy": 0.5, "dx": 0.0, "dy": 0.0, "sx": 1.0, "sy": 1.0}[m]) for m in MOTION_VARS},
        "scalars": s,
        "waves": waves,
        "shapes": shapes,
        "flags": {
            "wrap": get_scalar(s, ["btexwrap"], 1.0),
            "brighten": get_scalar(s, ["bbrighten"], 0.0),
            "darken": get_scalar(s, ["bdarken"], 0.0),
            "solarize": get_scalar(s, ["bsolarize"], 0.0),
            "invert": get_scalar(s, ["binvert"], 0.0),
            "darken_center": get_scalar(s, ["bdarkencenter"], 0.0),
            "wave_mode": get_scalar(s, ["nwavemode"], 0.0),
            "wave_dots": get_scalar(s, ["bwavedots"], 0.0),
            "wave_thick": get_scalar(s, ["bwavethick"], 0.0),
            "wave_additive": get_scalar(s, ["badditivewaves"], 0.0),
            "wave_brighten": get_scalar(s, ["bmaximizewavecolor"], 1.0),
            "wave_alpha": get_scalar(s, ["fwavealpha"], 0.8),
            "wave_scale": get_scalar(s, ["fwavescale"], 1.0),
            "wave_r": get_scalar(s, ["wave_r"], 1.0),
            "wave_g": get_scalar(s, ["wave_g"], 1.0),
            "wave_b": get_scalar(s, ["wave_b"], 1.0),
            "wave_x": get_scalar(s, ["wave_x"], 0.5),
            "wave_y": get_scalar(s, ["wave_y"], 0.5),
        },
        "decay_default": get_scalar(s, ["fdecay", "decay"], 0.96),
        "gamma_default": get_scalar(s, ["fgammaadj", "gamma"], 1.0),
        "echo": [get_scalar(s, ["fvideostretch", "fvideoechozoom"], 1.0),
                 get_scalar(s, ["fvideostretch", "fvideoechoalpha"], 0.0),
                 int(get_scalar(s, ["nvideoechoorientation"], 0.0))],
        "warp_speed": get_scalar(s, ["fwarpanimspeed"], 1.0),
        "warp_scale": get_scalar(s, ["fwarpaperture", "fwarpScale", "fwarpscale"], 1.0),
    }
    # Fix echo keys lowercase lookup
    meta["echo"] = [get_scalar(s, ["fvideoechozoom"], 1.0), get_scalar(s, ["fvideoechoalpha"], 0.0), int(get_scalar(s, ["nvideoechoorientation"], 0.0))]
    meta["warp_scale"] = get_scalar(s, ["fwarpscale"], 1.0)
    title = ""
    for line in raw.splitlines():
        if line.lower().startswith("name=") or line.lower().startswith("presetname="):
            title = line.split("=", 1)[1].strip().replace("`", " ")
            break
    meta["title"] = title or os.path.splitext(os.path.basename(src_path))[0]

    glsl = f"""/* @milk-meta
{json.dumps(meta, separators=(',', ':'))}
*/
// Converted from {os.path.basename(src_path)} by MacAMP milk_to_frag.
// Original preset: {meta['title']}
// Shadertoy inputs: iChannel0 = previous frame, iResolution = output size, iTime = seconds.

uniform float u_p[200];
uniform vec2 u_aspect;
uniform vec2 u_texsize;
uniform vec2 u_seed;

// MilkDrop include.fx equivalent uniforms/macros for custom shader bodies and helper functions:
uniform vec4 u_c0;
uniform vec4 u_texsize4;
uniform vec4 rand_frame;
uniform vec4 rand_preset;
uniform vec4 texsize_noise_lq;
uniform vec4 texsize_noise_lq_lite;
uniform vec4 texsize_noise_mq;
uniform vec4 texsize_noise_hq;
uniform vec4 roam_cos;
uniform vec4 roam_sin;
uniform vec4 slow_roam_cos;
uniform vec4 slow_roam_sin;
#ifndef M_PI
#define M_PI 3.14159265359
#endif
#ifndef M_PI_2
#define M_PI_2 6.28318530718
#endif
#ifndef M_INV_PI_2
#define M_INV_PI_2 0.159154943091895
#endif
#define mul(a, b) ((a) * (b))
#define MyGet(uv_expr) (md_tex(0, (uv_expr)))
mat2 md_hlsl_mat2(float a, float b, float c, float d) {{ return mat2(vec2(a, c), vec2(b, d)); }}
float md_milk_length(float x) {{ return abs(x); }}
float md_milk_length(vec2 x) {{ return length(x); }}
float md_milk_length(vec3 x) {{ return length(x); }}
float md_milk_length(vec4 x) {{ return length(x); }}
float md_normalize(float x) {{ return (x > 0.0) ? 1.0 : ((x < 0.0) ? -1.0 : 0.0); }}
vec2 md_normalize(vec2 x) {{ float l = length(x); return l > 1e-8 ? x / l : vec2(0.0); }}
vec3 md_normalize(vec3 x) {{ float l = length(x); return l > 1e-8 ? x / l : vec3(0.0); }}
vec4 md_normalize(vec4 x) {{ float l = length(x); return l > 1e-8 ? x / l : vec4(0.0); }}
#define mul(a, b) ((a) * (b))
#define md_sat2(x) clamp(x, 0.0, 1.0)
float md_sat(float x) {{ return clamp(x, 0.0, 1.0); }}
vec2 md_sat(vec2 x) {{ return clamp(x, vec2(0.0), vec2(1.0)); }}
vec3 md_sat(vec3 x) {{ return clamp(x, vec3(0.0), vec3(1.0)); }}
vec4 md_sat(vec4 x) {{ return clamp(x, vec4(0.0), vec4(1.0)); }}
float md_milk_lum(vec3 x) {{ return dot(x, vec3(0.32, 0.49, 0.29)); }}
float md_milk_lum(vec4 x) {{ return dot(x.xyz, vec3(0.32, 0.49, 0.29)); }}
float md_lerp(float a, float b, float t) {{ return a + (b - a) * t; }}
vec2 md_lerp(vec2 a, vec2 b, float t) {{ return a + (b - a) * t; }}
vec3 md_lerp(vec3 a, vec3 b, float t) {{ return a + (b - a) * t; }}
vec4 md_lerp(vec4 a, vec4 b, float t) {{ return a + (b - a) * t; }}
vec2 md_lerp(float a, vec2 b, float t) {{ return mix(vec2(a), b, t); }}
vec3 md_lerp(float a, vec3 b, float t) {{ return mix(vec3(a), b, t); }}
vec4 md_lerp(float a, vec4 b, float t) {{ return mix(vec4(a), b, t); }}
vec2 md_lerp(vec2 a, vec2 b, vec2 t) {{ return mix(a, b, t); }}
vec3 md_lerp(vec3 a, vec3 b, vec3 t) {{ return mix(a, b, t); }}
vec4 md_lerp(vec4 a, vec4 b, vec4 t) {{ return mix(a, b, t); }}
vec3 md_lerp(vec3 a, vec4 b, float t) {{ return a + (b.xyz - a) * t; }}
vec4 md_lerp(vec4 a, vec3 b, float t) {{ return a + (vec4(b, a.w) - a) * t; }}
vec2 md_lerp(vec2 a, vec3 b, float t) {{ return a + (b.xy - a) * t; }}
vec3 md_lerp(vec3 a, vec2 b, float t) {{ return a + (vec3(b, 0.0) - a) * t; }}
vec4 md_lerp(vec4 a, vec2 b, float t) {{ return a + (vec4(b, 0.0, 1.0) - a) * t; }}
vec2 md_lerp(vec2 a, vec4 b, float t) {{ return a + (b.xy - a) * t; }}
vec2 md_lerp(vec2 a, float b, float t) {{ return mix(a, vec2(b), t); }}
vec3 md_lerp(vec3 a, float b, float t) {{ return mix(a, vec3(b), t); }}
vec4 md_lerp(vec4 a, float b, float t) {{ return mix(a, vec4(b), t); }}
float md_f(float x) {{ return x; }}
float md_f(vec2 x) {{ return x.x; }}
float md_f(vec3 x) {{ return x.x; }}
float md_f(vec4 x) {{ return x.x; }}
float md_f(int x) {{ return float(x); }}
vec2 md_v2(float x) {{ return vec2(x, x); }}
vec2 md_v2(vec2 x) {{ return x; }}
vec2 md_v2(vec3 x) {{ return x.xy; }}
vec2 md_v2(vec4 x) {{ return x.xy; }}
vec3 md_v3(float x) {{ return vec3(x, x, x); }}
vec3 md_v3(vec2 x) {{ return vec3(x, 0.0); }}
vec3 md_v3(vec3 x) {{ return x; }}
vec3 md_v3(vec4 x) {{ return x.xyz; }}
vec4 md_v4(float x) {{ return vec4(x, x, x, x); }}
vec4 md_v4(vec2 x) {{ return vec4(x, 0.0, 1.0); }}
vec4 md_v4(vec3 x) {{ return vec4(x, 1.0); }}
vec4 md_v4(vec4 x) {{ return x; }}

{GLSL_HELPERS}

// Texture binding entry points (host maps integer IDs to Metal/GL textures):
// 0 = previous feedback frame, 1 = audio texture, 2..4 = blur1..3, 5..7 = noise, 16+ = image textures.
vec3 md_tex(int id, vec2 uv);
vec4 md_tex4(int id, vec2 uv);
vec3 md_getblur(int id, vec2 uv);
vec3 md_tex3d(int id, vec3 uvw);
vec4 md_tex3d4(int id, vec3 uvw);

#ifndef MD_PASS_COMP
{hlsl_prelude_w}
#endif
#ifndef MD_PASS_WARP
{hlsl_prelude_c}
#endif

#ifndef MD_PASS_COMP
vec2 milk_mesh_uv(vec2 uv_top) {{
{chr(10).join(mesh_uv_lines)}
    return vec2(u, v);
}}
vec3 milk_warp_fixed(vec2 uv_top) {{
    vec2 wuv = milk_mesh_uv(uv_top);
    vec3 col = md_sample_warp_prev(wuv.x, wuv.y, u_p[83]);
    col *= u_p[72];
    return col;
}}

{warp_custom_fn}
vec3 milk_warp(vec2 uv_top) {{
{"    return milk_warp_custom(milk_mesh_uv(uv_top), uv_top);" if has_warp_hlsl else "    return milk_warp_fixed(uv_top);"}
}}
#endif

#ifndef MD_PASS_WARP
vec3 milk_comp_default(vec2 uv_top) {{
{chr(10).join(comp_lines)}
}}

{comp_custom_fn}
vec3 milk_comp(vec2 uv_top) {{
{"    return milk_comp_custom(uv_top);" if has_comp_hlsl else "    return milk_comp_default(uv_top);"}
}}

#endif

void mainImage(out vec4 fragColor, in vec2 fragCoord) {{
    vec2 uv_top = vec2(fragCoord.x / iResolution.x, 1.0 - fragCoord.y / iResolution.y);
#ifdef MD_PASS_WARP
    fragColor = vec4(milk_warp(uv_top), 1.0);
#elif defined(MD_PASS_COMP)
    fragColor = vec4(milk_comp(uv_top), 1.0);
#else
    vec3 w = milk_warp(uv_top);
    fragColor = vec4(milk_comp(uv_top), 1.0);
#endif
}}
"""
    os.makedirs(os.path.dirname(dst_path), exist_ok=True)
    with open(dst_path, "w") as f:
        f.write(glsl)
    return True, "ok"


def _emit_stmt_tree(node, em, out):
    # Statement context: loops become native GLSL loops (no side-effect hoisting issues)
    if node[0] == "seq":
        _emit_stmt_tree(node[1], em, out)
        _emit_stmt_tree(node[2], em, out)
        return
    if node[0] == "call" and node[1] == "loop":
        pre = []
        n = em.emit_val(node[2][0], pre) if node[2] else "1.0"
        out.extend(pre)
        iv = em.fresh()
        inner = []
        for a in node[2][1:]:
            _emit_stmt_tree(a, em, inner)
        out.append(f"for (float {iv} = 0.0; {iv} < min(floor({n}), 5000.0); {iv} += 1.0) {{")
        out.extend("    " + l for l in inner)
        out.append("}")
        return
    if node[0] == "call" and node[1] == "while":
        pre = []
        cond = em.emit_val(node[2][0], pre) if node[2] else "0.0"
        inner = []
        for a in node[2][1:]:
            _emit_stmt_tree(a, em, inner)
        g = em.fresh()
        out.append(f"for (int {g} = 0; {g} < 5000; {g}++) {{")
        out.append(f"    if (abs({cond}) <= 0.00001) break;")
        out.extend("    " + l for l in inner)
        out.append("}")
        return
    em.emit_stmt(node, out)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("usage: milk_to_frag.py <input.milk|dir> <output_dir>")
        sys.exit(2)
    src, out = sys.argv[1], sys.argv[2]
    paths = []
    if os.path.isdir(src):
        for dp, _, fn in os.walk(src):
            for f in sorted(fn):
                if f.lower().endswith(".milk"):
                    paths.append(os.path.join(dp, f))
    else:
        paths = [src]
    ok = 0
    fails = []
    for p in paths:
        name = os.path.splitext(os.path.basename(p))[0] + ".frag"
        dst = os.path.join(out, name)
        good, msg = convert_preset_file(p, dst)
        if good:
            ok += 1
        else:
            fails.append((os.path.basename(p), msg))
    print(f"Converted {ok}/{len(paths)} presets into {out}")
    if fails:
        print(f"Failures ({len(fails)}): {fails[:15]}")
