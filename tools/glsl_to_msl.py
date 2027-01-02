#!/usr/bin/env python3
"""Deterministic GLSL .frag -> Metal Shading Language translator for MacAMP Visual Synth."""
import json
import re
import sys

MSL_TYPES = {
    "float": "float", "int": "int", "bool": "bool",
    "vec2": "float2", "vec3": "float3", "vec4": "float4",
    "mat2": "float2x2", "mat3": "float3x3", "mat4": "float4x4",
    "mat3x2": "float3x2", "mat2x3": "float2x3", "mat4x2": "float4x2", "mat2x4": "float2x4", "mat4x3": "float4x3", "mat3x4": "float3x4",
    "ivec2": "int2", "ivec3": "int3", "ivec4": "int4",
}


def _match_pair(s, open_ix, op="(", cl=")"):
    depth = 0
    n = len(s)
    i = open_ix
    while i < n:
        c = s[i]
        if c == '"':
            i += 1
            while i < n and s[i] != '"':
                i += 1
        elif c == op:
            depth += 1
        elif c == cl:
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def strip_comments_meta(src):
    m = re.search(r"/\*\s*@milk-meta\s*\n(.*?)\n\*/", src, re.S)
    meta = None
    if m:
        try:
            meta = json.loads(m.group(1))
        except Exception:
            meta = None
        src = src[:m.start()] + "\n" + src[m.end():]
    src = re.sub(r"/\*.*?\*/", lambda mm: "\n" * mm.group(0).count("\n"), src, flags=re.S)
    src = re.sub(r"//.*$", "", src, flags=re.M)
    # Strip #ifdef / #endif lines here (Metal preprocessor handles MD_PASS_* in raw source BEFORE strip -> handled in translate entry via macro passthrough)
    return src, meta


def replace_words(src, mapping):
    if not mapping:
        return src
    pat = re.compile(r"\b(" + "|".join(re.escape(k) for k in sorted(mapping, key=len, reverse=True)) + r")\b")
    return pat.sub(lambda m: mapping[m.group(1)], src)


def find_top_level_functions(code):
    """Find function definitions at brace-depth 0: returns list of dicts with spans."""
    out = []
    depth = 0
    stmt_start = 0
    i = 0
    n = len(code)
    while i < n:
        c = code[i]
        if c == '"':
            i += 1
            while i < n and code[i] != '"': i += 1
        elif c == "(" and depth == 0:
            pass
        elif c == "{":
            if depth == 0:
                sig = code[stmt_start:i].strip()
                # Must end with ')' and start with a type word (exclude control blocks / structs)
                if sig.endswith(")") and not sig.startswith(("struct", "if", "for", "while")):
                    open_p = code.rfind("(", stmt_start, i)
                    if open_p != -1:
                        before_p = code[stmt_start:open_p].strip().split()
                        if before_p:
                            fname = before_p[-1]
                            if re.match(r"^[A-Za-z_]\w*$", fname):
                                close_b = _match_pair(code, i, "{", "}")
                                if close_b != -1:
                                    close_p = code.rfind(")", stmt_start, open_p + 1) if False else None
                                    # Find matching ')' for open_p:
                                    cp = _match_pair(code, open_p, "(", ")")
                                    if cp != -1 and cp < i:
                                        out.append({
                                            "name": fname, "sig_start": stmt_start, "open_p": open_p,
                                            "close_p": cp, "open_b": i, "close_b": close_b,
                                        })
                                        i = close_b + 1
                                        stmt_start = i
                                        continue
            depth += 1
        elif c == "}":
            depth = max(0, depth - 1)
            if depth == 0:
                stmt_start = i + 1
        elif c == ";" and depth == 0:
            stmt_start = i + 1
        i += 1
    return out


