#!/usr/bin/env python3
"""Type-aware HLSL -> GLSL translator for MilkDrop `warp_1` / `comp_1` shader blocks.

Parses HLSL snippets (prelude helper functions + `shader_body { ... }`) into an AST,
tracks variable/parameter return types, and emits GLSL with explicit vector/scalar
coercions so HLSL's implicit truncation/promotion rules never hit GLSL type errors.
"""
import re

# Types: 'f' (float), 'f2', 'f3', 'f4', 'm2' (mat2), 'm3' (mat3), 'i' (int), 'b' (bool), 'sampler', None

GLSL_TYPE = {
    "float": "float", "float1": "float", "half": "float",
    "float2": "vec2", "half2": "vec2",
    "float3": "vec3", "half3": "vec3",
    "float4": "vec4", "half4": "vec4",
    "float2x2": "mat2", "float3x3": "mat3", "float4x4": "mat4",
    "float2x3": "mat3x2", "float3x2": "mat2x3", "float2x4": "mat4x2", "float4x2": "mat2x4", "float3x4": "mat4x3", "float4x3": "mat3x4",
    "int": "int", "uint": "int", "dword": "int",
    "bool": "bool", "void": "void", "sampler2D": "int", "sampler": "int",
}

TYPE_OF_HLSL = {
    "float": "f", "float1": "f", "half": "f",
    "float2": "f2", "half2": "f2",
    "float3": "f3", "half3": "f3",
    "float4": "f4", "half4": "f4",
    "float2x2": "m2", "float3x3": "m3", "float4x4": "m4",
    "float2x3": "m2x3", "float3x2": "m3x2", "float2x4": "m2x4", "float4x2": "m4x2", "float3x4": "m3x4", "float4x3": "m4x3",
    "int": "i", "uint": "i", "dword": "i", "bool": "b",
}

# Matrix tags encode HLSL dims as R rows x C cols: m2/m3/m4 square, mRxC rectangular.
MAT_DIMS = {"m2": (2, 2), "m3": (3, 3), "m4": (4, 4), "m2x3": (2, 3), "m3x2": (3, 2), "m2x4": (2, 4), "m4x2": (4, 2), "m3x4": (3, 4), "m4x3": (4, 3)}
TAG_FOR_RC = {rc: tag for tag, rc in MAT_DIMS.items()}

def mat_glsl_ctor(ttag):
    R, C = MAT_DIMS[ttag]
    return f"mat{R}" if R == C else f"mat{C}x{R}"

def fvec_tag(n):
    return "f" if n == 1 else f"f{n}"

def fvec_type(n):
    return "float" if n == 1 else f"vec{n}"


SAMP_IDS = {
    "sampler_main": 0, "sampler_fw_main": 0, "sampler_FW_main": 0,
    "sampler_fc_main": 12, "sampler_FC_main": 12,
    "sampler_pw_main": 13, "sampler_PW_main": 13,
    "sampler_pc_main": 14, "sampler_PC_main": 14,
    "sampler_blur1": 2, "sampler_blur2": 3, "sampler_blur3": 4,
    "sampler_noise_lq": 5, "sampler_noise_lq_lite": 5, "sampler_noise_mq": 6, "sampler_noise_hq": 7,
    "sampler_noisevol_lq": 6, "sampler_noisevol_hq": 7,
    "sampler_rand00": 16, "sampler_rand00_smalltiled": 16, "sampler_rand01": 21,
    "sampler_grad3": 20, "sampler_pic": 18, "sampler_pw_noise_lq": 5,
}
_IMG_NAMES = [
    "image415", "cells", "clouds", "clouds2", "facade01", "heart", "kaite", "lichen",
    "manyfish", "onefish", "paper", "prayerwheel", "ruin", "seaweed", "sky",
    "smalltiled_colors3", "smalltiled_electric_nebula", "smalltiled_ensign_meat",
    "smalltiled_lizard_scales", "sunrise", "wrenches", "rose", "web", "worms", "shub1",
]
for _i, _nm in enumerate(_IMG_NAMES):
    for _p in ("sampler_", "sampler_fc_", "sampler_fw_", "sampler_pw_", "sampler_pc_"):
        SAMP_IDS.setdefault(_p + _nm, 16 + _i)

BUILTIN_ENV = {
    "time": ("f", "(u_p[0])"), "fps": ("f", "(u_p[1])"), "frame": ("f", "(u_p[2])"), "progress": ("f", "(u_p[3])"),
    "bass": ("f", "(u_p[4])"), "mid": ("f", "(u_p[5])"), "treb": ("f", "(u_p[6])"), "vol": ("f", "(u_p[7])"),
    "bass_att": ("f", "(u_p[8])"), "mid_att": ("f", "(u_p[9])"), "treb_att": ("f", "(u_p[10])"), "vol_att": ("f", "(u_p[11])"),
    "aspect": ("f4", "u_c0"), "texsize": ("f4", "u_texsize4"), "hue_shader": ("f3", "hue_c"),
    "rand_frame": ("f4", "rand_frame"), "rand_preset": ("f4", "rand_preset"),
    "texsize_noise_lq": ("f4", "texsize_noise_lq"), "texsize_noise_lq_lite": ("f4", "texsize_noise_lq_lite"),
    "texsize_noise_mq": ("f4", "texsize_noise_mq"), "texsize_noise_hq": ("f4", "texsize_noise_hq"),
    "roam_cos": ("f4", "roam_cos"), "roam_sin": ("f4", "roam_sin"),
    "slow_roam_cos": ("f4", "slow_roam_cos"), "slow_roam_sin": ("f4", "slow_roam_sin"),
    "_c0": ("f4", "u_c0"),
    "_c2": ("f4", "(vec4(u_p[0], u_p[1], u_p[2], u_p[3]))"),
    "_c3": ("f4", "(vec4(u_p[4], u_p[5], u_p[6], u_p[7]))"),
    "_c4": ("f4", "(vec4(u_p[8], u_p[9], u_p[10], u_p[11]))"),
    "_c5": ("f4", "vec4(1.0, 0.0, 1.0, 0.0)"),
    "_c6": ("f4", "vec4(1.0, 0.0, 1.0, 0.0)"),
    "_c7": ("f4", "u_texsize4"),
    "_c8": ("f4", "roam_cos"), "_c9": ("f4", "roam_sin"), "_c10": ("f4", "slow_roam_cos"), "_c11": ("f4", "slow_roam_sin"),
    "mip_x": ("f", "u_texsize4.z"), "mip_y": ("f", "u_texsize4.w"), "mip_xy": ("f2", "u_texsize4.zw"), "mip_avg": ("f", "u_texsize4.z"),
    "blur1_min": ("f", "(u_p[164])"), "blur1_max": ("f", "(u_p[165])"), "blur2_min": ("f", "(u_p[166])"), "blur2_max": ("f", "(u_p[167])"),
    "blur3_min": ("f", "(u_p[168])"), "blur3_max": ("f", "(u_p[169])"),
    "M_PI": ("f", "M_PI"), "M_PI_2": ("f", "M_PI_2"), "M_INV_PI_2": ("f", "M_INV_PI_2"),
}
for _i in range(1, 33):
    BUILTIN_ENV[f"q{_i}"] = ("f", f"(u_p[{19+_i}])")
