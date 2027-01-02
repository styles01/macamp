#include <metal_stdlib>
using namespace metal;

struct MDUniforms {
    float u_p[200];
    float2 u_aspect;
    float2 u_texsize;
    float2 u_seed;
    float4 u_c0;
    float4 u_texsize4;
    float4 rand_frame;
    float4 rand_preset;
    float3 iResolution;
};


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












void mainImage(thread float4& fragColor, float2 fragCoord, constant MDUniforms& md_u, array<texture2d<float>, 32> md_ts) {
    float2 uv_top = float2(fragCoord.x / md_u.iResolution.x, 1.0 - fragCoord.y / md_u.iResolution.y);
    float t = md_u.u_p[0];
    float bass = md_u.u_p[4], mid = md_u.u_p[5], treb = md_u.u_p[6];
#ifdef MD_PASS_WARP
    float2 p = (uv_top - 0.5) * float2(md_u.u_aspect.x, md_u.u_aspect.y);
    float r = length(p), a = atan2(p.y, p.x);
    float folds = 5.0 + floor(3.0 + 3.0 * sin(t * 0.21));
    a = abs(fract(a / 6.2831853 * folds + t * 0.05) - 0.5);
    float zoom = 0.985 - bass * 0.012;
    float2 suv = 0.5 + float2(cos(a * 6.2831853 / folds), sin(a * 6.2831853 / folds)) * r * zoom;
    float3 prev = md_tex_impl(md_ts, 0, suv).rgb * 0.95;
    float ring = smoothstep(0.035, 0.0, abs(r - (0.18 + 0.12 * bass + 0.05 * sin(t * 2.3))));
    float spokes = pow(max(0.0, cos(a * 37.699 + t * 2.0)), 18.0) * smoothstep(0.55, 0.05, r) * (0.5 + mid);
    float3 pal = 0.5 + 0.5 * cos(6.2831853 * (r * 2.4 - t * 0.25 + float3(0.0, 0.33, 0.67)));
    float3 col = prev + pal * (ring * 0.8 + spokes * 0.35) * (0.7 + bass * 0.5);
    fragColor = float4(clamp(col, 0.0, 1.0), 1.0);
#else
    float3 c = md_tex_impl(md_ts, 0, uv_top).rgb;
    c = 1.0 - exp(-c * (1.35 + md_u.u_p[73] * 0.2));
    fragColor = float4(c, 1.0);
#endif
}
struct MDVSOut { float4 pos [[position]]; };
vertex MDVSOut md_vs(uint vid [[vertex_id]]) {
    MDVSOut o;
    float2 p = float2((vid << 1u) & 2u, vid & 2u);
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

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
    texture2d<float> t30 [[texture(30)]], texture2d<float> t31 [[texture(31)]]) {
    constant MDUniforms& md_u = md_u_buf;
    array<texture2d<float>, 32> md_ts = { t0, t1, t2, t3, t4, t5, t6, t7, t8, t9, t10, t11, t12, t13, t14, t15, t16, t17, t18, t19, t20, t21, t22, t23, t24, t25, t26, t27, t28, t29, t30, t31 };
    float2 fragCoord = float2(in.pos.x, md_u_buf.iResolution.y - in.pos.y);
    float4 fragColor = float4(0.0, 0.0, 0.0, 1.0);
    mainImage(fragColor, fragCoord, md_u, md_ts);
    return float4(clamp(fragColor.rgb, 0.0, 1.0), 1.0);
}