def rewrite_calls(code, extra_args_by_name):
    """Append extra args to calls of functions in map; skip function definitions (followed by '{')."""
    if not extra_args_by_name:
        return code
    out = []
    i = 0
    n = len(code)
    ident_re = re.compile(r"[A-Za-z_][A-Za-z_0-9]*")
    while i < n:
        if code[i] == '"':
            j = i + 1
            while j < n and code[j] != '"': j += 1
            out.append(code[i:j + 1])
            i = j + 1
            continue
        m = ident_re.match(code, i)
        if not m:
            out.append(code[i])
            i += 1
            continue
        word = m.group(0)
        j = m.end()
        while j < n and code[j].isspace(): j += 1
        if word in extra_args_by_name and j < n and code[j] == "(":
            cp = _match_pair(code, j, "(", ")")
            if cp != -1:
                k = cp + 1
                while k < n and code[k].isspace(): k += 1
                if k < n and code[k] == "{":
                    out.append(code[i:m.end()])
                    i = m.end()
                    continue
                inner = rewrite_calls(code[j + 1:cp], extra_args_by_name).strip()
                extra = extra_args_by_name[word]
                sep = ", " if (inner and extra) else ""
                out.append(word + "(" + inner + sep + extra + ")")
                i = cp + 1
                continue
        out.append(word)
        i = m.end()
    return "".join(out)


def rename_calls(code, mapping):
    # Rename call/function names (and definitions consistently) via identifier word map
    return replace_words(code, mapping)


def _rename_call_sites_only(code, mapping):
    out = []
    i = 0; n = len(code)
    ident_re = re.compile(r"[A-Za-z_]\w*")
    while i < n:
        m = ident_re.match(code, i)
        if not m:
            out.append(code[i]); i += 1; continue
        word = m.group(0)
        j = m.end()
        while j < n and code[j].isspace(): j += 1
        if word in mapping and j < n and code[j] == "(":
            cp = _match_pair(code, j, "(", ")")
            if cp != -1:
                k = cp + 1
                while k < n and code[k].isspace(): k += 1
                if not (k < n and code[k] == "{"):
                    out.append(mapping[word])
                    i = m.end()
                    continue
        out.append(word)
        i = m.end()
    return "".join(out)