BUILTIN_ENV["_qa"] = ("f4", "vec4(u_p[20],u_p[21],u_p[22],u_p[23])")
BUILTIN_ENV["_qb"] = ("f4", "vec4(u_p[24],u_p[25],u_p[26],u_p[27])")
BUILTIN_ENV["_qc"] = ("f4", "vec4(u_p[28],u_p[29],u_p[30],u_p[31])")
BUILTIN_ENV["_qd"] = ("f4", "vec4(u_p[32],u_p[33],u_p[34],u_p[35])")
BUILTIN_ENV["_qe"] = ("f4", "vec4(u_p[36],u_p[37],u_p[38],u_p[39])")
BUILTIN_ENV["_qf"] = ("f4", "vec4(u_p[40],u_p[41],u_p[42],u_p[43])")
BUILTIN_ENV["_qg"] = ("f4", "vec4(u_p[44],u_p[45],u_p[46],u_p[47])")
BUILTIN_ENV["_qh"] = ("f4", "vec4(u_p[48],u_p[49],u_p[50],u_p[51])")


# ---------------- Lexer ----------------

TOK_RE = re.compile(r"""
    (?P<ws>\s+) |
    (?P<num>(?:\d+\.\d*|\.\d+|\d+)(?:[eE][+-]?\d+)?(?:[fFlL])?) |
    (?P<id>[A-Za-z_]\w*) |
    (?P<op>\+\+|--|\+=|-=|\*=|/=|%=|==|!=|<=|>=|&&|\|\||<<|>>|[+\-*/%=<>!~&|^?:.,;{}\[\]()])
""", re.X)


def tokenize(src):
    # Strip preprocessor directives and // comments
    lines = []
    for l in src.replace("`", "\n").splitlines():
        if l.lstrip().startswith("#"):
            continue
        lines.append(re.sub(r"//.*$", "", l))
    s = "\n".join(lines)
    out = []
    pos = 0
    n = len(s)
    while pos < n:
        m = TOK_RE.match(s, pos)
        if not m:
            pos += 1
            continue
        pos = m.end()
        kind = m.lastgroup
        if kind == "ws":
            continue
        val = m.group(kind)
        if kind == "num":
            val = re.sub(r"[fFlL]$", "", val)
        out.append((kind, val))
    out.append(("end", ""))
    return out


# ---------------- AST Nodes (tuples) ----------------
# ('num', val_str), ('id', name), ('call', name, [args]), ('member', obj, field),
# ('index', obj, idx), ('bin', op, l, r), ('unary', op, expr), ('post', op, expr),
# ('assign', op, l, r), ('tern', c, t, f), ('init_list', [items])


class HParser:
    def __init__(self, toks):
        self.t = toks
        self.i = 0

    def peek(self, off=0):
        return self.t[min(self.i + off, len(self.t) - 1)]

    def next(self):
        x = self.t[self.i]
        if self.i < len(self.t) - 1:
            self.i += 1
        return x

    def accept(self, val):
        if self.peek()[1] == val:
            self.next()
            return True
        return False

    def expect(self, val):
        if not self.accept(val):
            raise SyntaxError(f"HLSL expected {val!r}, got {self.peek()}")

    def skip_balanced(self, open_c, close_c):
        d = 0
        while self.peek()[0] != "end":
            v = self.next()[1]
            if v == open_c: d += 1
            elif v == close_c:
                d -= 1
                if d == 0: return

    def parse_program(self):
        """Parse prelude items (functions, global declarations, sampler/texture decls, #define)."""
        items = []
        while self.peek()[0] != "end":
            if self.peek()[1] == ";":
                self.next()
                continue
            if self.peek()[1] == "{":
                self.skip_balanced("{", "}")
                continue
            it = self.parse_toplevel()
            if it is not None:
                items.append(it)
        return items

    def is_type_tok(self, tok):
        return tok[0] == "id" and (tok[1] in TYPE_OF_HLSL or tok[1] in GLSL_TYPE or tok[1] in ("const", "static", "uniform", "extern", "volatile", "in", "out", "inout", "linear", "point", "precise", "nointerpolation", "sampler", "sampler2D", "texture", "Texture2D"))

    def parse_toplevel(self):
        # Skip qualifiers
        while self.peek()[1] in ("const", "static", "uniform", "extern", "volatile", "precise"):
            self.next()
        typ = self.next()
        if typ[1] in ("sampler", "sampler2D", "texture", "Texture2D", "sampler3D"):
            # Skip declaration up to ; (including sampler_state { ... } blocks)
            while self.peek()[0] != "end" and self.peek()[1] != ";":
                if self.peek()[1] == "{": self.skip_balanced("{", "}")
                else: self.next()
            self.accept(";")
            return None
        if typ[1] not in TYPE_OF_HLSL:
            # Unknown declaration/struct keyword -> skip to ';' or block
            while self.peek()[0] != "end" and self.peek()[1] not in (";", "{"):
                self.next()
            if self.peek()[1] == "{":
                self.skip_balanced("{", "}")
            self.accept(";")
            return None
        # Parse declarators: name, optional '(' params ')' -> function, or variable list
        decls = []
        while True:
            nm = self.next()
            if nm[0] != "id":
                # Anonymous struct or weird token -> skip to ;
                while self.peek()[0] != "end" and self.peek()[1] not in (";", "}"):
                    self.next()
                self.accept(";")
                return None
            name = nm[1]
            # Optional array dimensions: skip
            while self.peek()[1] == "[":
                self.skip_balanced("[", "]")
            if self.peek()[1] == "(":
                self.next()
                params = []
                while self.peek()[1] != ")" and self.peek()[0] != "end":
                    # Qualifiers
                    while self.peek()[1] in ("in", "out", "inout", "const", "uniform", "linear", "point", "precise"):
                        self.next()
                    pt = self.next()[1]
                    if self.peek()[1] == ":":
                        # HLSL semantic annotation `: TEXCOORD0` -> skip to next , or )
                        while self.peek()[1] not in (",", ")") and self.peek()[0] != "end":
                            self.next()
                    pname = self.next()
                    if pname[0] == "id":
                        params.append((pt, pname[1]))
                    while self.peek()[1] not in (",", ")") and self.peek()[0] != "end":
                        self.next()
                    if self.peek()[1] == ",":
                        self.next()
                self.expect(")")
                # Optional semantic on return or colon
                while self.peek()[1] not in ("{", ";", ":") and self.peek()[0] != "end":
                    self.next()
                if self.peek()[1] == ":":
                    while self.peek()[1] not in ("{", ";") and self.peek()[0] != "end":
                        self.next()
                if self.peek()[1] == "{":
                    body = self.parse_block()
                    return ("func", typ[1], name, params, body)
                self.accept(";")
                return None
            else:
                # Variable declarator
                arr = False
                while self.peek()[1] == "[":
                    arr = True
                    self.skip_balanced("[", "]")
                init = None
                if self.accept("="):
                    init = self.parse_expr(0)
                decls.append((typ[1], name, arr, init))
                if self.accept(","):
                    continue
                self.accept(";")
                return ("gdecl", decls)

    def parse_block(self):
        self.expect("{")
        stmts = []
        while self.peek()[1] != "}" and self.peek()[0] != "end":
            st = self.parse_stmt()
            if st is not None:
                stmts.append(st)
        self.expect("}")
        return ("block", stmts)

    def parse_stmt(self):
        k, v = self.peek()
        if v == ";":
            self.next()
            return ("block", [])
        if v == "{":
            return self.parse_block()
        if v == "if":
            self.next()
            self.expect("(")
            cond = self.parse_expr(0)
            self.expect(")")
            thn = self.parse_stmt()
            els = None
            if self.peek()[1] == "else":
                self.next()
                els = self.parse_stmt()
            return ("if", cond, thn, els)
        if v == "for":
            self.next()
            self.expect("(")
            # init: decl or expr or empty
            init = None
            if self.peek()[1] != ";":
                if self.peek()[0] == "id" and self.peek()[1] in TYPE_OF_HLSL:
                    init = self.parse_vardecl(consume_semi=False)
                else:
                    init = self.parse_expr(0)
            self.expect(";")
            cond = ("num", "1") if self.peek()[1] == ";" else self.parse_expr(0)
            self.expect(";")
            inc = None if self.peek()[1] == ")" else self.parse_expr(0)
            # Eat any stray semicolons before ')'
            while self.accept(";"):
                pass
            self.expect(")")
            body = self.parse_stmt()
            return ("for", init, cond, inc, body)
        if v == "while":
            self.next()
            self.expect("(")
            cond = self.parse_expr(0)
            self.expect(")")
            body = self.parse_stmt()
            return ("while", cond, body)
        if v == "do":
            self.next()
            body = self.parse_stmt()
            self.expect("while")
            self.expect("(")
            cond = self.parse_expr(0)
            self.expect(")")
            self.accept(";")
            return ("dowhile", body, cond)
        if v == "return":
            self.next()
            e = None if self.peek()[1] == ";" else self.parse_expr(0)
            self.accept(";")
            return ("return", e)
        if v == "break":
            self.next()
            self.accept(";")
            return ("break",)
        if v == "continue":
            self.next()
            self.accept(";")
            return ("continue",)
        if k == "id" and v in TYPE_OF_HLSL:
            return self.parse_vardecl(consume_semi=True)
        e = self.parse_expr(0)
        while self.accept(";"):
            pass
        return ("expr", e)

    def parse_vardecl(self, consume_semi=True):
        while self.peek()[1] in ("const", "static", "uniform"):
            self.next()
        typ = self.next()[1]
        decls = []
        while self.peek()[0] != "end":
            name = self.next()[1]
            arr = False
            if self.peek()[1] == "[":
                arr = True
                self.skip_balanced("[", "]")
            init = None
            if self.accept("="):
                if self.peek()[1] == "{":
                    self.next()
                    items = []
                    while self.peek()[1] != "}" and self.peek()[0] != "end":
                        items.append(self.parse_expr(0))
                        if self.peek()[1] == ",": self.next()
                        else: break
                    self.expect("}")
                    init = ("init_list", items)
                else:
                    init = self.parse_expr(2)  # stop at commas separating declarators! min_bp=3? ',' not in BP so 0 also stops at ','
            decls.append((typ, name, arr, init))
            if self.accept(","):
                continue
            break
        if consume_semi:
            while self.accept(";"):
                pass
        return ("decl", decls)

    PREC = {
        "||": 7, "|": 7, "&&": 9, "&": 9,
        "==": 11, "!=": 11, "<": 13, ">": 13, "<=": 13, ">=": 13,
        "+": 15, "-": 15, "*": 17, "/": 17, "%": 17,
        "=": 3, "+=": 3, "-=": 3, "*=": 3, "/=": 3, "%=": 3,
    }
    ASSIGN_SET = {"=", "+=", "-=", "*=", "/=", "%="}

    def parse_expr(self, min_bp=0):
        kind, val = self.next()
        if val in ("const", "static", "uniform", "in", "inout", "out") and kind == "id":
            return self.parse_expr(min_bp)
        if kind == "end":
            node = ("num", "0.0")
        elif val == "(":
            node = self.parse_expr(0)
            self.expect(")")
        elif val in ("-", "+", "!"):
            rhs = self.parse_expr(20)
            node = ("unary", val, rhs)
        elif val in ("++", "--"):
            rhs = self.parse_expr(20)
            node = ("prepost", val, rhs)
        elif kind == "num":
            node = ("num", val)
        elif kind == "id":
            name = val
            if name in ("true", "True"): node = ("num", "1.0")
            elif name in ("false", "False"): node = ("num", "0.0")
            elif self.accept("("):
                args = []
                while self.peek()[1] != ")" and self.peek()[0] != "end":
                    args.append(self.parse_expr(0))
                    if self.accept(","):
                        continue
                    break
                self.expect(")")
                node = ("call", name, args)
            else:
                node = ("id", name)
        else:
            node = ("num", "0.0")

        # Postfix loop: member access, index, ++/--
        while True:
            if self.accept("."):
                fld = self.next()[1]
                node = ("member", node, fld)
                continue
            if self.accept("["):
                idx = self.parse_expr(0)
                self.expect("]")
                node = ("index", node, idx)
                continue
            if self.peek()[1] in ("++", "--"):
                op = self.next()[1]
                node = ("prepost", op, node)
                continue
            break

        # Binary / assignment / ternary
        while True:
            op = self.peek()[1]
            if op == "?":
                if 5 < min_bp: break
                self.next()
                t = self.parse_expr(0)
                self.expect(":")
                f = self.parse_expr(5)
                node = ("tern", node, t, f)
                continue
            if op not in self.PREC:
                break
            prec = self.PREC[op]
            if prec < min_bp:
                break
            self.next()
            rbp = prec if op in self.ASSIGN_SET else prec + 1
            rhs = self.parse_expr(rbp)
            if op in self.ASSIGN_SET:
                node = ("assign", op, node, rhs)
            else:
                node = ("bin", op, node, rhs)
        return node