def translate(frag_src):
    # Keep preprocessor #ifdef lines for Metal compiler! Remove comments only.
    src = re.sub(r"/\*\s*@milk-meta\s*\n.*?\n\*/", "// preset\n", frag_src, flags=re.S)
    src = re.sub(r"/\*.*?\*/", lambda mm: "\n" * mm.group(0).count("\n"), src, flags=re.S)
    # Strip // comments line by line but preserve # lines
    src = "\n".join(l if l.lstrip().startswith("#") else re.sub(r"//.*$", "", l) for l in src.splitlines())

    # Extract uniform declarations
    uniforms = []
    def _u_repl(m):
        uniforms.append((m.group(1), m.group(2), int(m.group(3)) if m.group(3) else 0))
        return ""
    src = re.sub(r"\buniform\s+(\w+)\s+(\w+)\s*(?:\[\s*(\d+)\s*\])?\s*;", _u_repl, src)

    # Add Shadertoy standard uniforms if referenced in code
    for bname, btype in (("iResolution", "vec3"), ("iTime", "float"), ("iFrame", "int"), ("iMouse", "vec4")):
        if re.search(r"\b" + bname + r"\b", src) and not any(u[1] == bname for u in uniforms):
            uniforms.append((btype, bname, 0))

    # Collect mutable preset global declarations at top level (moved to md_u.pg_* fields with exact shadow semantics)
    src, pg_globals = _collect_preset_globals(src)

    # Remove md_* host prototypes
    for proto in ("md_tex", "md_tex4", "md_getblur", "md_sample_warp_prev", "md_tex3d", "md_tex3d4"):
        src = re.sub(r"\bvec[34]\s+" + proto + r"\s*\([^;]*?\)\s*;", "", src, flags=re.S)

    # Type names (not touching # lines harmlessly — none of our #defines contain vec2)
    src = replace_words(src, MSL_TYPES)

    # Param qualifiers
    src = re.sub(r"\b(out|inout)\s+(float(?:[1-4](?:x[1-4])?)?|int(?:[1-4])?)\s+([A-Za-z_]\w*)",
                 r"thread \2& \3", src)
    src = re.sub(r"\bin\s+(float[234]?|int[234]?)\s+([A-Za-z_]\w*)", r"\1 \2", src)

    # Detect writes to non-u_p uniform fields -> use local mutable MDUniforms copy with thread refs
    has_u_assign = bool(re.search(r"\b(?:rand_preset|rand_frame|u_c0|u_aspect|u_texsize|u_texsize4|texsize_noise_\w+|roam_\w+|slow_roam_\w+)\s*(?:\[[^\]]+\])?\s*=[^=]", src))
    # Map uniform names -> U.<name>
    u_map = {name: "md_u." + name for _, name, _ in uniforms}
    src = replace_words(src, u_map)

    # Map GLSL 2-arg atan(y,x) -> MSL atan2(y,x)
    src = _map_2arg_atan(src)

    # Map host texture helpers to impl functions with ts as first arg (via rename + call arg injection)
    src = _prepend_arg_calls(src, {"md_tex": "md_tex_impl", "md_tex4": "md_tex4_impl", "md_getblur": "md_getblur_impl", "md_sample_warp_prev": "md_sample_warp_prev_impl", "md_tex3d": "md_tex3d_impl", "md_tex3d4": "md_tex3d4_impl"}, "md_ts")
    src = rename_calls(src, {"mod": "md_gmod"}) if False else _rename_pure_calls(src, {"mod": "md_gmod"})

    # Find user-defined functions and their transitive U/ts dependencies
    defs = find_top_level_functions(src)
    user_names = set(d["name"] for d in defs)
    bodies = {d["name"]: src[d["open_b"] + 1:d["close_b"]] for d in defs}
    ctor_names = set(MSL_TYPES.keys()) | set(MSL_TYPES.values()) | {"float2x3", "float3x2", "float3x4", "float4x3"}
    user_names = {n for n in user_names if not n.startswith("md_") and n not in ctor_names}
    needs_u = {fn: True for fn in user_names}
    needs_t = {fn: True for fn in user_names}
    changed = True
    while changed:
        changed = False
        for fn in user_names:
            b = bodies[fn]
            u_n = needs_u[fn]
            t_n = needs_t[fn]
            for other in user_names:
                if other != fn and re.search(r"\b" + re.escape(other) + r"\s*\(", b):
                    if needs_u[other]: u_n = True
                    if needs_t[other]: t_n = True
            if u_n != needs_u[fn] or t_n != needs_t[fn]:
                needs_u[fn], needs_t[fn] = u_n, t_n
                changed = True
    # Rewrite preset global variable references per function into md_u.pg_<name>, honoring local/param shadowing
    for nm in user_names:
        pass
    # Recompute defs on updated src? Do pg_ rewrite inside the same bottom-up function pass below via pg_globals map.
    global_pg_fields = []
    for mtype, gname in pg_globals:
        mt = MSL_TYPES.get(mtype, mtype)
        global_pg_fields.append(f"    {mt} pg_{gname};")

    # mainImage entry always receives U & ts in wrapper (declare signature explicit)
    if "mainImage" in user_names:
        needs_u["mainImage"] = True
        needs_t["mainImage"] = True

    src = _rename_call_sites_only(src, {"lum": "md_milk_lum"})

    # Rewrite from bottom-most function upward: signatures + internal call sites + non-function global code
    # Work on spans sorted descending by open_b so indices outside rewritten span stay valid.
    for d in sorted(defs, key=lambda x: x["open_b"], reverse=True):
        fn = d["name"]
        body = src[d["open_b"] + 1:d["close_b"]]
        # Rewrite calls to other user functions needing U or ts inside this body:
        call_map_inner = {}
        for other in user_names:
            if other == fn: continue
            args = []
            if needs_u.get(other, False): args.append("md_u")
            if needs_t.get(other, False): args.append("md_ts")
            if args: call_map_inner[other] = ", ".join(args)
        body_new_inner = rewrite_calls(body, call_map_inner)
        # Apply preset global variable references (md_u.pg_<name>) ONLY where not declared locally or as parameter in this function,
        # and never after a dot (member access / swizzle) or inside md_u.* fields.
        params_txt = src[d["open_p"] + 1:d["close_p"]]
        param_names = set()
        for pseg in params_txt.split(","):
            toks = re.findall(r"[A-Za-z_]\w*", pseg)
            if toks:
                last = toks[-1]
                if last not in ("float", "int", "bool", "const", "thread", "inout", "out", "in", "MDUniforms") and not last.startswith("md_"):
                    param_names.add(last)
        local_names = set()
        # Collect all variable names declared in any local declaration statement inside body
        for mdecl in re.finditer(r"\b(?:float[1-4]?|float2x2|float3x3|int|bool)\s+([^;{}]+);", body_new_inner):
            seg = mdecl.group(1)
            # Skip function prototypes / call expressions at start
            if "(" in seg.split(",")[0] and "=" not in seg.split(",")[0]:
                continue
            # Split commas outside parens
            depth_c = 0; cur = ""
            parts = []
            for ch in seg:
                if ch == "(": depth_c += 1
                elif ch == ")": depth_c -= 1
                if ch == "," and depth_c == 0:
                    parts.append(cur); cur = ""
                else:
                    cur += ch
            parts.append(cur)
            for part in parts:
                left = part.split("=")[0].strip()
                left = re.sub(r"\[.*\]", "", left).strip()
                if re.match(r"^[A-Za-z_]\w*$", left):
                    local_names.add(left)
        if needs_u.get(fn, False):
            for _, gname in pg_globals:
                if gname in param_names or gname in local_names:
                    continue
                body_new_inner = re.sub(r"(?<![.\w])" + re.escape(gname) + r"\b", f"md_u.pg_{gname}", body_new_inner)
        if not needs_u.get(fn, False) and not needs_t.get(fn, False):
            # Only replace body text, keep signature untouched
            src = src[:d["open_b"] + 1] + body_new_inner + src[d["close_b"]:]
            continue
        # Else fall through to full rewrite below (avoid double rewriting body)
        # Inside this function body, rewrite calls to user functions that need U or ts
        call_map = {}
        for other in user_names:
            if other == fn:
                continue
            args = []
            if needs_u[other]: args.append("md_u")
            if needs_t[other]: args.append("md_ts")
            if args:
                call_map[other] = ", ".join(args)
        body_new = body_new_inner
        sig_params = src[d["open_p"] + 1:d["close_p"]].strip()
        extra_p = []
        if needs_u[fn]: extra_p.append(("thread MDUniforms& md_u" if has_u_assign else "constant MDUniforms& md_u"))
        if needs_t[fn]: extra_p.append("array<texture2d<float>, 32> md_ts")
        ps = (", " if sig_params else "") + ", ".join(extra_p)
        new_chunk = src[d["sig_start"]:d["open_p"] + 1] + sig_params + ps + src[d["close_p"]:d["open_b"] + 1] + body_new + "}"
        src = src[:d["sig_start"]] + new_chunk + src[d["close_b"] + 1:]

    # Build uniform struct (Metal types)
    fields = []
    for mt, name, sz in uniforms:
        mtype = MSL_TYPES.get(mt, mt)
        fields.append(f"    {mtype} {name}[{sz}];" if sz else f"    {mtype} {name};")
    fields.extend(global_pg_fields)

    main_u = "md_u" if needs_u.get("mainImage", True) else ""
    main_t = "md_ts" if needs_t.get("mainImage", True) else ""
    main_args = ", ".join(a for a in (main_u, main_t) if a)

    # Top-level initialized const arrays: emit with `constant` address space and inferred [] size (Metal program-scope rule).
    src = re.sub(r"(?m)^\s*const\s+(float[234]?|vec[234])\s+(\w+)\s*\[[^\]]*\]\s*=\s*\{", r"constant \1 \2[] = {", src)

    msl = (
        "#include <metal_stdlib>\n"
        "using namespace metal;\n\n"
        "struct MDUniforms {\n" + "\n".join(fields) + "\n};\n\n"
        + MSL_HELPERS + "\n"
        + MSL_TEXTURE_IMPLS + "\n"
        + src + "\n"
        + f"""struct MDVSOut {{ float4 pos [[position]]; }};
vertex MDVSOut md_vs(uint vid [[vertex_id]]) {{
    MDVSOut o;
    float2 p = float2((vid << 1u) & 2u, vid & 2u);
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}}

fragment float4 md_fs(MDVSOut in [[stage_in]], constant MDUniforms& md_u_buf [[buffer(0)]],
    texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]],
    texture2d<float> t3 [[texture(3)]], texture2d<float> t4 [[texture(4)]], texture2d<float> t5 [[texture(5)]],
    texture2d<float> t6 [[texture(6)]], texture2d<float> t7 [[texture(7)]], texture2d<float> t8 [[texture(8)]],
    texture2d<float> t9 [[texture(9)]], texture2d<float> t10 [[texture(10)]], texture2d<float> t11 [[texture(11)]],
    texture2d<float> t12 [[texture(12)]], texture2d<float> t13 [[texture(13)]], texture2d<float> t14 [[texture(14)]],
    texture2d<float> t15 [[texture(15)]], texture2d<float> t16 [[texture(16)]], texture2d<float> t17 [[texture(17)]],
    texture2d<float> t18 [[texture(18)]], texture2d<float> t19 [[texture(19)]], texture2d<float> t20 [[texture(20)]],
    texture2d<float> t21 [[texture(21)]], texture2d<float> t22 [[texture(22)]], texture2d<float> t23 [[texture(23)]],
    texture2d<float> t24 [[texture(24)]], texture2d<float> t25 [[texture(25)]], texture2d<float> t26 [[texture(26)]],
    texture2d<float> t27 [[texture(27)]], texture2d<float> t28 [[texture(28)]], texture2d<float> t29 [[texture(29)]],
    texture2d<float> t30 [[texture(30)]], texture2d<float> t31 [[texture(31)]]) {{
    {"MDUniforms md_u = md_u_buf;" if has_u_assign else "constant MDUniforms& md_u = md_u_buf;"}
    array<texture2d<float>, 32> md_ts = {{ {", ".join(f"t{i}" for i in range(32))} }};
    float2 fragCoord = float2(in.pos.x, md_u_buf.iResolution.y - in.pos.y);
    float4 fragColor = float4(0.0, 0.0, 0.0, 1.0);
    mainImage(fragColor, fragCoord{', ' + main_args if main_args else ''});
    return float4(clamp(fragColor.rgb, 0.0, 1.0), 1.0);
}}
"""
    )
    return msl, fields