def collect_assigned_ids(node, assigned, declared):
    if not isinstance(node, tuple):
        return
    if node[0] == "decl":
        for typ, nm, arr, init in node[1]:
            declared.add(nm)
            if init is not None:
                collect_assigned_ids(init, assigned, declared)
        return
    if node[0] == "assign" and node[2][0] == "id":
        assigned.add(node[2][1])
    for ch in node[1:]:
        if isinstance(ch, tuple):
            collect_assigned_ids(ch, assigned, declared)
        elif isinstance(ch, list):
            for x in ch:
                if isinstance(x, tuple):
                    collect_assigned_ids(x, assigned, declared)


def collect_all_decls(node, order, seen):
    if not isinstance(node, tuple):
        return
    if node[0] == "decl":
        for typ, nm, arr, init in node[1]:
            if nm not in seen and not arr:
                seen.add(nm)
                order.append((typ, nm, init))
            if init is not None:
                collect_all_decls(init, order, seen)
        return
    for ch in node[1:]:
        if isinstance(ch, tuple):
            collect_all_decls(ch, order, seen)
        elif isinstance(ch, list):
            for x in ch:
                if isinstance(x, tuple):
                    collect_all_decls(x, order, seen)

def hoist_decls_for_body(body_nodes, params, extra_known, em):
    order, seen = [], set(params)
    for nd in body_nodes:
        collect_all_decls(nd, order, seen)
    out = []
    for typ, nm, _ in order:
        if nm in ("ret", "uv", "uv_orig", "rad", "ang", "const", "static"):
            if nm in ("rad", "ang"):
                em.func_var_types[nm] = "f"
                em.set_var(nm, "f")
            continue
        ttag = TYPE_OF_HLSL.get(typ)
        gt = GLSL_TYPE.get(typ, "float")
        zt = coerce("0.0", "f", ttag) if ttag in MAT_DIMS else {"f": "0.0", "f2": "vec2(0.0)", "f3": "vec3(0.0)", "f4": "vec4(0.0)", "m2": "mat2(vec2(1.0,0.0), vec2(0.0,1.0))", "m3": "mat3(1.0)", "i": "0"}.get(ttag, "0.0")
        out.append(f"    {gt} {nm} = {zt};")
        em.func_var_types[nm] = ttag
        em.set_var(nm, ttag)
    # Plus assigned-but-never-declared identifiers (auto float locals)
    assigned, declared = set(), set(params) | seen
    for nd in body_nodes:
        collect_assigned_ids(nd, assigned, declared)
    for nm in sorted(assigned - declared):
        if nm in ("ret", "uv", "uv_orig", "rad", "ang", "const", "static"):
            continue
        if nm in BUILTIN_ENV or nm in extra_known or nm in em.func_var_types or nm.lower().startswith("sampler"):
            continue
        if nm in em.func_rets or nm in GLSL_TYPE:
            continue
        out.append(f"    float {nm} = 0.0;")
        em.func_var_types[nm] = "f"
        em.set_var(nm, "f")
    return out