def _collect_preset_globals(src):
    """Collect top-level mutable variable declarations into (type, name) list and remove their top-level lines."""
    var_types = {"float", "float1", "float2", "float3", "float4", "int"}
    out = []
    globals_found = []
    depth = 0
    for line in src.splitlines(True):
        ld = depth
        if not line.lstrip().startswith("#"):
            depth += line.count("{") - line.count("}")
        st = line.strip()
        if ld == 0 and st.endswith(";") and "{" not in st and "}" not in st and not st.startswith("#"):
            # Match simple non-array top-level variable declarations (with optional initializer)
            m = re.match(r"^(?:const\s+|static\s+)?(float1|float2|float3|float4|float|vec2|vec3|vec4|int)\s+([^;]+);$", st)
            if m and "=" not in st.split(",")[0] or (m and re.match(r"^(?:float|int)", st)):
                if m:
                    mt, rest = m.group(1), m.group(2)
                    parts = [p.split("=")[0].strip() for p in rest.split(",")]
                    if all(re.match(r"^[A-Za-z_]\w*$", p) for p in parts):
                        for nm in parts:
                            globals_found.append((mt, nm))
                        out.append("\n")
                        continue
        out.append(line)
    seen_g = set()
    dedup = []
    builtin_names = {"zoom","zoomexp","rot","warp","cx","cy","dx","dy","sx","sy","decay","gamma","time","fps","frame","progress",
                      "bass","mid","treb","vol","bass_att","mid_att","treb_att","vol_att","x","y","rad","ang","monitor"} | {f"q{i}" for i in range(1,33)}
    for mt, nm in globals_found:
        if nm in builtin_names or nm.startswith(("texsize_", "sampler")):
            continue
        if nm not in seen_g:
            seen_g.add(nm)
            dedup.append((mt, nm))
    return "".join(out), dedup


def _map_2arg_atan(src):
    out = []
    i = 0
    n = len(src)
    ident_re = re.compile(r"[A-Za-z_]\w*")
    while i < n:
        m = ident_re.match(src, i)
        if not m:
            out.append(src[i]); i += 1; continue
        word = m.group(0)
        j = m.end()
        while j < n and src[j].isspace(): j += 1
        if word == "atan" and j < n and src[j] == "(":
            cp = _match_pair(src, j, "(", ")")
            if cp != -1:
                inner = _map_2arg_atan(src[j + 1:cp])
                # Count top-level commas inside inner
                d = 0; commas = 0
                for ch in inner:
                    if ch == "(": d += 1
                    elif ch == ")": d -= 1
                    elif ch == "," and d == 0: commas += 1
                fn = "atan2" if commas == 1 else "atan"
                out.append(fn + "(" + inner + ")")
                i = cp + 1
                continue
        out.append(word)
        i = m.end()
    return "".join(out)


def _prepend_arg_calls(code, mapping, first_arg):
    out = []
    i = 0
    n = len(code)
    ident_re = re.compile(r"[A-Za-z_]\w*")
    while i < n:
        m = ident_re.match(code, i)
        if not m:
            out.append(code[i]); i += 1; continue
        word = m.group(0)
        j = m.end()
        while j < n and code[j].isspace(): j += 1
        if word in mapping and j < n and code[j] == "(":
            cp = _match_pair(code, j, "(", ")")
            if cp != -1:
                inner_raw = code[j + 1:cp]
                inner_new = _prepend_arg_calls(inner_raw, mapping, first_arg).strip()
                out.append(f"{mapping[word]}({first_arg}" + (", " + inner_new if inner_new else "") + ")")
                i = cp + 1
                continue
        out.append(word)
        i = m.end()
    return "".join(out)