def collect_decl_names(node, out):
    if not isinstance(node, tuple):
        return
    if node[0] == "decl":
        for typ, nm, arr, init in node[1]:
            out.add(nm)
            if init is not None:
                collect_decl_names(init, out)
        return
    for ch in node[1:]:
        if isinstance(ch, tuple):
            collect_decl_names(ch, out)
        elif isinstance(ch, list):
            for x in ch:
                if isinstance(x, tuple):
                    collect_decl_names(x, out)


# ---------------- Type-aware GLSL emitter ----------------

DIM = {"f": 1, "i": 1, "b": 1, "f2": 2, "f3": 3, "f4": 4}
for _mt, (_mr, _mc) in MAT_DIMS.items():
    DIM[_mt] = _mr


def coerce(s, ft, tt):
    """Coerce GLSL expression string from HLSL type ft to target HLSL type tt."""
    if ft is None or tt is None or ft == tt:
        return s
    if tt in MAT_DIMS and ft in MAT_DIMS:
        return f"{mat_glsl_ctor(tt)}({s})"
    if tt in MAT_DIMS and ft not in MAT_DIMS:
        R, C = MAT_DIMS[tt]
        ctor = mat_glsl_ctor(tt)
        if ft in ("f", "i", "b", None):
            sc = s if ft != "i" and ft != "b" else f"float({s})"
            cols = []
            for c in range(C):
                elems = [sc if r == c else "0.0" for r in range(R)]
                cols.append(f"{fvec_type(R)}({', '.join(elems)})")
            return f"{ctor}({', '.join(cols)})"
        return f"{ctor}({s})"
    if ft in MAT_DIMS and tt not in MAT_DIMS:
        if tt == "f" or tt is None:
            return f"(({s})[0][0])"
        # Matrix assigned to vector: take first column
        col = f"(({s})[0])"
        if tt == "f2": return f"vec2(({col}).x, ({col}).y)"
        if tt == "f3": return f"vec3(({col}).x, ({col}).y, ({col}).z)"
        return f"vec4(({col}).x, ({col}).y, ({col}).z, 1.0)"
    df = DIM.get(ft)
    dt = DIM.get(tt)
    if df is None or dt is None:
        if dt == 1 and (ft is None or ft.startswith("m")):
            return f"float({s})"
        return s
    # float -> vector (splat) handled via explicit constructor below
    if ft == "i" and tt == "f":
        return f"float({s})"
    if ft == "f" and tt == "i":
        return f"int({s})"
    if df == 1 and dt > 1:
        vt = {"2": "vec2", "3": "vec3", "4": "vec4"}[str(dt)]
        return f"{vt}({s})"
    if df > 1 and dt == 1:
        return f"({s}).x"
    if df > dt:
        sw = {2: ".xy", 3: ".xyz"}[dt]
        return f"({s}){sw}"
    if df < dt:
        vt = {2: "vec2", 3: "vec3", 4: "vec4"}[dt]
        extra = "0.0" if dt == 3 and df == 2 else ("0.0, 1.0" if dt == 4 and df == 2 else "1.0")
        return f"{vt}({s}, {extra})"
    return s


def common_type(a, b):
    da, db = DIM.get(a), DIM.get(b)
    if da is None: return b
    if db is None: return a
    m = max(da, db)
    return {1: "f", 2: "f2", 3: "f3", 4: "f4"}[m]


class Emitter:
    def __init__(self, global_types=None, func_rets=None):
        self.global_types = global_types or {}
        self.func_rets = func_rets or {}
        self.scopes = [{}]
        self.cur_ret_type = None
        self.auto_vars = set()
        self.func_var_types = {}
        self.unknown_calls = set()
        self.prelude_globals_emitted = set()
        self.func_extra_globals = {}

    def push(self):
        self.scopes.append({})

    def pop(self):
        self.scopes.pop()

    def set_var(self, name, typ):
        self.scopes[-1][name] = typ

    def get_var_type(self, name):
        for sc in reversed(self.scopes):
            if name in sc:
                return sc[name]
        if name in self.global_types:
            return self.global_types[name]
        if name in BUILTIN_ENV:
            return BUILTIN_ENV[name][0]
        return None

    def var_ref(self, name):
        if self.has_local_or_global(name):
            return name
        if name in BUILTIN_ENV:
            return BUILTIN_ENV[name][1]
        if name.lower().startswith("sampler") or name in ("const","static","uniform","in","out","inout","return","float","int","if","for","while"):
            return ("0.0" if name in ("const","static","uniform","in","out","inout") else name)
        # Undeclared bare variable used anywhere -> treat as float local declared by caller
        self.auto_vars.add(name)
        return name

    def has_local_or_global(self, name):
        for sc in reversed(self.scopes):
            if name in sc:
                return True
        return name in self.global_types

    def expr(self, node):
        """Return (glsl_str, type_tag)."""
        tag = node[0]
        if tag == "num":
            v = node[1]
            return (v if "." in v else v + ".0"), "f"
        if tag == "id":
            nm = node[1]
            if nm in ("PI", "pi"):
                return "3.14159265", "f"
            if self.has_local_or_global(nm) or nm in BUILTIN_ENV or nm in SAMP_IDS:
                return self.var_ref(nm), self.get_var_type(nm)
            if nm.lower().startswith("sampler"):
                return nm, "sampler"
            if nm in self.func_rets or nm in GLSL_TYPE:
                return nm, None
            self.auto_vars.add(nm)
            if nm not in self.func_var_types:
                self.func_var_types[nm] = "f"
                self.set_var(nm, "f")
            return nm, "f"
        if tag == "init_list":
            if node[1]:
                return self.expr(node[1][0])
            return ("0.0", "f")
        if tag == "member":
            obj_s, ot = self.expr(node[1])
            fld = node[2]
            if ot in ("f", "i", "b"):
                # HLSL scalar swizzle: .x -> scalar itself, .xy -> vec2(v), .xyz -> vec3(v), etc.
                sw = "".join(ch for ch in fld.lower() if ch in "xyzwrgb a".replace(" ", "")) or "x"
                mp = {"x": "x", "r": "x", "y": "y", "g": "y", "z": "z", "b": "z", "w": "w", "a": "w"}
                n_sw = len(fld)
                if n_sw <= 1:
                    return f"({obj_s})", "f"
                vt = {2: "vec2", 3: "vec3", 4: "vec4"}.get(n_sw, "vec4")
                return f"{vt}({obj_s})", f"f{n_sw}"
            if ot is None:
                return f"({obj_s}).{fld}", None
            sw_len = len(fld)
            return f"({obj_s}).{fld}", ({1: "f", 2: "f2", 3: "f3", 4: "f4"}.get(sw_len))
        if tag == "index":
            obj_s, ot = self.expr(node[1])
            idx_s, _ = self.expr(node[2])
            rt = "f"
            if ot in MAT_DIMS:
                rt = fvec_tag(MAT_DIMS[ot][0])
            return f"({obj_s})[int({idx_s})]", rt
        if tag == "unary":
            es, et = self.expr(node[2])
            op = node[1]
            if op == "-":
                if et in MAT_DIMS:
                    return f"((-1.0) * {es})", et
                return f"(-{es})", et
            if op == "+":
                return es, et
            if op == "!":
                if DIM.get(et, 1) == 1:
                    return f"(abs({es}) < 1e-6 ? 1.0 : 0.0)", "f"
                return f"(float((dot({es}, {es}) < 1e-8)))", "f"
        if tag == "prepost":
            # ++x / x++ / --x -> expression statements handled cleanly
            es, et = self.expr(node[2])
            op = node[1]
            return f"({es} {op})", et
        if tag == "tern":
            cs, ct = self.expr(node[1])
            ts, tt = self.expr(node[2])
            fs, ft = self.expr(node[3])
            rt = common_type(tt, ft)
            ts_c = coerce(ts, tt, rt)
            fs_c = coerce(fs, ft, rt)
            cexpr = f"(abs({cs}) > 1e-6)" if DIM.get(ct, 1) == 1 else f"(length({cs}) > 1e-6)"
            return f"({cexpr} ? {ts_c} : {fs_c})", rt
        if tag == "assign":
            op = node[1]
            if node[2][0] == "id":
                ls, lt = self.var_ref(node[2][1]), self.get_var_type(node[2][1])
            else:
                ls, lt = self.expr(node[2])
            rs, rt = self.expr(node[3])
            # For compound assignment, coerce rhs to lt
            if op == "=":
                if lt is None and node[2][0] == "id" and lt != "m2":
                    # Lookup variable type from func_var_types
                    lt2 = self.get_var_type(node[2][1]) or "f"
                    val = coerce(rs, rt, lt2)
                else:
                    val = coerce(rs, rt, lt)
            else:
                bop = op[0]
                comb = self.arith(bop, ls, lt, rs, rt)
                val = coerce(comb[0], comb[1], lt)
            return f"({ls} = {val})", lt
        if tag == "bin":
            op = node[1]
            ls, lt = self.expr(node[2])
            rs, rt = self.expr(node[3])
            if op in ("+", "-", "*", "/", "%"):
                s, t = self.arith(op, ls, lt, rs, rt)
                return s, t
            if op in ("==", "!="):
                # Coerce both to common type
                ct = common_type(lt, rt)
                a = coerce(ls, lt, ct); b = coerce(rs, rt, ct)
                return (f"({a} == {b})" if op == "==" else f"({a} != {b})"), "b"
            if op in ("<", ">", "<=", ">="):
                a = f"({ls}).x" if DIM.get(lt, 1) > 1 else ls
                b = f"({rs}).x" if DIM.get(rt, 1) > 1 else rs
                return f"({a} {op} {b})", "b"
            if op in ("&&", "&", "||", "|"):
                a = f"(abs({ls}) > 1e-6)" if lt != "b" else ls
                b = f"(abs({rs}) > 1e-6)" if rt != "b" else rs
                lop = "&&" if op in ("&&", "&") else "||"
                # GLSL bool -> float 1.0/0.0 for HLSL numeric result
                return f"(({a} {lop} {b}) ? 1.0 : 0.0)", "f"
            return ls, lt
        if tag == "call":
            return self.call(node[1], node[2])
        return "0.0", "f"

    def arith(self, op, ls, lt, rs, rt):
        # bool/int to float for math
        if lt == "i": lt = "f"
        if rt == "i": rt = "f"
        if op == "%":
            ct = common_type(lt, rt)
            a = coerce(ls, lt, ct); b = coerce(rs, rt, ct)
            return f"md_mod({a}, {b})", ct
        if op == "*":
            lm, rm = lt in MAT_DIMS, rt in MAT_DIMS
            if lm or rm:
                if lm and rm:
                    R1, C1 = MAT_DIMS[lt]
                    R2, C2 = MAT_DIMS[rt]
                    return f"({ls} * {rs})", TAG_FOR_RC.get((R1, C2), lt)
                elif lm:
                    R, C = MAT_DIMS[lt]
                    if rt in ("f2", "f3", "f4"):
                        rc_v = int(rt[1])
                        b = coerce(rs, rt, fvec_tag(C)) if rc_v != C else rs
                        return f"({ls} * {b})", fvec_tag(R)
                    return f"({ls} * {rs})", lt
                else:
                    R, C = MAT_DIMS[rt]
                    if lt in ("f2", "f3", "f4"):
                        rc_v = int(lt[1])
                        a = coerce(ls, lt, fvec_tag(R)) if rc_v != R else ls
                        return f"({a} * {rs})", fvec_tag(C)
                    return f"({ls} * {rs})", rt
        ct = common_type(lt, rt)
        a = coerce(ls, lt, ct)
        b = coerce(rs, rt, ct)
        return f"({a} {op} {b})", ct

    def call(self, name, argnodes):
        # Matrix constructors row-major -> GLSL column-major helpers
        if re.fullmatch(r"float[2-4]x[2-4]", name):
            # HLSL floatRxC = R rows x C columns; GLSL/MSL matCxR = C columns x R rows.
            # Flatten arguments row-major, then emit transposed column vectors.
            R, C = map(int, name[5:].split('x'))
            tag = TAG_FOR_RC.get((R, C))
            ctor = mat_glsl_ctor(tag) if tag else f"mat{C}x{R}"
            if len(argnodes) == 1:
                _, t_single = self.expr(argnodes[0])
                if t_single in ("f", "i", None) or argnodes[0][0] == "num":
                    sc, _ = self.expr(argnodes[0])
                    sc = f"float({sc})" if t_single in ("i",) else sc
                    cols = []
                    for c in range(C):
                        elems = [sc if r == c else "0.0" for r in range(R)]
                        cols.append(f"{fvec_type(R)}({', '.join(elems)})")
                    return f"{ctor}({', '.join(cols)})", tag
            flat = []
            for a in argnodes:
                es, et = self.expr(a)
                d = DIM.get(et, 1)
                if et in MAT_DIMS:
                    d = DIM.get(et, 1)
                if d <= 1:
                    flat.append(es)
                else:
                    for k in range(min(d, 4)):
                        comp = ("x", "y", "z", "w")[k]
                        flat.append(f"({es}).{comp}")
            need = R * C
            while len(flat) < need:
                flat.append("0.0")
            fl = flat[:need]
            cols = []
            for c in range(C):
                elems = [fl[r * C + c] for r in range(R)]
                cols.append(f"{fvec_type(R)}({', '.join(elems)})")
            return f"{ctor}({', '.join(cols)})", tag

        if name in GLSL_TYPE and GLSL_TYPE[name] != "void":
            gt = GLSL_TYPE[name]
            rt = TYPE_OF_HLSL.get(name)
            args = [self.expr(a) for a in argnodes]
            ss = ", ".join(a[0] for a in args)
            return f"{gt}({ss})", rt

        args = [self.expr(a) for a in argnodes]
        n = len(args)
        s0 = args[0][0] if n else "0.0"
        t0 = args[0][1] if n else "f"
        s1 = args[1][0] if n > 1 else "0.0"
        t1 = args[1][1] if n > 1 else "f"
        s2 = args[2][0] if n > 2 else "0.0"
        t2 = args[2][1] if n > 2 else "f"

        if name in ("tex2D", "tex2d"):
            sid = self.sampler_id(argnodes[0])
            uv = coerce(s1, t1, "f2")
            return f"md_tex({sid}, {uv})", "f3"
        if name in ("tex3D", "tex3d"):
            sid = self.sampler_id(argnodes[0])
            uv = s1 if t1 == "f3" else f"float3_tmp"  # build vec3 cleanly
            uv3 = coerce(s1, t1, "f3")
            return f"md_tex({sid}, ({uv3}).xy)", "f3" if False else f"md_tex({sid}, ({uv3}).xy + vec2(({uv3}).z*0.37, ({uv3}).z*0.71))", "f3"
        if name == "GetMain" or name == "GetPixel":
            return f"md_tex(0, {coerce(s0, t0, 'f2')})", "f3"
        if name == "MyGet":
            return f"md_tex(0, {coerce(s0, t0, 'f2')})", "f3"
        if name in ("GetBlur1", "GetBlur2", "GetBlur3"):
            bid = {"GetBlur1": 2, "GetBlur2": 3, "GetBlur3": 4}[name]
            return f"md_getblur({bid}, {coerce(s0, t0, 'f2')})", "f3"
        if name in ("lum",):
            return f"md_milk_lum({coerce(s0, t0, 'f3')})", "f"
        if name == "lerp":
            ct = common_type(t0, t1)
            a = coerce(s0, t0, ct); b = coerce(s1, t1, ct)
            t = coerce(s2, t2, "f")
            return f"mix({a}, {b}, {t})", ct
        if name in ("max", "min", "pow", "clamp"):
            if name == "clamp" and n >= 3:
                ct = common_type(t0, t1)
                ct = common_type(ct, args[2][1])
                a = coerce(s0, t0, ct); b = coerce(s1, t1, ct); c = coerce(s2, t2, ct)
                # Avoid int literals inside vector clamp
                return f"clamp({a}, {b}, {c})", ct
            ct = common_type(t0, t1)
            a = coerce(s0, t0, ct); b = coerce(s1, t1, ct)
            return f"{name}({a}, {b})", ("f" if ct == "i" else ct)
        if name in ("saturate", "sat"):
            return f"clamp({s0}, 0.0, 1.0)" if DIM.get(t0, 1) == 1 else f"clamp({s0}, vec{len(str(t0))}(0.0), vec{{}})" if False else self._sat(s0, t0), t0
        if name == "frac":
            return f"fract({s0})", t0
        if name == "atan":
            if n >= 2:
                ct = common_type(t0, t1)
                return f"atan({coerce(s0, t0, ct)}, {coerce(s1, t1, ct)})", ct
            return f"atan({s0})", t0
        if name == "normalize":
            return f"md_normalize({s0})", t0
        if name in ("sin", "cos", "tan", "asin", "acos", "sqrt", "abs", "exp", "log", "log10", "floor", "ceil", "fract", "round", "sign", "sinh", "cosh", "tanh"):
            g = "log" if name == "log" else name
            if name == "log10":
                return f"(log({s0}) * 0.4342944819)", t0
            if name == "sqrt":
                return f"sqrt(max({s0}, 0.0))" if DIM.get(t0, 1) == 1 else f"sqrt(max({s0}, {self.zero_vec(t0)}))", t0
            if name == "abs":
                return f"abs({s0})", t0
            if name == "floor":
                return f"floor({s0})", t0
            if name == "frac" or name == "fract":
                return f"fract({s0})", t0
            return f"{g}({s0})", t0
        if name in ("inversesqrt", "rsqrt"):
            return f"rsqrt(max({s0}, 1e-8))", t0
        if name == "length":
            return f"md_milk_length({s0})", "f"
        if name == "distance":
            return f"distance({s0}, {s1})", "f"
        if name == "dot":
            ct = common_type(t0, t1)
            return f"dot({coerce(s0, t0, ct)}, {coerce(s1, t1, ct)})", "f"
        if name == "cross":
            return f"cross({coerce(s0, t0, 'f3')}, {coerce(s1, t1, 'f3')})", "f3"
        if name == "mul":
            return self.arith("*", s0, t0, s1, t1)
        if name == "int":
            return f"int({s0})", "i"
        if name == "mad":
            return self.arith("+", f"({s0}*{s1})", None, s2, t2)
        if name in ("if",):
            return self.expr(("tern", argnodes[0], argnodes[1], argnodes[2] if n > 2 else ("num", "0")))

        # User-defined function
        if name in self.func_rets:
            rt, ptypes = self.func_rets[name]
            out_args = []
            for i, (as_, at) in enumerate(args):
                pt = ptypes[i] if i < len(ptypes) else at
                out_args.append(coerce(as_, at, pt))
            for gnm in self.func_extra_globals.get(name, []):
                out_args.append(self.var_ref(gnm))
            return f"{name}({', '.join(out_args)})", rt
        self.unknown_calls.add(name)
        return f"{name}({', '.join(a[0] for a in args)})", self.func_rets.get(name, ("f", []))[0]

    def get_arg_dim(self, a):
        return DIM.get(self.expr(a)[1], 0)

    def zero_vec(self, t):
        return {"f2": "vec2(0.0)", "f3": "vec3(0.0)", "f4": "vec4(0.0)"}.get(t, "0.0")

    def _sat(self, s, t):
        vt = {"f2": "vec2", "f3": "vec3", "f4": "vec4"}.get(t)
        if vt:
            return f"clamp({s}, {vt}(0.0), {vt}(1.0))"
        return f"clamp({s}, 0.0, 1.0)"

    def sampler_id(self, argnode):
        if argnode[0] == "id":
            return SAMP_IDS.get(argnode[1], SAMP_IDS.get("sampler_" + argnode[1].lower(), 16))
        return 16

    def stmt(self, st, indent=4):
        pad = " " * indent
        tag = st[0]
        if tag == "block":
            out = []
            self.push()
            for s in st[1]:
                r = self.stmt(s, indent + 4)
                if r: out.append(r)
            self.pop()
            pad_s = " " * indent
            return pad_s + "{\n" + "\n".join(out) + "\n" + pad_s + "}"
        if tag == "decl":
            out = []
            for typ, nm, arr, init in st[1]:
                ttag = TYPE_OF_HLSL.get(typ)
                if nm not in self.func_var_types:
                    self.func_var_types[nm] = ttag
                    self.set_var(nm, ttag)
                else:
                    self.set_var(nm, self.func_var_types[nm])
                if init is not None and not arr:
                    es, et = self.expr(init)
                    out.append(f"{pad}{nm} = {coerce(es, et, self.func_var_types[nm])};")
            return "\n".join(out)
        if tag == "if":
            cs, ct = self.expr(st[1])
            ce = f"(abs({cs}) > 1e-6)" if ct != "b" else f"({cs})"
            th = self.as_block_str(st[2], indent)
            out = f"{pad}if {ce} {{\n{th}\n{pad}}}"
            if st[3] is not None:
                el = self.as_block_str(st[3], indent)
                out += f" else {{\n{el}\n{pad}}}"
            return out
        if tag == "for":
            self.push()
            init_s = ""
            if st[1] is not None:
                if st[1][0] == "decl":
                    init_s = self.stmt(st[1], 0).strip().lstrip()
                    init_s = init_s.rstrip(";")
                else:
                    es, _ = self.expr(st[1])
                    init_s = es
            cs, ct = self.expr(st[2])
            ce = f"(abs({cs}) > 1e-6)" if ct != "b" else f"({cs})"
            inc_s = ""
            if st[3] is not None:
                is_, _ = self.expr(st[3])
                inc_s = is_
            body_s = self.as_block_str(st[4], indent)
            self.pop()
            return f"{pad}for ({init_s}; {ce}; {inc_s}) {{\n{body_s}\n{pad}}}"
        if tag == "while":
            cs, ct = self.expr(st[1])
            ce = f"(abs({cs}) > 1e-6)" if ct != "b" else f"({cs})"
            body_s = self.as_block_str(st[2], indent)
            return f"{pad}while {ce} {{\n{body_s}\n{pad}}}"
        if tag == "dowhile":
            body_s = self.as_block_str(st[1], indent)
            cs, ct = self.expr(st[2])
            return f"{pad}do {{\n{body_s}\n{pad}}} while (abs({cs}) > 1e-6);"
        if tag == "return":
            if st[1] is None:
                return f"{pad}return;"
            es, et = self.expr(st[1])
            if self.cur_ret_type is not None:
                es = coerce(es, et, self.cur_ret_type)
            return f"{pad}return {es};"
        if tag == "break":
            return f"{pad}break;"
        if tag == "continue":
            return f"{pad}continue;"
        if tag == "expr":
            es, _ = self.expr(st[1])
            return f"{pad}{es};"
        return ""

    def as_block_str(self, st, indent):
        if st[0] == "block":
            self.push()
            lines = [self.stmt(s, indent + 4) for s in st[1]]
            self.pop()
            return "\n".join(l for l in lines if l.strip())
        # Single statement body of if/for: give it its own nested scope
        return self.stmt(st, indent + 4)