def _rename_pure_calls(code, mapping):
    out = []
    i = 0
    n = len(code)
    ident_re = re.compile(r"[A-Za-z_][A-Za-z_0-9]*")
    while i < n:
        m = ident_re.match(code, i)
        if not m:
            out.append(code[i])
            i += 1
            continue
        word = m.group(0)
        j = m.end()
        while j < n and code[j].isspace(): j += 1
        if word in mapping and j < n and code[j] == "(":
            cp = _match_pair(code, j, "(", ")")
            k = cp + 1 if cp != -1 else n
            while k < n and code[k].isspace(): k += 1
            if k < n and code[k] == "{":
                # Preserve definition name rename too
                out.append(mapping[word])
            else:
                out.append(mapping[word])
            i = m.end()
            continue
        out.append(word)
        i = m.end()
    return "".join(out)


MSL_HELPERS = """
inline float max(int a, float b) { return max((float)a, b); }
inline float max(float a, int b) { return max(a, (float)b); }
inline float min(int a, float b) { return min((float)a, b); }
inline float min(float a, int b) { return min(a, (float)b); }
inline float pow(int a, int b) { return metal::pow((float)a, (float)b); }
inline float pow(int a, float b) { return metal::pow((float)a, b); }
inline float pow(float a, int b) { return metal::pow(a, (float)b); }
inline float2 clamp(float2 v, float lo, float hi) { return metal::clamp(v, float2(lo), float2(hi)); }
inline float3 clamp(float3 v, float lo, float hi) { return metal::clamp(v, float3(lo), float3(hi)); }
inline float4 clamp(float4 v, float lo, float hi) { return metal::clamp(v, float4(lo), float4(hi)); }
float md_gmod(float x, float y) { return abs(y) > 1e-12 ? x - y * floor(x / y) : 0.0; }
float2 md_gmod(float2 x, float2 y) { return x - y * floor(x / y); }
float3 md_gmod(float3 x, float3 y) { return x - y * floor(x / y); }
float4 md_gmod(float4 x, float4 y) { return x - y * floor(x / y); }
"""