def translate_hlsl_snippet(hlsl_src):
    """Translate full HLSL shader snippet (helpers + shader_body) -> (glsl_prelude_code, glsl_body_statements).
    Uses `md_` user function prefix? Keep user function names unchanged except samplers."""
    raw = hlsl_src.replace("`", "\n").replace("\x01", "\n")
    # Strip simple #define object macros into constants before tokenizing? Most #defines in presets are simple constants
    # Replace float2x2 in text left to parser; tokenizer handles types directly.
    # Remove `shader_body` wrapper to parse as block:
    m = re.search(r"\bshader_body\s*\{", raw)
    if m:
        prelude_src = raw[:m.start()]
        b0 = m.end() - 1
        # Find matching close brace
        depth = 0
        j = b0
        while j < len(raw):
            if raw[j] == "{": depth += 1
            elif raw[j] == "}":
                depth -= 1
                if depth == 0: break
            j += 1
        body_src = raw[b0:j + 1]
    else:
        prelude_src = ""
        body_src = raw

    # Parse prelude (functions + global variable declarations)
    try:
        p_items = HParser(tokenize(prelude_src)).parse_program()
    except Exception:
        p_items = []

    global_types = {}
    global_gtyp = {}
    global_ginit = {}
    global_order = []
    func_sigs = {}
    for it in p_items:
        if it[0] == "gdecl":
            for typ, nm, arr, init in it[1]:
                if not arr:
                    global_types[nm] = TYPE_OF_HLSL.get(typ)
                    global_gtyp[nm] = typ
                    global_ginit[nm] = init
                    if nm not in global_order:
                        global_order.append(nm)
        elif it[0] == "func":
            _, rtyp, fname, params, _ = it
            func_sigs[fname] = (TYPE_OF_HLSL.get(rtyp), [TYPE_OF_HLSL.get(pt) for pt, _ in params])

    # Determine global variables used by each prelude function (and transitively by callees) so we pass them as parameters
    # with real sequential initializers in the shader_body scope instead of zero-initialized local shadows.
    RESERVED_G = ("ret", "uv", "uv_orig", "rad", "ang")
    g_order_clean = [g for g in global_order if g not in RESERVED_G]

    def _ast_iter(node):
        if isinstance(node, tuple) and node and isinstance(node[0], str):
            yield node
            for ch in node[1:]:
                if isinstance(ch, (list, tuple)):
                    for sub in _ast_iter(ch):
                        yield sub
        elif isinstance(node, list):
            for ch in node:
                if isinstance(ch, (list, tuple)):
                    for sub in _ast_iter(ch):
                        yield sub

    fn_locals = {}
    fn_direct = {}
    fn_assigned = {}
    fn_callees = {}
    for it in p_items:
        if it[0] == "func":
            _, rtyp, fname, params, body = it
            pnames = [pn for _, pn in params]
            loc = set(pnames)
            try:
                collect_decl_names(("block", body[1]), loc)
            except Exception:
                pass
            em_loc = Emitter(global_types, func_sigs)
            em_loc.push()
            for pt, pn in params:
                em_loc.set_var(pn, TYPE_OF_HLSL.get(pt))
            try:
                hd = hoist_decls_for_body(body[1], pnames, set(global_types.keys()) | set(RESERVED_G), em_loc)
                for ln_d in hd:
                    mm = re.search(r"\b(\w+)\s*=", ln_d)
                    if mm:
                        loc.add(mm.group(1))
            except Exception:
                pass
            fn_locals[fname] = loc
            ids_u = {n[1] for n in _ast_iter(body) if n[0] == "id"}
            asg_u = {n[2][1] for n in _ast_iter(body) if n[0] == "assign" and len(n) > 2 and isinstance(n[2], tuple) and n[2][0] == "id"}
            fn_direct[fname] = {g for g in g_order_clean if g in ids_u and g not in loc}
            fn_assigned[fname] = {g for g in g_order_clean if g in asg_u and g not in loc}
            fn_callees[fname] = {n[1] for n in _ast_iter(body) if n[0] == "call" and n[1] in func_sigs}

    needed_sets = {fn: set(fn_direct[fn]) for fn in fn_direct}
    for _ in range(12):
        changed = False
        for fn in needed_sets:
            add = set()
            for callee in fn_callees.get(fn, ()):
                if callee in needed_sets:
                    add |= (needed_sets[callee] - fn_locals.get(fn, set()))
            new_set = needed_sets[fn] | add
            if new_set != needed_sets[fn]:
                needed_sets[fn] = new_set
                changed = True
        if not changed:
            break

    func_extra_map = {fn: [g for g in g_order_clean if g in needed_sets[fn]] for fn in needed_sets}
    func_extra_inout = {fn: fn_assigned.get(fn, set()) for fn in needed_sets}

    prelude_lines = []
    body_out = ""
    try:
        em = Emitter(global_types, func_sigs)
        em.func_extra_globals = func_extra_map
        # Group global declarations to inject at top of functions (local copies initialized from global_types default or init)
        emitted_fns = set()
        for it in p_items:
            if it[0] == "func":
                _, rtyp, fname, params, body = it
                try:
                    gt = GLSL_TYPE.get(rtyp, "float")
                    saved_rt = em.cur_ret_type
                    em.cur_ret_type = TYPE_OF_HLSL.get(rtyp)
                    em.func_var_types = {}
                    em.auto_vars.clear()
                    em.push()
                    p_strs = []
                    for pt, pn in params:
                        em.set_var(pn, TYPE_OF_HLSL.get(pt))
                        p_strs.append(f"{GLSL_TYPE.get(pt, 'float')} {pn}")
                    for gnm in func_extra_map.get(fname, []):
                        ggt_p = GLSL_TYPE.get(global_gtyp.get(gnm, "float"), "float")
                        gtt_p = TYPE_OF_HLSL.get(global_gtyp.get(gnm, "float"), "f")
                        qual_p = "inout " if gnm in func_extra_inout.get(fname, set()) else ""
                        p_strs.append(f"{qual_p}{ggt_p} {gnm}")
                        em.set_var(gnm, gtt_p)
                    auto_decls = hoist_decls_for_body(body[1], [pn for _, pn in params], set(em.global_types.keys()), em)
                    em.auto_vars.clear()
                    body_g = "\n".join(r for r in (em.stmt(x, 4) for x in body[1]) if r and r.strip())
                    extra_d = []
                    for av in sorted(em.auto_vars):
                        if av in ("const","static","uniform","in","out","inout","float","int","rad","ang","ret","uv","uv_orig"): continue
                        if re.search(r"\b(?:float|vec2|vec3|vec4|int)\s+" + re.escape(av) + r"\s*=", "\n".join(auto_decls)):
                            continue
                        gt_av = GLSL_TYPE.get({ "f": "float", "f2": "vec2", "f3": "vec3", "f4": "vec4" }.get(em.func_var_types.get(av, "f"), "float"), "float")
                        zt = {"float": "0.0", "vec2": "vec2(0.0)", "vec3": "vec3(0.0)", "vec4": "vec4(0.0)"}.get(gt_av, "0.0")
                        extra_d.append(f"    {gt_av} {av} = {zt};")
                    glob_decls = []
                    for git in p_items:
                        if git[0] == "gdecl":
                            for gtyp, gnm, garr, ginit in git[1]:
                                if garr or gnm in body or False:
                                    pass
                                if garr or gnm not in body_g or gnm in func_extra_map.get(fname, []):
                                    continue
                                # Skip if declared locally/param in this function
                                if re.search(r"\b(?:float|vec2|vec3|vec4|mat2|int)\s+[^;]*\b" + re.escape(gnm) + r"\b", "\n".join(auto_decls)):
                                    continue
                                gtt = TYPE_OF_HLSL.get(gtyp)
                                ggt = GLSL_TYPE.get(gtyp, "float")
                                zt = {"f": "0.0", "f2": "vec2(0.0)", "f3": "vec3(0.0)", "f4": "vec4(0.0)", "m2": "mat2(vec2(1.0,0.0), vec2(0.0,1.0))", "i": "0"}.get(gtt, "0.0")
                                glob_decls.append(f"    {ggt} {gnm} = {zt};")
                    em.pop()
                    em.cur_ret_type = saved_rt
                    prelude_lines.append(f"{gt} {fname}({', '.join(p_strs)}) {{\n" + "\n".join(glob_decls + auto_decls + extra_d) + ("\n" if (glob_decls or auto_decls or extra_d) else "") + body_g + "\n}\n")
                    emitted_fns.add(fname)
                except Exception as e:
                    prelude_lines.append(f"// skipped prelude fn {fname}: {str(e)[:60]}\n")
        # Emit fallback stubs for any prelude function that failed to emit (so calls to it always resolve!)
        for it in p_items:
            if it[0] == "func" and it[2] not in emitted_fns:
                _, rtyp, fname, params, _ = it
                gt = GLSL_TYPE.get(rtyp, "float")
                zt = {"float": "0.0", "vec2": "vec2(0.0)", "vec3": "vec3(0.0)", "vec4": "vec4(0.0)", "mat2": "mat2(vec2(1.0,0.0), vec2(0.0,1.0))"}.get(gt, "0.0")
                ps = []
                for k, (pt, pn) in enumerate(params):
                    pgt = GLSL_TYPE.get(pt, "float")
                    if pgt == "int": pgt = "float"
                    ps.append(f"{pgt} _p{k}")
                prelude_lines.append(f"{gt} {fname}({', '.join(ps)}) {{ return {zt}; }}\n")
    except Exception as e:
        prelude_lines.append(f"// prelude partial error: {e}\n")

    # Parse body block
    try:
        b_ast = HParser(tokenize(body_src)).parse_block()
    except Exception as e:
        b_ast = ("block", [("expr", ("num", "0"))])
        body_out = f"    // body parse err: {e}\n"

    em2 = Emitter(global_types, func_sigs)
    em2.func_extra_globals = func_extra_map
    # Seed body locals with ret/uv/uv_orig
    em2.set_var("ret", "f3")
    em2.set_var("uv", "f2")
    em2.set_var("uv_orig", "f2")
    body_declared_names = set()
    collect_decl_names(b_ast, body_declared_names)
    glob_decls_body = []
    for gnm in g_order_clean:
        if gnm in body_declared_names:
            continue
        gtyp = global_gtyp.get(gnm, "float")
        ginit = global_ginit.get(gnm)
        gtt = TYPE_OF_HLSL.get(gtyp, "f")
        ggt = GLSL_TYPE.get(gtyp, "float")
        init_s = None
        if ginit is not None:
            try:
                init_s = em2.expr(ginit)[0]
            except Exception:
                init_s = None
        if init_s is None:
            init_s = {"f": "0.0", "f2": "vec2(0.0)", "f3": "vec3(0.0)", "f4": "vec4(0.0)", "i": "0"}.get(gtt, f"{mat_glsl_ctor(gtt)}(1.0)" if gtt in MAT_DIMS else "0.0")
        glob_decls_body.append(f"    {ggt} {gnm} = {init_s};")
        em2.set_var(gnm, gtt)
    auto_body_decls = hoist_decls_for_body(b_ast[1], ["ret", "uv", "uv_orig", "rad", "ang"], {"ret", "uv", "uv_orig", "rad", "ang"} | set(global_types.keys()), em2)
    em2.auto_vars.clear()
    lines = []
    for s in b_ast[1]:
        try:
            r = em2.stmt(s, 4)
            if r and r.strip():
                lines.append(r)
        except Exception as e:
            lines.append(f"    // skipped statement ({str(e)[:60]})")
    extra_bd = []
    already_decl = "\n".join(auto_body_decls)
    for av in sorted(em2.auto_vars):
        if av in ("const","static","uniform","in","out","inout","float","int","rad","ang","ret","uv","uv_orig"): continue
        if av in ("ret", "uv", "uv_orig"):
            continue
        if re.search(r"\b(?:float|vec2|vec3|vec4|int)\s+" + re.escape(av) + r"\s*=", already_decl):
            continue
        gt_av = GLSL_TYPE.get({ "f": "float", "f2": "vec2", "f3": "vec3", "f4": "vec4" }.get(em2.func_var_types.get(av, "f"), "float"), "float")
        zt = {"float": "0.0", "vec2": "vec2(0.0)", "vec3": "vec3(0.0)", "vec4": "vec4(0.0)"}.get(gt_av, "0.0")
        extra_bd.append(f"    {gt_av} {av} = {zt};")
    body_out = "\n".join(glob_decls_body + auto_body_decls + extra_bd + lines)
    # Remove `ret` re-declaration if body redeclared ret? Our emitter tracks ret in scope so `float3 ret = ...` inside body would redeclare -> filter `float3 ret =` -> `ret =`
    body_out = re.sub(r"^\s*(?:float|vec[234])\s+ret\s*=", "    ret =", body_out, flags=re.M)
    body_out = re.sub(r"^\s*(?:float|vec[234])\s+uv\s*=", "    uv =", body_out, flags=re.M)
    body_out = re.sub(r"^\s*(?:float|vec[234])\s+uv_orig\s*=", "    uv_orig =", body_out, flags=re.M)
    # Emit float-returning stubs for unknown helper calls not defined in prelude
    defined_fns = {it[2] for it in p_items if it[0] == "func"}
    builtin_call_names = {"sin","cos","tan","asin","acos","atan","atan2","pow","exp","log","log10","sqrt","sqr","abs","min","max","clamp","saturate","frac","fract","floor","ceil","round","lerp","dot","cross","length","distance","normalize","mul","tex2D","tex2d","tex3D","tex3d","GetMain","GetPixel","GetBlur1","GetBlur2","GetBlur3","lum","MyGet","float","float1","float2","float3","float4","float1x1","float2x2","int","uint","bool","if","sign","rsqrt","inversesqrt","md_sat","md_lerp","md_mod","md_milk_lum","md_normalize","md_milk_length","mad","sinh","cosh","tanh"}
    stub_sigs = []
    for un in sorted(em2.unknown_calls | em.unknown_calls):
        if un in defined_fns or un in builtin_call_names or un in GLSL_TYPE or "x" in un and un.startswith("float"):
            continue
        # Emit type-family overloads (float/vec2/vec3/vec4 params and matching returns) for arities 0..3
        for rty, gt, zt in (("float", "float", "0.0"), ("vec2", "vec2", "vec2(0.0)"), ("vec3", "vec3", "vec3(0.0)"), ("vec4", "vec4", "vec4(0.0)")):
            for na in range(0, 4):
                ps = ", ".join(f"{gt} _a{k}" for k in range(na))
                stub_sigs.append(f"{rty} {un}({ps}) {{ return {zt}; }}")
    # Also user functions parsed AFTER unknown_calls registered during prelude rendering:
    for fn in list(defined_fns):
        pass
    return "\n".join(stub_sigs) + "\n" + "\n".join(prelude_lines), body_out