MSL_TEXTURE_IMPLS = """
static float3 md_tex_impl(array<texture2d<float>, 32> ts, int id, float2 uv) {
    constexpr sampler s_rep(address::repeat, filter::linear, mip_filter::none);
    constexpr sampler s_clp(address::clamp_to_edge, filter::linear, mip_filter::none);
    constexpr sampler s_rep_p(address::repeat, filter::nearest, mip_filter::none);
    constexpr sampler s_clp_p(address::clamp_to_edge, filter::nearest, mip_filter::none);
    if (id == 12) return ts[0].sample(s_clp, uv).rgb;   // sampler_fc_main: clamp + bilinear
    if (id == 13) return ts[0].sample(s_rep_p, uv).rgb; // sampler_pw_main: wrap + point
    if (id == 14) return ts[0].sample(s_clp_p, uv).rgb; // sampler_pc_main: clamp + point
    id = clamp(id, 0, 31);
    if (id == 0 || (id >= 2 && id <= 7)) return ts[id].sample(s_rep, uv).rgb;
    return ts[id].sample(s_clp, uv).rgb;
}
static float4 md_tex4_impl(array<texture2d<float>, 32> ts, int id, float2 uv) {
    return float4(md_tex_impl(ts, id, uv), 1.0);
}
static float4 md_tex3d4_impl(array<texture2d<float>, 32> ts, int id, float3 uvw) {
    return float4(md_tex_impl(ts, id, uvw.xy + float2(uvw.z * 0.37, uvw.z * 0.71)), 1.0);
}
static float3 md_tex3d_impl(array<texture2d<float>, 32> ts, int id, float3 uvw) {
    return md_tex_impl(ts, id, uvw.xy + float2(uvw.z * 0.37, uvw.z * 0.71));
}
static float3 md_getblur_impl(array<texture2d<float>, 32> ts, int id, float2 uv) {
    constexpr sampler s_rep(address::repeat, filter::linear, mip_filter::none);
    return ts[clamp(id, 2, 4)].sample(s_rep, uv).rgb;
}
static float3 md_tex_impl(array<texture2d<float>, 32> ts, int id, float3 uv) { return md_tex_impl(ts, id, uv.xy); }
static float3 md_tex_impl(array<texture2d<float>, 32> ts, int id, float4 uv) { return md_tex_impl(ts, id, uv.xy); }
static float4 md_tex4_impl(array<texture2d<float>, 32> ts, int id, float3 uv) { return md_tex4_impl(ts, id, uv.xy); }
static float4 md_tex4_impl(array<texture2d<float>, 32> ts, int id, float4 uv) { return md_tex4_impl(ts, id, uv.xy); }
static float3 md_getblur_impl(array<texture2d<float>, 32> ts, int id, float3 uv) { return md_getblur_impl(ts, id, uv.xy); }
static float3 md_getblur_impl(array<texture2d<float>, 32> ts, int id, float4 uv) { return md_getblur_impl(ts, id, uv.xy); }
static float3 md_sample_warp_prev_impl(array<texture2d<float>, 32> ts, float u, float v, float wrap_flag) {
    constexpr sampler s_rep(address::repeat, filter::linear, mip_filter::none);
    constexpr sampler s_edge(address::clamp_to_edge, filter::linear, mip_filter::none);
    float2 uv = float2(u, v);
    return wrap_flag > 0.5 ? ts[0].sample(s_rep, uv).rgb : ts[0].sample(s_edge, uv).rgb;
}
"""


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("usage: glsl_to_msl.py in.frag out.metal")
    msl, _ = translate(open(sys.argv[1]).read())
    open(sys.argv[2], "w").write(msl)
