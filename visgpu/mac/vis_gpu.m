#import "vis_gpu.h"
#include "eel_vm.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <CoreServices/CoreServices.h>
#import <AppKit/AppKit.h>

#include <math.h>
#include <stdlib.h>
#include <string.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-property-implementation"

/* ---------------- Uniform layout descriptor ---------------- */

typedef struct UField {
    char name[64];
    char type[24];
    int count;      // 0 scalar, >0 array length
    uint32_t offset;
    uint32_t size;
} UField;

static uint32_t align_up(uint32_t v, uint32_t a) {
    return a ? ((v + a - 1u) / a) * a : v;
}

static void type_size_align(const char* t, uint32_t* sz, uint32_t* al) {
    if (!strcmp(t, "float2")) { *sz = 8; *al = 8; return; }
    if (!strcmp(t, "float3")) { *sz = 16; *al = 16; return; }
    if (!strcmp(t, "float4")) { *sz = 16; *al = 16; return; }
    if (!strcmp(t, "float2x2")) { *sz = 16; *al = 8; return; }
    if (!strcmp(t, "float3x3")) { *sz = 48; *al = 16; return; }
    *sz = 4; *al = 4; // float, int, bool
}

/* ---------------- Engine ---------------- */

typedef struct CustomProgSet {
    EelVM* vm;
    EelProgram* pf;
    EelProgram* pp;
    NSDictionary* cfg;
    char pfSrc[8]; // unused placeholder
    BOOL pfUsesInstance;
} CustomProgSet;

@interface MVGShaderPair : NSObject {
@public
    CustomProgSet shapeSets[4];
    int nShapes;
    CustomProgSet waveSets[4];
    int nWaves;
}
@property (nonatomic, strong) id<MTLRenderPipelineState> warpPSO;
@property (nonatomic, strong) id<MTLRenderPipelineState> compPSO;
@property (nonatomic, strong) id<MTLRenderPipelineState> rawPSO;
@property (nonatomic, strong) NSDictionary* meta;
@property (nonatomic, assign) EelVM* vm;
@property (nonatomic, assign) EelProgram* initProg;
@property (nonatomic, assign) EelProgram* pfProg;
@property (nonatomic, strong) NSMutableDictionary* uSlots; // field name -> NSValue range or offset map
@property (nonatomic, assign) UField* fields;
@property (nonatomic, assign) int nfields;
@property (nonatomic, assign) uint32_t structSize;
@property (nonatomic, strong) NSMutableData* ubuf;
@property (nonatomic, assign) double presetTime;
@property (nonatomic, assign) uint64_t presetFrame;
@property (nonatomic, assign) BOOL initDone;
@end

@implementation MVGShaderPair
- (void)dealloc {
    if (_vm) eel_vm_destroy(_vm);
    if (_initProg) eel_program_free(_initProg);
    if (_pfProg) eel_program_free(_pfProg);
    free(_fields);
    for (int i = 0; i < 4; i++) {
        if (shapeSets[i].vm) eel_vm_destroy(shapeSets[i].vm);
        if (shapeSets[i].pf) eel_program_free(shapeSets[i].pf);
        if (shapeSets[i].pp) eel_program_free(shapeSets[i].pp);
        if (waveSets[i].vm) eel_vm_destroy(waveSets[i].vm);
        if (waveSets[i].pf) eel_program_free(waveSets[i].pf);
        if (waveSets[i].pp) eel_program_free(waveSets[i].pp);
    }
}
@end

@interface MVGEngine : NSObject {
@public
    id<MTLTexture> fb[2];
    float waveSamples[256];
    float audioBands[12];
    float attState[4];
    float leftWave[256];
    float rightWave[256];
    float stereoSpecL[128];
    float stereoSpecR[128];
}
@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) id<MTLCommandQueue> queue;
@property (nonatomic, assign) uint32_t width;
@property (nonatomic, assign) uint32_t height;
@property (nonatomic, assign) int curFB;
@property (nonatomic, strong) id<MTLTexture> blur1;
@property (nonatomic, strong) id<MTLTexture> blur2;
@property (nonatomic, strong) id<MTLTexture> blur3;
@property (nonatomic, strong) id<MTLTexture> outputTex;
@property (nonatomic, strong) id<MTLTexture> noiseLQ;
@property (nonatomic, strong) id<MTLTexture> noiseMQ;
@property (nonatomic, strong) id<MTLTexture> noiseHQ;
@property (nonatomic, strong) id<MTLTexture> audioTex;
@property (nonatomic, strong) id<MTLRenderPipelineState> blurPSO;
@property (nonatomic, strong) id<MTLRenderPipelineState> wavePSO;
@property (nonatomic, strong) id<MTLRenderPipelineState> geoPSOAlpha;
@property (nonatomic, strong) id<MTLRenderPipelineState> geoPSOAdd;
@property (nonatomic, strong) id<MTLRenderPipelineState> seedPSO;
@property (nonatomic, strong) id<MTLRenderPipelineState> fallbackCompPSO;
@property (nonatomic, strong) NSMutableArray<NSString*>* presetPaths;
@property (nonatomic, strong) NSMutableArray<NSString*>* presetNames;
@property (nonatomic, strong) NSMutableDictionary<NSNumber*, NSNumber*>* handleByIx;
@property (nonatomic, assign) int needsSeed;
@property (nonatomic, strong) id<MTLTexture> transTex;
@property (nonatomic, strong) id<MTLRenderPipelineState> snapshotPSO;
@property (nonatomic, strong) id<MTLRenderPipelineState> fadePSO;
@property (nonatomic, assign) int crossfading;
@property (nonatomic, assign) double transElapsed;
@property (nonatomic, assign) double transDuration;
@property (nonatomic, strong) NSMutableDictionary* shaders; // NSNumber handle -> MVGShaderPair
@property (nonatomic, assign) uint64_t nextHandle;
@property (nonatomic, assign) int waveCount;
@property (nonatomic, assign) double timeAccum;
@property (nonatomic, assign) int overlaysEnabled;
@end

static NSString* const kBlurMSL = @""
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct VOut { float4 pos [[position]]; float2 uv; };\n"
"vertex VOut b_vs(uint vid [[vertex_id]]) {\n"
"    VOut o;\n"
"    float2 p = float2((vid << 1u) & 2u, vid & 2u);\n"
"    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);\n"
"    o.uv = float2(p.x, 1.0 - p.y);\n"
"    return o;\n"
"}\n"
"fragment float4 b_fs(VOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {\n"
"    constexpr sampler s(address::clamp_to_edge, filter::linear);\n"
"    float2 t = 1.0 / float2(src.get_width(), src.get_height());\n"
"    float4 c = src.sample(s, in.uv) * 0.25;\n"
"    c += src.sample(s, in.uv + float2(t.x * 1.5, 0)) * 0.125;\n"
"    c += src.sample(s, in.uv - float2(t.x * 1.5, 0)) * 0.125;\n"
"    c += src.sample(s, in.uv + float2(0, t.y * 1.5)) * 0.125;\n"
"    c += src.sample(s, in.uv - float2(0, t.y * 1.5)) * 0.125;\n"
"    return c;\n"
"}\n"
"\n"
"// Wave overlay: draws MilkDrop waveform polyline from uniform array of 128 float4 (x, y, r, unused) in top-left UV space.\n"
"struct WaveU {\n"
"    float4 pts[128];\n"
"    float4 color;     // rgb, alpha\n"
"    float thickness;\n"
"    int dots;\n"
"    int count;\n"
"    int additive;\n"
"};\n"
"fragment float4 w_fs(VOut in [[stage_in]], constant WaveU& W [[buffer(0)]]) {\n"
"    float2 p = float2(in.uv.x, 1.0 - in.uv.y); // convert to bottom-left screen uv? W pts already bottom-left uv (y up)\n"
"    float dmin = 100.0;\n"
"    int n = min(W.count, 128);\n"
"    for (int i = 0; i < n - 1; i++) {\n"
"        float2 a = W.pts[i].xy;\n"
"        float2 b = W.pts[i+1].xy;\n"
"        float2 ab = b - a;\n"
"        float t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-8), 0.0, 1.0);\n"
"        float d = length(p - (a + ab * t));\n"
"        dmin = min(dmin, d);\n"
"    }\n"
"    if (n > 0) dmin = min(dmin, 100.0);\n"
"    float th = max(W.thickness, 0.0015);\n"
"    float glow = exp(-dmin * dmin / (th * th * 6.0)) * 0.55;\n"
"    float core = smoothstep(th * 1.4, th * 0.35, dmin);\n"
"    float amp = (core + glow) * W.color.a;\n"
"    return float4(W.color.rgb * amp, amp);\n"
"}\n"
"";


static NSString* const kGeoMSL = @""
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct GVert {\n"
"    float2 pos;      // NDC (x right, y up)\n"
"    float4 col;      // premultiplied or straight color\n"
"    float2 uv;       // top-left UV for texture sampling\n"
"    float useTex;\n"
"};\n"
"struct GVO {\n"
"    float4 pos [[position]];\n"
"    float4 col;\n"
"    float2 uv;\n"
"    float useTex;\n"
"};\n"
"vertex GVO g_vs(uint vid [[vertex_id]], constant GVert* verts [[buffer(0)]]) {\n"
"    GVert v = verts[vid];\n"
"    GVO o;\n"
"    o.pos = float4(v.pos, 0.0, 1.0);\n"
"    o.col = v.col;\n"
"    o.uv = v.uv;\n"
"    o.useTex = v.useTex;\n"
"    return o;\n"
"}\n"
"fragment float4 g_fs(GVO in [[stage_in]], texture2d<float> src [[texture(0)]]) {\n"
"    constexpr sampler s(address::clamp_to_edge, filter::linear);\n"
"    float4 c = in.col;\n"
"    if (in.useTex > 0.5) {\n"
"        float3 tx = src.sample(s, in.uv).rgb;\n"
"        // Textured shape: blend texture modulated by tint and alpha\n"
"        float3 mixed = mix(tx, tx * (0.4 + 1.6 * c.rgb), 0.65);\n"
"        c.rgb = mixed;\n"
"    }\n"
"    return c;\n"
"}\n"
"";


static NSString* const kSeedMSL = @""
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct SVO { float4 pos [[position]]; float2 uv; };\n"
"vertex SVO s_vs(uint vid [[vertex_id]]) {\n"
"    SVO o; float2 p = float2((vid << 1u) & 2u, vid & 2u);\n"
"    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);\n"
"    o.uv = float2(p.x, 1.0 - p.y);\n"
"    return o;\n"
"}\n"
"fragment float4 s_fs(SVO in [[stage_in]], texture2d<float> nz [[texture(0)]]) {\n"
"    constexpr sampler s(address::repeat, filter::linear);\n"
"    float r = nz.sample(s, in.uv * 11.0).r;\n"
"    float g = nz.sample(s, in.uv * 13.0 + float2(0.31, 0.17)).r;\n"
"    float b = nz.sample(s, in.uv * 17.0 + float2(0.63, 0.51)).r;\n"
"    float2 c = (in.uv - 0.5) * 2.0;\n"
"    float fall = exp(-dot(c, c) * 1.8);\n"
"    return float4(float3(r, g, b) * 0.42 * fall + 0.015, 1.0);\n"
"}\n"
"";

static NSString* const kPostBlurMSL = @"\n"; // blur pipeline included in kBlurMSL below b_fs? Use b_vs/b_fs


static NSString* const kFallbackCompMSL = @""
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct FbV { float4 pos [[position]]; };\n"
"vertex FbV fb_vs(uint vid [[vertex_id]]) {\n"
"    FbV o; float2 p = float2((vid << 1u) & 2u, vid & 2u);\n"
"    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);\n"
"    return o;\n"
"}\n"
"fragment float4 fb_fs(FbV in [[stage_in]], constant float* up [[buffer(0)]], texture2d<float> t0 [[texture(0)]]) {\n"
"    constexpr sampler s(address::clamp_to_edge, filter::linear);\n"
"    float2 dims = float2(t0.get_width(), t0.get_height());\n"
"    float2 uv = in.pos.xy / dims;\n"
"    float gamma = up[73] > 0.01 ? up[73] : 1.0;\n"
"    float3 col = t0.sample(s, uv).rgb * gamma;\n"
"    return float4(clamp(col, 0.0, 1.0), 1.0);\n"
"}\n"
"";

static NSString* const kCrossMSL =
    @"#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct CVO { float4 pos [[position]]; };\n"
    "vertex CVO c_vs(uint vid [[vertex_id]]) {\n"
    "    CVO o; float2 p = float2((vid << 1u) & 2u, vid & 2u);\n"
    "    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);\n"
    "    return o;\n"
    "}\n"
    "fragment float4 c_copy_fs(CVO in [[stage_in]], texture2d<float> src [[texture(0)]]) {\n"
    "    constexpr sampler s(address::clamp_to_edge, filter::linear);\n"
    "    float2 uv = in.pos.xy / float2(src.get_width(), src.get_height());\n"
    "    return float4(src.sample(s, uv).rgb, 1.0);\n"
    "}\n"
    "fragment float4 c_fade_fs(CVO in [[stage_in]], constant float& alpha [[buffer(0)]], texture2d<float> src [[texture(0)]]) {\n"
    "    constexpr sampler s(address::clamp_to_edge, filter::linear);\n"
    "    float2 uv = in.pos.xy / float2(src.get_width(), src.get_height());\n"
    "    float4 c = src.sample(s, uv);\n"
    "    return float4(c.rgb * alpha, alpha); // premultiplied alpha: blends prev*alpha + new*(1-alpha)\n"
    "}\n";

@implementation MVGEngine

- (id<MTLTexture>)makeTexW:(uint32_t)w h:(uint32_t)h fmt:(MTLPixelFormat)fmt storage:(MTLStorageMode)st {
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    d.storageMode = st;
    return [self.device newTextureWithDescriptor:d];
}

- (void)allocTargets {
    self->fb[0] = [self makeTexW:self.width h:self.height fmt:MTLPixelFormatRGBA16Float storage:MTLStorageModePrivate];
    self->fb[1] = [self makeTexW:self.width h:self.height fmt:MTLPixelFormatRGBA16Float storage:MTLStorageModePrivate];
    self.blur1 = [self makeTexW:MAX(1u, self.width/2u) h:MAX(1u, self.height/2u) fmt:MTLPixelFormatRGBA16Float storage:MTLStorageModePrivate];
    self.blur2 = [self makeTexW:MAX(1u, self.width/4u) h:MAX(1u, self.height/4u) fmt:MTLPixelFormatRGBA16Float storage:MTLStorageModePrivate];
    self.blur3 = [self makeTexW:MAX(1u, self.width/8u) h:MAX(1u, self.height/8u) fmt:MTLPixelFormatRGBA16Float storage:MTLStorageModePrivate];
    self.outputTex = [self makeTexW:self.width h:self.height fmt:MTLPixelFormatBGRA8Unorm storage:MTLStorageModeShared];
    self.transTex = [self makeTexW:self.width h:self.height fmt:MTLPixelFormatBGRA8Unorm storage:MTLStorageModeShared];
}

- (id<MTLTexture>)makeNoiseTex:(uint32_t)size seed:(uint32_t)seed {
    NSMutableData* data = [NSMutableData dataWithLength:size * size * 4];
    uint8_t* px = (uint8_t*)data.mutableBytes;
    uint32_t state = seed ? seed : 1;
    for (uint32_t y = 0; y < size; y++) {
        for (uint32_t x = 0; x < size; x++) {
            // Smooth tileable value noise via multi-scale sin hash blend + fine random
            state = state * 1664525u + 1013904223u;
            float r = (float)((state >> 8) & 0xFFFFu) / 65535.0f;
            float u = (float)x / size, v = (float)y / size;
            float s = 0.5f + 0.25f * sinf(u * 6.2831853f * 3.0f + v * 3.14159f) + 0.25f * cosf(v * 6.2831853f * 5.0f - u * 3.14159f);
            float n = (r * 0.55f + s * 0.45f);
            uint8_t b = (uint8_t)fminf(255.0f, fmaxf(0.0f, n * 255.0f));
            uint32_t i = (y * size + x) * 4;
            px[i] = b; px[i+1] = b; px[i+2] = b; px[i+3] = 255;
        }
    }
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:size height:size mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [self.device newTextureWithDescriptor:d];
    [tex replaceRegion:MTLRegionMake2D(0, 0, size, size) mipmapLevel:0 withBytes:px bytesPerRow:size * 4];
    return tex;
}

- (BOOL)buildHelperPipelines {
    NSError* err = nil;
    NSString* fullSrc = [NSString stringWithFormat:@"%@", kBlurMSL];
    // Add vertex shader for wave pass (reuse b_vs)
    id<MTLLibrary> lib = [self.device newLibraryWithSource:fullSrc options:nil error:&err];
    if (!lib) {
        NSLog(@"vis_gpu blur lib error: %@", err.localizedDescription);
        fprintf(stderr, "vis_gpu blur lib error: %s\n", err.localizedDescription.UTF8String);
        return NO;
    }
    id<MTLFunction> bvs = [lib newFunctionWithName:@"b_vs"];
    id<MTLFunction> bfs = [lib newFunctionWithName:@"b_fs"];
    id<MTLFunction> wfs = [lib newFunctionWithName:@"w_fs"];
    if (!bvs || !bfs || !wfs) { NSLog(@"vis_gpu blur/wave functions missing: bvs=%p bfs=%p wfs=%p", bvs, bfs, wfs); return NO; }

    MTLRenderPipelineDescriptor* bd = [[MTLRenderPipelineDescriptor alloc] init];
    bd.vertexFunction = bvs;
    bd.fragmentFunction = bfs;
    bd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Float;
    self.blurPSO = [self.device newRenderPipelineStateWithDescriptor:bd error:&err];
    if (!self.blurPSO) { NSLog(@"blurPSO err %@", err); return NO; }

    MTLRenderPipelineDescriptor* wd = [[MTLRenderPipelineDescriptor alloc] init];
    wd.vertexFunction = bvs;
    wd.fragmentFunction = wfs;
    wd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Float;
    wd.colorAttachments[0].blendingEnabled = YES;
    wd.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    wd.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    wd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    wd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOne;
    wd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    wd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
    self.wavePSO = [self.device newRenderPipelineStateWithDescriptor:wd error:&err];
    if (!self.wavePSO) { NSLog(@"wavePSO err %@", err); return NO; }

    id<MTLLibrary> glib = [self.device newLibraryWithSource:kGeoMSL options:nil error:&err];
    if (glib) {
        id<MTLFunction> gvs = [glib newFunctionWithName:@"g_vs"];
        id<MTLFunction> gfs = [glib newFunctionWithName:@"g_fs"];
        if (!gvs || !gfs) { fprintf(stderr, "vis_gpu geo functions missing\n"); return NO; }
        MTLRenderPipelineDescriptor* ga = [[MTLRenderPipelineDescriptor alloc] init];
        ga.vertexFunction = gvs;
        ga.fragmentFunction = gfs;
        ga.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Float;
        ga.colorAttachments[0].blendingEnabled = YES;
        ga.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
        ga.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
        ga.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        ga.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        ga.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
        ga.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        self.geoPSOAlpha = [self.device newRenderPipelineStateWithDescriptor:ga error:&err];

        MTLRenderPipelineDescriptor* gadd = [ga copy];
        gadd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        gadd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOne;
        gadd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
        gadd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
        self.geoPSOAdd = [self.device newRenderPipelineStateWithDescriptor:gadd error:&err];
    }
    {
        id<MTLLibrary> slib = [self.device newLibraryWithSource:kSeedMSL options:nil error:&err];
        if (slib && [slib newFunctionWithName:@"s_vs"] && [slib newFunctionWithName:@"s_fs"]) {
            MTLRenderPipelineDescriptor* sd = [[MTLRenderPipelineDescriptor alloc] init];
            sd.vertexFunction = [slib newFunctionWithName:@"s_vs"];
            sd.fragmentFunction = [slib newFunctionWithName:@"s_fs"];
            sd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Float;
            self.seedPSO = [self.device newRenderPipelineStateWithDescriptor:sd error:&err];
        }
    }

    // Audio texture 256x1 RGBA16Float (R=wave, G=spectrum band)
    MTLTextureDescriptor* ad = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:256 height:1 mipmapped:NO];
    ad.usage = MTLTextureUsageShaderRead;
    ad.storageMode = MTLStorageModeShared;
    self.audioTex = [self.device newTextureWithDescriptor:ad];
    self.noiseLQ = [self makeNoiseTex:64 seed:11];
    self.noiseMQ = [self makeNoiseTex:128 seed:23];
    self.noiseHQ = [self makeNoiseTex:256 seed:37];
    {
        id<MTLLibrary> flib = [self.device newLibraryWithSource:kFallbackCompMSL options:nil error:&err];
        if (flib && [flib newFunctionWithName:@"fb_vs"] && [flib newFunctionWithName:@"fb_fs"]) {
            MTLRenderPipelineDescriptor* fd = [[MTLRenderPipelineDescriptor alloc] init];
            fd.vertexFunction = [flib newFunctionWithName:@"fb_vs"];
            fd.fragmentFunction = [flib newFunctionWithName:@"fb_fs"];
            fd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
            self.fallbackCompPSO = [self.device newRenderPipelineStateWithDescriptor:fd error:&err];
        }
    }
    self.handleByIx = [NSMutableDictionary dictionary];
    self.presetPaths = [NSMutableArray array];
    self.presetNames = [NSMutableArray array];
    {
        id<MTLLibrary> clib = [self.device newLibraryWithSource:kCrossMSL options:nil error:&err];
        if (clib) {
            id<MTLFunction> cvs = [clib newFunctionWithName:@"c_vs"];
            id<MTLFunction> ccfs = [clib newFunctionWithName:@"c_copy_fs"];
            id<MTLFunction> cfss = [clib newFunctionWithName:@"c_fade_fs"];
            if (cvs && ccfs && cfss) {
                MTLRenderPipelineDescriptor* cpd = [[MTLRenderPipelineDescriptor alloc] init];
                cpd.vertexFunction = cvs; cpd.fragmentFunction = ccfs;
                cpd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
                self.snapshotPSO = [self.device newRenderPipelineStateWithDescriptor:cpd error:&err];

                MTLRenderPipelineDescriptor* fpd = [[MTLRenderPipelineDescriptor alloc] init];
                fpd.vertexFunction = cvs; fpd.fragmentFunction = cfss;
                fpd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
                fpd.colorAttachments[0].blendingEnabled = YES;
                fpd.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
                fpd.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
                fpd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
                fpd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
                fpd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
                fpd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
                self.fadePSO = [self.device newRenderPipelineStateWithDescriptor:fpd error:&err];
            }
        }
    }
    self.curFB = 0;
    self.needsSeed = 1;
    self.crossfading = 0;
    return YES;
}
@end

/* ---------------- Field parsing & packing ---------------- */

static UField* parse_uniform_fields(NSString* src, int* out_count, uint32_t* out_size) {
    NSRange r = [src rangeOfString:@"struct MDUniforms {"];
    if (r.location == NSNotFound) { *out_count = 0; *out_size = 16; return NULL; }
    NSUInteger start = NSMaxRange(r);
    NSRange endR = [src rangeOfString:@"};" options:0 range:NSMakeRange(start, src.length - start)];
    if (endR.location == NSNotFound) { *out_count = 0; *out_size = 16; return NULL; }
    NSString* body = [src substringWithRange:NSMakeRange(start, endR.location - start)];
    NSArray<NSString*>* lines = [body componentsSeparatedByString:@"\n"];
    UField* fields = (UField*)calloc(lines.count, sizeof(UField));
    int n = 0;
    uint32_t off = 0;
    NSCharacterSet* ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (NSString* raw in lines) {
        NSString* l = [raw stringByTrimmingCharactersInSet:ws];
        if (l.length == 0 || ![l hasSuffix:@";"]) continue;
        l = [l substringToIndex:l.length - 1]; // drop ';'
        // Expected format: `float u_p[200]` or `float2 u_aspect` or `int iFrame`
        NSString* type = nil;
        NSString* rest = nil;
        NSRange sp = [l rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
        if (sp.location == NSNotFound) continue;
        type = [l substringToIndex:sp.location];
        rest = [[l substringFromIndex:sp.location] stringByTrimmingCharactersInSet:ws];
        int count = 0;
        NSRange br = [rest rangeOfString:@"["];
        if (br.location != NSNotFound) {
            NSString* numStr = [[rest substringFromIndex:br.location + 1] componentsSeparatedByString:@"]"][0];
            count = MAX(1, numStr.intValue);
            rest = [[rest substringToIndex:br.location] stringByTrimmingCharactersInSet:ws];
        }
        uint32_t sz = 4, al = 4;
        type_size_align(type.UTF8String, &sz, &al);
        uint32_t stride = sz;
        uint32_t tot = count > 0 ? stride * (uint32_t)count : sz;
        uint32_t falign = count > 0 && sz == 4 ? 4 : al;
        off = align_up(off, falign);
        fields[n].offset = off;
        fields[n].size = tot;
        fields[n].count = count;
        strncpy(fields[n].type, type.UTF8String, 23);
        strncpy(fields[n].name, rest.UTF8String, 63);
        off += tot;
        n++;
    }
    *out_count = n;
    *out_size = align_up(off, 16);
    return fields;
}

static UField* find_field(MVGShaderPair* sh, const char* name) {
    for (int i = 0; i < sh.nfields; i++) {
        if (strcmp(sh.fields[i].name, name) == 0) return &sh.fields[i];
    }
    return NULL;
}

static void set_float_arr(MVGShaderPair* sh, const char* name, const float* vals, int n) {
    UField* f = find_field(sh, name);
    if (!f || f->offset + f->size > sh.ubuf.length) return;
    uint8_t* dst = (uint8_t*)sh.ubuf.mutableBytes + f->offset;
    uint32_t elem = (strcmp(f->type, "float3") == 0 || strcmp(f->type, "float4") == 0) ? 16 : (strcmp(f->type, "float2") == 0 ? 8 : 4);
    int maxn = (int)(f->size / elem);
    if (n > maxn) n = maxn;
    for (int i = 0; i < n; i++) {
        if (elem == 4) ((float*)dst)[i] = vals[i];
        else if (elem == 8) ((float*)dst)[i * 2] = vals[i]; // used mainly scalar arrays
    }
}

static void set_u_p(MVGShaderPair* sh, int idx, float v) {
    UField* f = find_field(sh, "u_p");
    if (!f || idx < 0 || (uint32_t)idx >= (uint32_t)f->count) return;
    ((float*)((uint8_t*)sh.ubuf.mutableBytes + f->offset))[idx] = v;
}

static void set_vec2_field(MVGShaderPair* sh, const char* name, float a, float b) {
    UField* f = find_field(sh, name);
    if (!f || f->size < 8) return;
    float* d = (float*)((uint8_t*)sh.ubuf.mutableBytes + f->offset);
    d[0] = a; d[1] = b;
}
static void set_vec4_field(MVGShaderPair* sh, const char* name, float a, float b, float c, float d) {
    UField* f = find_field(sh, name);
    if (!f || f->size < 16) return;
    float* p = (float*)((uint8_t*)sh.ubuf.mutableBytes + f->offset);
    p[0] = a; p[1] = b; p[2] = c; p[3] = d;
}
static void set_vec3_field(MVGShaderPair* sh, const char* name, float a, float b, float c) {
    set_vec4_field(sh, name, a, b, c, 0.0f);
}
static void set_float_field(MVGShaderPair* sh, const char* name, float a) {
    set_float_arr(sh, name, &a, 1);
}

/* ---------------- Render helpers ---------------- */

static void encode_pass(id<MTLCommandBuffer> cmd, id<MTLRenderPipelineState> pso, id<MTLTexture> dst,
                        MTLLoadAction loadAction, uint64_t* texHandles, uint32_t texCount,
                        void* uniformBytes, uint32_t uniformSize) {
    MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = dst;
    rpd.colorAttachments[0].loadAction = loadAction;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:pso];
    if (uniformBytes && uniformSize > 0) {
        [enc setFragmentBytes:uniformBytes length:uniformSize atIndex:0];
        // Also bind uniform buffer at vertex index 0 harmlessly? Only fragment needs it.
    }
    for (uint32_t i = 0; i < texCount && i < 32; i++) {
        if (texHandles && texHandles[i]) {
            id<MTLTexture> t = (__bridge id<MTLTexture>)(void*)(uintptr_t)texHandles[i];
            if (t) [enc setFragmentTexture:t atIndex:i];
        }
    }
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
}

/* ---------------- C API ---------------- */

void* mvg_engine_create(uint32_t width, uint32_t height) {
    @autoreleasepool {
        MVGEngine* e = [[MVGEngine alloc] init];
        e.device = MTLCreateSystemDefaultDevice();
        if (!e.device) return NULL;
        e.queue = [e.device newCommandQueue];
        e.width = MAX(16u, width);
        e.height = MAX(16u, height);
        e.nextHandle = 1;
        e.overlaysEnabled = 1;
        e.waveCount = 128;
        e->audioBands[2] = 1.0f; // vol_att
        [e allocTargets];
        if (![e buildHelperPipelines]) return NULL;
        return (void*)(__bridge_retained void*)e;
    }
}

void mvg_engine_destroy(void* eng) {
    if (!eng) return;
    MVGEngine* e = (__bridge_transfer MVGEngine*)eng;
    e.shaders = nil;
    e->fb[0] = nil; e->fb[1] = nil; e.outputTex = nil;
}

int mvg_engine_resize(void* eng, uint32_t width, uint32_t height) {
    if (!eng || width < 16 || height < 16 || width > 8192 || height > 8192) return 0;
    MVGEngine* e = (__bridge MVGEngine*)eng;
    e.width = width; e.height = height;
    [e allocTargets];
    e.needsSeed = 1;
    return 1;
}

uint32_t mvg_engine_width(void* eng) { return eng ? ((__bridge MVGEngine*)eng).width : 0; }
uint32_t mvg_engine_height(void* eng) { return eng ? ((__bridge MVGEngine*)eng).height : 0; }

uint64_t mvg_output_texture_handle(void* eng) {
    if (!eng) return 0;
    MVGEngine* e = (__bridge MVGEngine*)eng;
    return (uint64_t)(__bridge void*)e.outputTex;
}

static void set_tex_inputs(uint64_t outHandles[32], id<MTLTexture> mainTex, MVGEngine* e) {
    for (int i = 0; i < 32; i++) outHandles[i] = 0;
    outHandles[0] = (uint64_t)(__bridge void*)mainTex; // iChannel0 / sampler_main
    outHandles[1] = (uint64_t)(__bridge void*)e.audioTex;
    outHandles[2] = (uint64_t)(__bridge void*)e.blur1;
    outHandles[3] = (uint64_t)(__bridge void*)e.blur2;
    outHandles[4] = (uint64_t)(__bridge void*)e.blur3;
    outHandles[5] = (uint64_t)(__bridge void*)e.noiseLQ;
    outHandles[6] = (uint64_t)(__bridge void*)e.noiseMQ;
    outHandles[7] = (uint64_t)(__bridge void*)e.noiseHQ;
    for (int i = 8; i < 16; i++) outHandles[i] = (uint64_t)(__bridge void*)e.noiseLQ;
    // Fill unused image texture IDs (16..31) with noise HQ so md_tex never samples nil -> nil texture returns (0,0,0,1) anyway, better bind noise:
    for (int i = 16; i < 32; i++) outHandles[i] = (uint64_t)(__bridge void*)e.noiseHQ;
}

static void render_simple_blur(MVGEngine* e, id<MTLCommandBuffer> cmd, id<MTLTexture> src, id<MTLTexture> dst) {
    MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = dst;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:e.blurPSO];
    [enc setFragmentTexture:src atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
}

typedef struct GVert {
    float px, py;
    float r, g, b, a;
    float u, v;
    float useTex;
} GVert;

typedef struct GeoBatch {
    GVert* v;
    size_t count;
    size_t cap;
} GeoBatch;

static void gb_init(GeoBatch* b) {
    b->cap = 65536;
    b->v = (GVert*)malloc(b->cap * sizeof(GVert));
    b->count = 0;
}
static void gb_free(GeoBatch* b) { free(b->v); b->v = NULL; b->count = 0; }

static void gb_push(GeoBatch* b, float px, float py, float r, float g, float bl, float a, float u, float v, float useTex) {
    if (b->count >= b->cap) return;
    GVert* p = &b->v[b->count++];
    p->px = px; p->py = py; p->r = r; p->g = g; p->b = bl; p->a = a; p->u = u; p->v = v; p->useTex = useTex;
}

// Add a thick 2D line segment (quads) in NDC space
static void gb_line(GeoBatch* b, float x0, float y0, float x1, float y1, float halfW,
                    float r0, float g0, float b0, float a0, float r1, float g1, float b1, float a1) {
    float dx = x1 - x0, dy = y1 - y0;
    float len = sqrtf(dx*dx + dy*dy);
    if (len < 1e-6f) return;
    float nx = -dy / len * halfW, ny = dx / len * halfW;
    // Triangle 1: (p0-n), (p0+n), (p1+n)
    gb_push(b, x0-nx, y0-ny, r0,g0,b0,a0, 0,0,0);
    gb_push(b, x0+nx, y0+ny, r0,g0,b0,a0, 0,0,0);
    gb_push(b, x1+nx, y1+ny, r1,g1,b1,a1, 0,0,0);
    // Triangle 2: (p0-n), (p1+n), (p1-n)
    gb_push(b, x0-nx, y0-ny, r0,g0,b0,a0, 0,0,0);
    gb_push(b, x1+nx, y1+ny, r1,g1,b1,a1, 0,0,0);
    gb_push(b, x1-nx, y1-ny, r1,g1,b1,a1, 0,0,0);
}

static void gb_poly_tri(GeoBatch* b, float cx, float cy, float cr, float cg, float cb, float ca, float cu, float cv,
                        float x0, float y0, float r0, float g0, float b0, float a0, float u0, float v0,
                        float x1, float y1, float r1, float g1, float b1, float a1, float u1, float v1, float useTex) {
    gb_push(b, cx, cy, cr, cg, cb, ca, cu, cv, useTex);
    gb_push(b, x0, y0, r0, g0, b0, a0, u0, v0, useTex);
    gb_push(b, x1, y1, r1, g1, b1, a1, u1, v1, useTex);
}

static double cvm_get(EelVM* vm, const char* name, double fallback) {
    double v = eel_vm_get_var(vm, name);
    (void)fallback;
    return v;
}

static void seed_q_from_main(EelVM* dst, EelVM* mainVm) {
    for (int i = 1; i <= 32; i++) {
        char qn[8]; snprintf(qn, sizeof(qn), "q%d", i);
        eel_vm_set_var(dst, qn, eel_vm_get_var(mainVm, qn));
    }
}

static void set_common_eel_vars(EelVM* vm, MVGEngine* e, double time_s, uint64_t frame) {
    eel_vm_set_var(vm, "time", time_s);
    eel_vm_set_var(vm, "fps", 60.0);
    eel_vm_set_var(vm, "frame", (double)frame);
    eel_vm_set_var(vm, "progress", time_s * 0.01);
    for (int i = 0; i < 8; i++) {
        const char* bn[8] = {"bass", "mid", "treb", "vol", "bass_att", "mid_att", "treb_att", "vol_att"};
        eel_vm_set_var(vm, bn[i], e->audioBands[i]);
    }
}

// Build all MilkDrop built-in wave, custom shapes, and custom waves into geometry batches (NDC, y up).
static void build_all_overlays(MVGEngine* e, MVGShaderPair* sh, GeoBatch* alphaB, GeoBatch* addB) {
    NSDictionary* fl = sh.meta[@"flags"] ?: @{};
    EelVM* vm = sh.vm;
    double time_s = sh.presetTime;

    // 1. Custom shapes
    for (int si = 0; si < sh->nShapes; si++) {
        CustomProgSet* cs = &sh->shapeSets[si];
        NSDictionary* cfg = cs->cfg;
        if ([cfg[@"enabled"] floatValue] < 0.5f) continue;
        EelVM* svm = cs->vm;
        seed_q_from_main(svm, vm);
        set_common_eel_vars(svm, e, time_s, sh.presetFrame);

        const char* shapeKeys[24] = {"sides","x","y","rad","ang","textured","tex_ang","tex_zoom",
                                     "r","g","b","a","r2","g2","b2","a2","border_r","border_g","border_b","border_a",
                                     "additive","thickoutline", NULL, NULL};
        // Seed default shape params into VM before per-frame (except instancing loop)
        int numInst = cfg[@"num_inst"] ? (int)[cfg[@"num_inst"] intValue] : 1;
        if (numInst < 1) numInst = 1;
        if (numInst > 96) numInst = 96;

        // Cache first-instance shape snapshot so non-instance-dependent per-frame only runs once
        double snap[26]; double snapPerPtSampleVars = 0; (void)snapPerPtSampleVars;
        for (int inst = 0; inst < numInst; inst++) {
            if (inst == 0 || cs->pfUsesInstance) {
                for (int ki = 0; shapeKeys[ki]; ki++) {
                    NSString* k = [NSString stringWithUTF8String:shapeKeys[ki]];
                    double def = [cfg[k] doubleValue];
                    eel_vm_set_var(svm, shapeKeys[ki], def);
                }
                eel_vm_set_var(svm, "instance", (double)inst);
                eel_vm_set_var(svm, "num_inst", (double)numInst);
                if (cs->pf) eel_program_run(svm, cs->pf);
                if (inst == 0) {
                    for (int ki = 0; shapeKeys[ki]; ki++) snap[ki] = eel_vm_get_var(svm, shapeKeys[ki]);
                }
            } else if (inst > 0) {
                for (int ki = 0; shapeKeys[ki]; ki++) eel_vm_set_var(svm, shapeKeys[ki], snap[ki]);
            }

            int sides = (int)eel_vm_get_var(svm, "sides");
            if (sides < 3) sides = 3;
            if (sides > 96) sides = 96;
            double cx = eel_vm_get_var(svm, "x");
            double cy = eel_vm_get_var(svm, "y");
            double rad = eel_vm_get_var(svm, "rad");
            double ang0 = eel_vm_get_var(svm, "ang");
            double cr = eel_vm_get_var(svm, "r"), cg = eel_vm_get_var(svm, "g"), cb = eel_vm_get_var(svm, "b"), ca = eel_vm_get_var(svm, "a");
            int textured = eel_vm_get_var(svm, "textured") > 0.5 ? 1 : 0;
            double texZoom = eel_vm_get_var(svm, "tex_zoom"); if (texZoom < 0.01) texZoom = 1.0;
            double texAng = eel_vm_get_var(svm, "tex_ang");
            int additive = eel_vm_get_var(svm, "additive") > 0.5;
            int thick = eel_vm_get_var(svm, "thickoutline") > 0.5;
            float border_a = (float)eel_vm_get_var(svm, "border_a");

            GeoBatch* fillB = additive ? addB : alphaB;
            // Perimeter arrays
            float px[128], py[128], pr[128], pg[128], pbl[128], pa[128], pu[128], pv[128];
            for (int k = 0; k < sides; k++) {
                double sample = (double)k / (double)sides;
                double theta = ang0 + sample * 6.283185307;
                double defx = cx + rad * cos(theta);
                double defy = cy + rad * sin(theta);
                // Seed outer defaults for per_point
                eel_vm_set_var(svm, "sample", sample);
                int widx = (int)(sample * 255.0);
                eel_vm_set_var(svm, "value1", e->leftWave[widx]);
                eel_vm_set_var(svm, "value2", e->rightWave[widx]);
                eel_vm_set_var(svm, "rad", rad);
                eel_vm_set_var(svm, "ang", theta);
                eel_vm_set_var(svm, "x", defx);
                eel_vm_set_var(svm, "y", defy);
                eel_vm_set_var(svm, "r", eel_vm_get_var(svm, "r2"));
                eel_vm_set_var(svm, "g", eel_vm_get_var(svm, "g2"));
                eel_vm_set_var(svm, "b", eel_vm_get_var(svm, "b2"));
                eel_vm_set_var(svm, "a", eel_vm_get_var(svm, "a2"));
                if (cs->pp) eel_program_run(svm, cs->pp);
                double xk = eel_vm_get_var(svm, "x");
                double yk = eel_vm_get_var(svm, "y");
                px[k] = (float)(xk * 2.0 - 1.0);
                py[k] = (float)(yk * 2.0 - 1.0); // MilkDrop y up -> Metal NDC y up
                pr[k] = (float)eel_vm_get_var(svm, "r");
                pg[k] = (float)eel_vm_get_var(svm, "g");
                pbl[k] = (float)eel_vm_get_var(svm, "b");
                pa[k] = (float)eel_vm_get_var(svm, "a");

                // Texture UV for previous frame sampling (uv_top top-left origin): rotate around center by tex_ang, scale by tex_zoom
                double dx = (xk - 0.5) / texZoom;
                double dy = (yk - 0.5) / texZoom;
                double rx = dx * cos(texAng) - dy * sin(texAng);
                double ry = dx * sin(texAng) + dy * cos(texAng);
                pu[k] = (float)(0.5 + rx);
                pv[k] = (float)(1.0 - (0.5 + ry)); // MilkDrop y-up -> top-left UV
            }
            // Center UV for textured mapping
            float c_u = (float)(0.5 + (cx - 0.5) / texZoom);
            float c_v = (float)(1.0 - (0.5 + (cy - 0.5) / texZoom));

            // Emit fan
            for (int k = 0; k < sides; k++) {
                int k2 = (k + 1) % sides;
                gb_poly_tri(fillB, (float)(cx*2.0-1.0), (float)(cy*2.0-1.0), (float)cr, (float)cg, (float)cb, (float)ca, c_u, c_v,
                            px[k], py[k], pr[k], pg[k], pbl[k], pa[k], pu[k], pv[k],
                            px[k2], py[k2], pr[k2], pg[k2], pbl[k2], pa[k2], pu[k2], pv[k2], (float)textured);
            }
            if (border_a > 0.005f) {
                float br = (float)eel_vm_get_var(svm, "border_r"), bg = (float)eel_vm_get_var(svm, "border_g"), bb = (float)eel_vm_get_var(svm, "border_b");
                GeoBatch* bB = additive ? addB : alphaB;
                for (int k = 0; k < sides; k++) {
                    int k2 = (k + 1) % sides;
                    gb_line(bB, px[k], py[k], px[k2], py[k2], thick ? 0.004f : 0.002f, br, bg, bb, border_a, br, bg, bb, border_a);
                }
            }
        }
    }

    // 2. Custom waves (EEL per-point)
    for (int wi = 0; wi < sh->nWaves; wi++) {
        CustomProgSet* cw = &sh->waveSets[wi];
        NSDictionary* cfg = cw->cfg;
        if ([cfg[@"enabled"] floatValue] < 0.5f) continue;
        EelVM* wvm = cw->vm;
        seed_q_from_main(wvm, vm);
        set_common_eel_vars(wvm, e, time_s, sh.presetFrame);
        eel_vm_set_var(wvm, "wave_x", [fl[@"wave_x"] doubleValue] ?: 0.5);
        eel_vm_set_var(wvm, "wave_y", [fl[@"wave_y"] doubleValue] ?: 0.5);
        eel_vm_set_var(wvm, "wave_r", [cfg[@"r"] doubleValue]);
        eel_vm_set_var(wvm, "wave_g", [cfg[@"g"] doubleValue]);
        eel_vm_set_var(wvm, "wave_b", [cfg[@"b"] doubleValue]);
        eel_vm_set_var(wvm, "wave_a", [cfg[@"a"] doubleValue]);
        if (cw->pf) eel_program_run(wvm, cw->pf);

        int n = (int)[cfg[@"samples"] intValue]; if (n < 8) n = 64; if (n > 200) n = 200;
        float dxv = (float)[cfg[@"r"] floatValue], dgv = (float)[cfg[@"g"] floatValue], dbv = (float)[cfg[@"b"] floatValue], dav = (float)[cfg[@"a"] floatValue];
        float wx = (float)([fl[@"wave_x"] floatValue] ?: 0.5f), wy = (float)([fl[@"wave_y"] floatValue] ?: 0.5f);
        float px[256], py[256], pr[256], pg[256], pb[256], pa[256];
        for (int k = 0; k < n; k++) {
            double sample = (double)k / (double)(n - 1);
            int wi_idx = (int)(sample * (e.waveCount > 1 ? e.waveCount - 1 : 1));
            eel_vm_set_var(wvm, "sample", sample);
            int bspectrum = [cfg[@"bspectrum"] intValue] != 0;
            int sbin = (int)(sample * 127.0); if (sbin < 0) sbin = 0; if (sbin > 127) sbin = 127;
            if (bspectrum) {
                eel_vm_set_var(wvm, "value1", e->stereoSpecL[sbin]);
                eel_vm_set_var(wvm, "value2", e->stereoSpecR[sbin]);
            } else {
                eel_vm_set_var(wvm, "value1", e->leftWave[wi_idx < 256 ? wi_idx : 255]);
                eel_vm_set_var(wvm, "value2", e->rightWave[wi_idx < 256 ? wi_idx : 255]);
            }
            eel_vm_set_var(wvm, "x", sample);
            eel_vm_set_var(wvm, "y", wy);
            eel_vm_set_var(wvm, "r", dxv); eel_vm_set_var(wvm, "g", dgv); eel_vm_set_var(wvm, "b", dbv); eel_vm_set_var(wvm, "a", dav);
            if (cw->pp) eel_program_run(wvm, cw->pp);
            double xk = eel_vm_get_var(wvm, "x"), yk = eel_vm_get_var(wvm, "y");
            px[k] = (float)(xk * 2.0 - 1.0); py[k] = (float)(yk * 2.0 - 1.0);
            pr[k] = (float)eel_vm_get_var(wvm, "r"); pg[k] = (float)eel_vm_get_var(wvm, "g");
            pb[k] = (float)eel_vm_get_var(wvm, "b"); pa[k] = (float)eel_vm_get_var(wvm, "a");
        }
        GeoBatch* wb = ([cfg[@"badditive"] intValue] != 0) ? addB : alphaB;
        int dots = [cfg[@"busedots"] intValue] != 0;
        float hw = [cfg[@"bdrawthick"] intValue] ? 0.0035f : 0.0018f;
        for (int k = 0; k < n - 1; k++) {
            if (dots) {
                // Emit small square per dot
                float s = hw * 1.4f, x = px[k], y = py[k], r = pr[k], g = pg[k], b = pb[k], a = pa[k];
                gb_push(wb, x-s, y-s, r,g,b,a, 0,0,0); gb_push(wb, x+s, y-s, r,g,b,a, 0,0,0); gb_push(wb, x+s, y+s, r,g,b,a, 0,0,0);
                gb_push(wb, x-s, y-s, r,g,b,a, 0,0,0); gb_push(wb, x+s, y+s, r,g,b,a, 0,0,0); gb_push(wb, x-s, y+s, r,g,b,a, 0,0,0);
            } else {
                gb_line(wb, px[k], py[k], px[k+1], py[k+1], hw, pr[k], pg[k], pb[k], pa[k], pr[k+1], pg[k+1], pb[k+1], pa[k+1]);
            }
        }
    }

    // 3. Built-in MilkDrop waveform driven by LIVE per-frame EEL vars (wave_r/g/b/a persist and evolve!)
    float wave_a = (float)eel_vm_get_var(vm, "wave_a");
    if (wave_a < 0.0005f) return;
    float wr = (float)eel_vm_get_var(vm, "wave_r");
    float wg = (float)eel_vm_get_var(vm, "wave_g");
    float wb = (float)eel_vm_get_var(vm, "wave_b");
    // Sanitize (EEL sometimes overshoots >1 -> wrap or clamp into 0..1)
    if (!isfinite(wr)) wr = 1.0f; if (!isfinite(wg)) wg = 1.0f; if (!isfinite(wb)) wb = 1.0f;
    wr = fminf(1.0f, fmaxf(0.0f, wr)); wg = fminf(1.0f, fmaxf(0.0f, wg)); wb = fminf(1.0f, fmaxf(0.0f, wb));
    if (wr + wg + wb < 0.02f) { wr = 1; wg = 1; wb = 1; }

    float wave_x = (float)eel_vm_get_var(vm, "wave_x"); if (wave_x == 0.0f && [fl[@"wave_x"] floatValue] != 0.0f) wave_x = [fl[@"wave_x"] floatValue];
    float wave_y = (float)eel_vm_get_var(vm, "wave_y"); if (wave_y == 0.0f) wave_y = [fl[@"wave_y"] floatValue];
    int mode = (int)[fl[@"wave_mode"] intValue];
    double eel_mode = eel_vm_get_var(vm, "wave_mode");
    if (eel_mode > 0.5) mode = (int)eel_mode;
    float wave_mystery = (float)eel_vm_get_var(vm, "wave_mystery");
    if (wave_mystery <= 0.0f) wave_mystery = [fl[@"wave_scale"] floatValue] ?: 100.0f;
    // MilkDrop wave_mystery typical ~1.0 when preset scalar fWaveScale ~100? fWaveScale in .milk is ~100 default (100=normal)
    float scale_norm = wave_mystery / 100.0f;
    if (scale_norm < 0.15f) scale_norm = 0.8f;
    if (scale_norm > 4.0f) scale_norm = 4.0f;
    int thick = [fl[@"wave_thick"] intValue];
    float hw = thick ? 0.0038f : 0.0020f;
    float alpha_cl = fminf(1.0f, wave_a * 1.25f);

    int N = 128;
    float wx[160], wy[160];
    if (mode == 2 || mode == 3) {
        // Circular / ring waveforms
        for (int i = 0; i <= N; i++) {
            float u = (float)i / (float)N;
            int idx = (int)(u * (e.waveCount - 1));
            float wv = e->waveSamples[idx];
            float th = u * 6.2831853f + (float)time_s * 0.35f;
            float r0 = 0.24f + wv * 0.12f * scale_norm;
            wx[i] = cosf(th) * r0;
            wy[i] = sinf(th) * r0 * ((float)e.height / (float)e.width) * 1.6f;
        }
    } else if (mode == 7) {
        for (int i = 0; i < N; i++) {
            float u = (float)i / (float)(N - 1);
            float wv = e->waveSamples[(int)(u * (e.waveCount - 1))];
            wx[i] = (wave_x * 2.0f - 1.0f) + wv * 0.18f * scale_norm;
            wy[i] = (u - 0.5f) * 1.5f;
        }
    } else {
        for (int i = 0; i < N; i++) {
            float u = (float)i / (float)(N - 1);
            float wv = e->waveSamples[(int)(u * (e.waveCount - 1))];
            wx[i] = ((wave_x * 2.0f - 1.0f) - 0.85f) + u * 1.7f;
            wy[i] = ((wave_y - 0.5f) * 2.0f) + wv * 0.30f * scale_norm;
            if (mode == 4) wy[i] += 0.25f * sinf(u * 6.28f + (float)time_s * 2.0f);
        }
    }
    GeoBatch* bB = ([fl[@"wave_additive"] intValue] != 0) ? addB : alphaB;
    for (int i = 0; i < N - 1; i++) {
        gb_line(bB, wx[i], wy[i], wx[i+1], wy[i+1], hw, wr, wg, wb, alpha_cl, wr, wg, wb, alpha_cl);
    }
}

static void draw_geo_batch(id<MTLCommandBuffer> cmd, MVGEngine* e, id<MTLTexture> dstTex, GeoBatch* b, BOOL additive, id<MTLTexture> texSrc) {
    if (!b || b->count == 0 || !e.geoPSOAlpha) return;
    MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = dstTex;
    rpd.colorAttachments[0].loadAction = MTLLoadActionLoad;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:additive ? e.geoPSOAdd : e.geoPSOAlpha];
    // Upload vertices via setVertexBytes (max 4KB limit -> chunk into 4KB draw batches!)
    const size_t maxVerts = 96; // 3456 bytes (<4KB), multiple of 3
    size_t off = 0;
    while (off < b->count) {
        size_t n = (MIN(maxVerts, b->count - off) / 3) * 3;
        if (n == 0) break;
        [enc setVertexBytes:&b->v[off] length:n * sizeof(GVert) atIndex:0];
        [enc setFragmentTexture:texSrc atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:(NSInteger)n];
        off += n;
    }
    [enc endEncoding];
}

static void finalize_output_and_present(MVGEngine* e, id<MTLCommandBuffer> blurCompCmd, id<MTLTexture> srcTex, MVGShaderPair* sh, BOOL waitComplete, NSDictionary* meta) {
    (void)meta;
    render_simple_blur(e, blurCompCmd, srcTex, e.blur1);
    render_simple_blur(e, blurCompCmd, e.blur1, e.blur2);
    render_simple_blur(e, blurCompCmd, e.blur2, e.blur3);

    if (sh && sh.compPSO) {
        uint64_t th[32];
        set_tex_inputs(th, srcTex, e);
        set_vec3_field(sh, "iResolution", (float)e.width, (float)e.height, 1.0f);
        set_float_field(sh, "iTime", (float)sh.presetTime);
        set_u_p(sh, 2, (float)(sh.presetFrame & 0xFFFFFF));
        encode_pass(blurCompCmd, sh.compPSO, e.outputTex, MTLLoadActionClear, th, 32, sh.ubuf.mutableBytes, (uint32_t)sh.ubuf.length);
    } else if (e.fallbackCompPSO) {
        uint64_t th[32];
        set_tex_inputs(th, srcTex, e);
        (void)th;
        MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = e.outputTex;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> enc = [blurCompCmd renderCommandEncoderWithDescriptor:rpd];
        [enc setRenderPipelineState:e.fallbackCompPSO];
        [enc setFragmentBytes:sh.ubuf.mutableBytes length:MIN((NSUInteger)800, sh.ubuf.length) atIndex:0];
        [enc setFragmentTexture:srcTex atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [enc endEncoding];
    } else {
        render_simple_blur(e, blurCompCmd, srcTex, e.outputTex);
    }
    [blurCompCmd commit];
    if (waitComplete) [blurCompCmd waitUntilCompleted];
}

uint64_t mvg_shader_compile(void* eng, const char* msl_source, const char* meta_json, char* errbuf, int errcap) {
    if (!eng || !msl_source) return 0;
    @autoreleasepool {
        MVGEngine* e = (__bridge MVGEngine*)eng;
        NSError* err = nil;
        NSString* src = [NSString stringWithUTF8String:msl_source];

        MTLCompileOptions* optW = [[MTLCompileOptions alloc] init];
        NSMutableDictionary* preW = [NSMutableDictionary dictionary];
        preW[@"MD_PASS_WARP"] = @"1";
        optW.preprocessorMacros = preW;
        id<MTLLibrary> libW = [e.device newLibraryWithSource:src options:optW error:&err];
        if (!libW) {
            if (errbuf && errcap > 0) snprintf(errbuf, (size_t)errcap, "warp lib: %s", err.localizedDescription.UTF8String);
            return 0;
        }

        MTLCompileOptions* optC = [[MTLCompileOptions alloc] init];
        NSMutableDictionary* preC = [NSMutableDictionary dictionary];
        preC[@"MD_PASS_COMP"] = @"1";
        optC.preprocessorMacros = preC;
        id<MTLLibrary> libC = [e.device newLibraryWithSource:src options:optC error:&err];
        if (!libC) {
            if (errbuf && errcap > 0) snprintf(errbuf, (size_t)errcap, "comp lib (using fallback): %s", err.localizedDescription.UTF8String);
        }

        MVGShaderPair* sh = [[MVGShaderPair alloc] init];
        id<MTLFunction> vs = [libW newFunctionWithName:@"md_vs"];
        id<MTLFunction> fw = [libW newFunctionWithName:@"md_fs"];
        id<MTLFunction> fc = libC ? [libC newFunctionWithName:@"md_fs"] : nil;

        MTLRenderPipelineDescriptor* pd = [[MTLRenderPipelineDescriptor alloc] init];
        pd.vertexFunction = vs;
        pd.fragmentFunction = fw;
        pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Float;
        sh.warpPSO = [e.device newRenderPipelineStateWithDescriptor:pd error:&err];
        if (!sh.warpPSO) {
            if (errbuf && errcap > 0) snprintf(errbuf, (size_t)errcap, "warp PSO: %s", err.localizedDescription.UTF8String);
            return 0;
        }

        MTLRenderPipelineDescriptor* pc = [[MTLRenderPipelineDescriptor alloc] init];
        pc.vertexFunction = vs;
        pc.fragmentFunction = fc;
        pc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        if (fc) sh.compPSO = [e.device newRenderPipelineStateWithDescriptor:pc error:&err];
        if (!sh.compPSO) {
            sh.compPSO = e.fallbackCompPSO;
        }

        if (meta_json) {
            NSData* jd = [[NSString stringWithUTF8String:meta_json] dataUsingEncoding:NSUTF8StringEncoding];
            sh.meta = [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil] ?: @{};
        } else sh.meta = @{};

        sh.ubuf = [NSMutableData data];
        int nf = 0; uint32_t ssz = 0;
        sh.fields = parse_uniform_fields(src, &nf, &ssz);
        sh.nfields = nf; sh.structSize = ssz;
        sh.ubuf.length = sh.structSize > 0 ? sh.structSize : 64;
        memset(sh.ubuf.mutableBytes, 0, sh.ubuf.length);
        sh.ubuf = sh.ubuf; // ensure retained

        sh.vm = eel_vm_create();
        sh.initProg = NULL;
        sh.pfProg = NULL;
        NSString* initStr = sh.meta[@"init_eel"] ?: @"";
        NSString* pfStr = sh.meta[@"per_frame_eel"] ?: @"";
        if (initStr.length) sh.initProg = eel_program_compile(initStr.UTF8String, errbuf && errcap > 0 ? errbuf : NULL, errcap > 0 ? errcap : 0);
        if (pfStr.length) sh.pfProg = eel_program_compile(pfStr.UTF8String, errbuf && errcap > 0 ? errbuf : NULL, errcap > 0 ? errcap : 0);

        // Initialize static default motion and scalar vars into VM
        NSDictionary* dm = sh.meta[@"default_motion"] ?: @{};
        for (NSString* k in dm) {
            eel_vm_set_var(sh.vm, k.UTF8String, [dm[k] doubleValue]);
        }
        eel_vm_set_var(sh.vm, "decay", [sh.meta[@"decay_default"] doubleValue] ?: 0.96);
        eel_vm_set_var(sh.vm, "gamma", [sh.meta[@"gamma_default"] doubleValue] ?: 1.0);
        // Seed wave vars from flags (persistent across frames in VM unless preset init/per_frame changes them)
        NSDictionary* fl0 = sh.meta[@"flags"] ?: @{};
        eel_vm_set_var(sh.vm, "wave_a", [fl0[@"wave_alpha"] doubleValue]);
        eel_vm_set_var(sh.vm, "wave_r", [fl0[@"wave_r"] doubleValue]);
        eel_vm_set_var(sh.vm, "wave_g", [fl0[@"wave_g"] doubleValue]);
        eel_vm_set_var(sh.vm, "wave_b", [fl0[@"wave_b"] doubleValue]);
        eel_vm_set_var(sh.vm, "wave_x", [fl0[@"wave_x"] doubleValue]);
        eel_vm_set_var(sh.vm, "wave_y", [fl0[@"wave_y"] doubleValue]);
        eel_vm_set_var(sh.vm, "wave_mystery", [fl0[@"wave_scale"] doubleValue] ?: 100.0);
        eel_vm_set_var(sh.vm, "wave_mode", [fl0[@"wave_mode"] doubleValue]);
        if (sh.initProg) eel_program_run(sh.vm, sh.initProg);

        // Compile custom shapes & custom waves EEL programs (up to 4 each)
        NSDictionary* shapesDict = sh.meta[@"shapes"] ?: @{};
        sh->nShapes = 4;
        for (int si = 0; si < 4; si++) {
            NSString* key = [NSString stringWithFormat:@"%d", si];
            NSDictionary* cfg = shapesDict[key] ?: @{};
            sh->shapeSets[si].cfg = cfg;
            sh->shapeSets[si].vm = eel_vm_create();
            EelVM* svm = sh->shapeSets[si].vm;
            eel_vm_set_var(svm, "r2", [cfg[@"r2"] doubleValue]); eel_vm_set_var(svm, "g2", [cfg[@"g2"] doubleValue]); eel_vm_set_var(svm, "b2", [cfg[@"b2"] doubleValue]); eel_vm_set_var(svm, "a2", [cfg[@"a2"] doubleValue]);
            NSString* initS = cfg[@"eel_init"] ?: @"";
            NSString* pfS = cfg[@"eel_per_frame"] ?: @"";
            NSString* ppS = cfg[@"eel_per_point"] ?: @"";
            sh->shapeSets[si].pfUsesInstance = [pfS rangeOfString:@"instance"].location != NSNotFound;
            if (initS.length) {
                EelProgram* ip = eel_program_compile(initS.UTF8String, NULL, 0);
                if (ip) { eel_program_run(svm, ip); eel_program_free(ip); }
            }
            if (pfS.length) sh->shapeSets[si].pf = eel_program_compile(pfS.UTF8String, NULL, 0);
            if (ppS.length) sh->shapeSets[si].pp = eel_program_compile(ppS.UTF8String, NULL, 0);
        }
        NSDictionary* wavesDict = sh.meta[@"waves"] ?: @{};
        sh->nWaves = 4;
        for (int wi = 0; wi < 4; wi++) {
            NSString* key = [NSString stringWithFormat:@"%d", wi];
            NSDictionary* cfg = wavesDict[key] ?: @{};
            sh->waveSets[wi].cfg = cfg;
            sh->waveSets[wi].vm = eel_vm_create();
            EelVM* wvm = sh->waveSets[wi].vm;
            NSString* initS = cfg[@"eel_init"] ?: @"";
            NSString* pfS = cfg[@"eel_per_frame"] ?: @"";
            NSString* ppS = cfg[@"eel_per_point"] ?: @"";
            if (initS.length) {
                EelProgram* ip = eel_program_compile(initS.UTF8String, NULL, 0);
                if (ip) { eel_program_run(wvm, ip); eel_program_free(ip); }
            }
            if (pfS.length) sh->waveSets[wi].pf = eel_program_compile(pfS.UTF8String, NULL, 0);
            if (ppS.length) sh->waveSets[wi].pp = eel_program_compile(ppS.UTF8String, NULL, 0);
        }

        sh.presetTime = 0.0;
        sh.presetFrame = 0;
        if (!e.shaders) e.shaders = [NSMutableDictionary dictionary];
        uint64_t handle = e.nextHandle++;
        e.shaders[@(handle)] = sh;
        return handle;
    }
}

void mvg_shader_destroy(void* eng, uint64_t handle) {
    if (!eng) return;
    MVGEngine* e = (__bridge MVGEngine*)eng;
    if (e.shaders) [e.shaders removeObjectForKey:@(handle)];
}

void mvg_set_overlays_enabled(void* eng, int enabled) {
    if (eng) ((__bridge MVGEngine*)eng).overlaysEnabled = enabled ? 1 : 0;
}

void mvg_set_audio(void* eng, float bass, float mid, float treb, float vol,
                   float bass_att, float mid_att, float treb_att, float vol_att,
                   const float* wave, int wave_count) {
    if (!eng) return;
    MVGEngine* e = (__bridge MVGEngine*)eng;
    float raws[4] = {bass, mid, treb, vol};
    for (int i = 0; i < 4; i++) {
        float r = fmaxf(0.01f, raws[i]);
        float prev = e->attState[i];
        float next = prev * 0.90f + r * 0.10f;
        if (next < 0.05f) next = 0.05f;
        e->attState[i] = next;
        e->audioBands[i] = raws[i];
        e->audioBands[4 + i] = r / next; // MilkDrop att = raw / smoothed average (~1.0 normal, >1.2 on beats)
    }
    (void)bass_att; (void)mid_att; (void)treb_att; (void)vol_att;
    if (wave && wave_count > 0) {
        int n = MIN(256, wave_count);
        for (int i = 0; i < n; i++) e->waveSamples[i] = wave[i];
        e.waveCount = n;
        float texData[256][4];
        for (int i = 0; i < 256; i++) {
            int idx = (int)((float)i / 255.0f * (n - 1));
            float w = wave[idx] * 0.5f + 0.5f;
            texData[i][0] = w; texData[i][1] = bass * 0.25f; texData[i][2] = mid * 0.25f; texData[i][3] = 1.0f;
        }
        [e.audioTex replaceRegion:MTLRegionMake2D(0, 0, 256, 1) mipmapLevel:0 withBytes:texData bytesPerRow:256 * 16];
    }
}

static void pack_eel_uniforms(MVGEngine* e, MVGShaderPair* sh, double dt) {
    sh.presetTime += dt;
    sh.presetFrame++;
    EelVM* vm = sh.vm;
    // Seed per-frame base vars from preset defaults
    NSDictionary* dm = sh.meta[@"default_motion"] ?: @{};
    for (NSString* k in dm) eel_vm_set_var(vm, k.UTF8String, [dm[k] doubleValue]);
    eel_vm_set_var(vm, "decay", [sh.meta[@"decay_default"] doubleValue] ?: 0.96);
    eel_vm_set_var(vm, "gamma", [sh.meta[@"gamma_default"] doubleValue] ?: 1.0);

    double time_v = sh.presetTime;
    double fps_v = dt > 1e-5 ? 1.0 / dt : 60.0;
    eel_vm_set_var(vm, "time", time_v);
    eel_vm_set_var(vm, "fps", fps_v);
    eel_vm_set_var(vm, "frame", (double)sh.presetFrame);
    eel_vm_set_var(vm, "progress", time_v);
    eel_vm_set_var(vm, "bass", e->audioBands[0]); eel_vm_set_var(vm, "mid", e->audioBands[1]);
    eel_vm_set_var(vm, "treb", e->audioBands[2]); eel_vm_set_var(vm, "vol", e->audioBands[3]);
    eel_vm_set_var(vm, "bass_att", e->audioBands[4]); eel_vm_set_var(vm, "mid_att", e->audioBands[5]);
    eel_vm_set_var(vm, "treb_att", e->audioBands[6]); eel_vm_set_var(vm, "vol_att", e->audioBands[7]);
    eel_vm_set_var(vm, "meshx", 96); eel_vm_set_var(vm, "meshy", 48);
    eel_vm_set_var(vm, "pixelsx", e.width); eel_vm_set_var(vm, "pixelsy", e.height);
    // Border and motion vector defaults (presets set ob_r, mv_a, blur1_max etc. in per_frame)
    NSDictionary* dm0 = sh.meta[@"default_motion"] ?: @{};
    (void)dm0;
    // Only seed border/mv keys that have preset scalar equivalents or standard defaults; keep persistent values otherwise
    eel_vm_set_var(vm, "blur1_min", 0.0); eel_vm_set_var(vm, "blur1_max", 1.0);
    eel_vm_set_var(vm, "blur2_min", 0.0); eel_vm_set_var(vm, "blur2_max", 1.0);
    eel_vm_set_var(vm, "blur3_min", 0.0); eel_vm_set_var(vm, "blur3_max", 1.0);

    if (sh.pfProg) eel_program_run(vm, sh.pfProg);

    // u_p fixed slots (zero whole u_p first)
    UField* up = find_field(sh, "u_p");
    if (up) memset((uint8_t*)sh.ubuf.mutableBytes + up->offset, 0, up->size);

    set_u_p(sh, 0, (float)time_v); set_u_p(sh, 1, (float)fps_v); set_u_p(sh, 2, (float)sh.presetFrame); set_u_p(sh, 3, (float)time_v);
    for (int i = 0; i < 8; i++) set_u_p(sh, 4 + i, e->audioBands[i]);
    set_u_p(sh, 12, 96); set_u_p(sh, 13, 48); set_u_p(sh, 14, (float)e.width); set_u_p(sh, 15, (float)e.height);

    float aspectX = (e.height > e.width) ? (float)e.width / (float)e.height : 1.0f;
    float aspectY = (e.width > e.height) ? (float)e.height / (float)e.width : 1.0f;
    set_u_p(sh, 16, aspectX); set_u_p(sh, 17, aspectY);
    for (int q = 1; q <= 32; q++) {
        char qn[8]; snprintf(qn, sizeof(qn), "q%d", q);
        set_u_p(sh, 19 + q, (float)eel_vm_get_var(vm, qn));
    }
    const char* motionNames[10] = {"zoom", "zoomexp", "rot", "warp", "cx", "cy", "dx", "dy", "sx", "sy"};
    for (int i = 0; i < 10; i++) set_u_p(sh, 60 + i, (float)eel_vm_get_var(vm, motionNames[i]));

    set_u_p(sh, 72, (float)eel_vm_get_var(vm, "decay"));
    set_u_p(sh, 73, (float)eel_vm_get_var(vm, "gamma"));
    NSArray* echo = sh.meta[@"echo"];
    if (echo && echo.count >= 3) {
        set_u_p(sh, 74, [echo[0] floatValue]);
        set_u_p(sh, 75, [echo[1] floatValue]);
        int orient = [echo[2] intValue];
        set_u_p(sh, 76, (orient % 2) ? -1.0f : 1.0f);
        set_u_p(sh, 77, (orient >= 2) ? -1.0f : 1.0f);
    } else {
        set_u_p(sh, 74, 1.0f); set_u_p(sh, 75, 0.0f); set_u_p(sh, 76, 1.0f); set_u_p(sh, 77, 1.0f);
    }
    NSDictionary* fl = sh.meta[@"flags"] ?: @{};
    set_u_p(sh, 78, [fl[@"brighten"] floatValue]);
    set_u_p(sh, 79, [fl[@"darken"] floatValue]);
    set_u_p(sh, 80, [fl[@"solarize"] floatValue]);
    set_u_p(sh, 81, [fl[@"invert"] floatValue]);
    set_u_p(sh, 82, [fl[@"darken_center"] floatValue]);
    set_u_p(sh, 83, [fl[@"wrap"] floatValue] > 0.5f ? 1.0f : 0.0f);
    set_u_p(sh, 84, (float)([sh.meta[@"warp_speed"] doubleValue] ?: 1.0));
    set_u_p(sh, 85, (float)([sh.meta[@"warp_scale"] doubleValue] ?: 1.0));
    set_u_p(sh, 86, 0.0f);
    set_u_p(sh, 87, (float)([sh.meta[@"scalars"][@"fshader"] doubleValue] ?: 0.0));
    // Blur bounds from VM (defaults 0..1)
    const char* bkeys[6] = {"blur1_min", "blur1_max", "blur2_min", "blur2_max", "blur3_min", "blur3_max"};
    float bdefs[6] = {0.0f, 1.0f, 0.0f, 1.0f, 0.0f, 1.0f};
    for (int bi = 0; bi < 6; bi++) {
        double bv = eel_vm_get_var(vm, bkeys[bi]);
        set_u_p(sh, 164 + bi, bv != 0.0 ? (float)bv : bdefs[bi]);
    }

    // Live per-frame EEL wave, border, and motion-vector slots (176..197 per READ_SLOT_NAMES)
    const char* wkeys[22] = {"wave_a","wave_r","wave_g","wave_b","wave_x","wave_y","wave_mystery","wave_mode",
                             "ob_size","ob_r","ob_g","ob_b","ob_a","ib_size","ib_r","ib_g","ib_b","ib_a",
                             "mv_a","mv_r","mv_g","mv_b"};
    for (int wi = 0; wi < 22; wi++) {
        double val = eel_vm_get_var(vm, wkeys[wi]);
        set_u_p(sh, 176 + wi, (float)val);
    }

    // User variable slots from per_pixel metadata mapping
    NSDictionary* umap = sh.meta[@"user_slots"] ?: @{};
    for (NSString* name in umap) {
        int slot = [umap[name] intValue];
        double val = eel_vm_get_var(vm, name.UTF8String);
        set_u_p(sh, slot, (float)val);
    }

    // Other uniform struct fields
    set_vec2_field(sh, "u_aspect", aspectX, aspectY);
    set_vec2_field(sh, "u_texsize", (float)e.width, (float)e.height);
    set_vec4_field(sh, "u_texsize4", (float)e.width, (float)e.height, 1.0f / e.width, 1.0f / e.height);
    // _c0 aspect vector: .xy multiplier to paste image fullscreen, .zw inverse (MilkDrop aspect fix)
    set_vec4_field(sh, "u_c0", (e.width >= e.height ? 1.0f : (float)e.width / (float)e.height), (e.width >= e.height ? (float)e.height / (float)e.width : 1.0f), 1.0f / aspectX, 1.0f / aspectY);
    set_vec2_field(sh, "u_seed", (float)((sh.presetFrame * 7919u) % 997u) / 997.0f, (float)((sh.presetFrame * 6271u) % 991u) / 991.0f);
    set_vec4_field(sh, "rand_frame", (float)arc4random() / 4294967295.0f, (float)arc4random() / 4294967295.0f, (float)arc4random() / 4294967295.0f, (float)arc4random() / 4294967295.0f);
    // rand_preset deterministic per preset handle
    set_vec4_field(sh, "rand_preset", 0.37f, 0.62f, 0.19f, 0.84f);
    set_vec4_field(sh, "texsize_noise_lq", 64, 64, 1.0f/64.0f, 1.0f/64.0f);
    set_vec4_field(sh, "texsize_noise_lq_lite", 64, 64, 1.0f/64.0f, 1.0f/64.0f);
    set_vec4_field(sh, "texsize_noise_mq", 128, 128, 1.0f/128.0f, 1.0f/128.0f);
    set_vec4_field(sh, "texsize_noise_hq", 256, 256, 1.0f/256.0f, 1.0f/256.0f);
    set_vec4_field(sh, "roam_cos", 0.5f + 0.5f*cosf((float)time_v*0.3f), 0.5f + 0.5f*cosf((float)time_v*1.3f), 0.5f + 0.5f*cosf((float)time_v*5.0f), 0.5f + 0.5f*cosf((float)time_v*20.0f));
    set_vec4_field(sh, "roam_sin", 0.5f + 0.5f*sinf((float)time_v*0.3f), 0.5f + 0.5f*sinf((float)time_v*1.3f), 0.5f + 0.5f*sinf((float)time_v*5.0f), 0.5f + 0.5f*sinf((float)time_v*20.0f));
    set_vec4_field(sh, "slow_roam_cos", 0.5f + 0.5f*cosf((float)time_v*0.005f), 0.5f + 0.5f*cosf((float)time_v*0.008f), 0.5f + 0.5f*cosf((float)time_v*0.013f), 0.5f + 0.5f*cosf((float)time_v*0.022f));
    set_vec4_field(sh, "slow_roam_sin", 0.5f + 0.5f*sinf((float)time_v*0.005f), 0.5f + 0.5f*sinf((float)time_v*0.008f), 0.5f + 0.5f*sinf((float)time_v*0.013f), 0.5f + 0.5f*sinf((float)time_v*0.022f));
    // Shadertoy standard fields
    set_vec3_field(sh, "iResolution", (float)e.width, (float)e.height, 1.0f);
    set_float_field(sh, "iTime", (float)time_v);
    set_float_field(sh, "iFrame", (float)sh.presetFrame);
}

int mvg_render_preset_frame(void* eng, uint64_t handle, double dt_seconds, int wait_complete) {
    if (!eng) return 0;
    MVGEngine* e = (__bridge MVGEngine*)eng;
    MVGShaderPair* sh = e.shaders[@(handle)];
    if (!sh) return 0;

    pack_eel_uniforms(e, sh, dt_seconds > 1e-5 ? dt_seconds : (1.0 / 60.0));

    int prev = e.curFB;
    int next = 1 - prev;

    e.needsSeed = 0;
    // Command buffer 1: clear initial + warp pass + wave overlay -> fb[next]
    id<MTLCommandBuffer> cmdA = [e.queue commandBuffer];
    if (sh.presetFrame <= 1 || e.needsSeed) {
        for (int k = 0; k < 2; k++) {
            MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor renderPassDescriptor];
            rpd.colorAttachments[0].texture = e->fb[k];
            rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
            rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
            rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
            if (e.seedPSO) {
                id<MTLRenderCommandEncoder> enc = [cmdA renderCommandEncoderWithDescriptor:rpd];
                [enc setRenderPipelineState:e.seedPSO];
                [enc setFragmentTexture:e.noiseHQ atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                [enc endEncoding];
            } else {
                id<MTLRenderCommandEncoder> enc = [cmdA renderCommandEncoderWithDescriptor:rpd];
                [enc endEncoding];
            }
        }
    }
    uint64_t thW[32];
    set_tex_inputs(thW, e->fb[prev], e);
    encode_pass(cmdA, sh.warpPSO, e->fb[next], MTLLoadActionClear, thW, 32, sh.ubuf.mutableBytes, (uint32_t)sh.ubuf.length);
    if (e.overlaysEnabled) {
        GeoBatch aB, adB;
        gb_init(&aB); gb_init(&adB);
        build_all_overlays(e, sh, &aB, &adB);
        draw_geo_batch(cmdA, e, e->fb[next], &aB, NO, e->fb[prev]);
        draw_geo_batch(cmdA, e, e->fb[next], &adB, YES, e->fb[prev]);
        gb_free(&aB); gb_free(&adB);
    }
    [cmdA commit];

    // Command buffer 2: blur chain + comp pass -> outputTex (sequential queue ensures fb[next] finished before read)
    id<MTLCommandBuffer> cmdB = [e.queue commandBuffer];
    finalize_output_and_present(e, cmdB, e->fb[next], sh, wait_complete, sh.meta);
    // Crossfade overlay: blend previous preset's snapshot (premultiplied alpha = 1 - progress) over new preset output.
    if (e.crossfading && e.fadePSO && e.transTex) {
        double prog = (e.transDuration > 0.01) ? (e.transElapsed / e.transDuration) : 1.0;
        float alpha = (prog < 0.0) ? 1.0f : ((prog >= 1.0) ? 0.0f : (float)(1.0 - prog));
        if (alpha > 0.0f) {
            id<MTLCommandBuffer> cmdF = [e.queue commandBuffer];
            MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor renderPassDescriptor];
            rpd.colorAttachments[0].texture = e.outputTex;
            rpd.colorAttachments[0].loadAction = MTLLoadActionLoad;
            rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> enc = [cmdF renderCommandEncoderWithDescriptor:rpd];
            [enc setRenderPipelineState:e.fadePSO];
            [enc setFragmentBytes:&alpha length:sizeof(float) atIndex:0];
            [enc setFragmentTexture:e.transTex atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [enc endEncoding];
            [cmdF commit];
            if (wait_complete) [cmdF waitUntilCompleted];
        }
        e.transElapsed += (dt_seconds > 1e-5 ? dt_seconds : (1.0 / 60.0));
        if (e.transElapsed >= e.transDuration || alpha <= 0.0f) e.crossfading = 0;
    }
    e.curFB = next;
    return 1;
}

void mvg_crossfade_start(void* eng, double duration_s) {
    if (!eng) return;
    MVGEngine* e = (__bridge MVGEngine*)eng;
    if (!e.snapshotPSO || !e.transTex || !e.outputTex) return;
    id<MTLCommandBuffer> cmd = [e.queue commandBuffer];
    MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = e.transTex;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:e.snapshotPSO];
    [enc setFragmentTexture:e.outputTex atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    e.transElapsed = 0.0;
    e.transDuration = duration_s > 0.05 ? duration_s : 0.85;
    e.crossfading = 1;
}

void mvg_copy_output_pixels(void* eng, uint8_t* out, int bgra_order) {
    if (!eng || !out) return;
    MVGEngine* e = (__bridge MVGEngine*)eng;
    size_t rowBytes = (size_t)e.width * 4u;
    NSMutableData* raw = [NSMutableData dataWithLength:rowBytes * e.height];
    [e.outputTex getBytes:raw.mutableBytes bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, e.width, e.height) mipmapLevel:0];
    const uint8_t* src = (const uint8_t*)raw.bytes;
    if (!bgra_order) {
        // Convert BGRA -> RGBA
        for (uint32_t y = 0; y < e.height; y++) {
            const uint8_t* s = src + y * rowBytes;
            uint8_t* d = out + y * rowBytes;
            for (uint32_t x = 0; x < e.width; x++) {
                d[x*4 + 0] = s[x*4 + 2];
                d[x*4 + 1] = s[x*4 + 1];
                d[x*4 + 2] = s[x*4 + 0];
                d[x*4 + 3] = 255;
            }
        }
    } else {
        memcpy(out, src, rowBytes * e.height);
    }
}

int mvg_save_png(void* eng, const char* path) {
    if (!eng || !path) return 0;
    @autoreleasepool {
        MVGEngine* e = (__bridge MVGEngine*)eng;
        NSUInteger w = e.width, h = e.height;
        NSMutableData* data = [NSMutableData dataWithLength:w * h * 4];
        mvg_copy_output_pixels(eng, (uint8_t*)data.mutableBytes, 0); // RGBA8 top-down
        NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                        pixelsWide:(NSInteger)w
                                                                        pixelsHigh:(NSInteger)h
                                                                     bitsPerSample:8
                                                                   samplesPerPixel:4
                                                                          hasAlpha:YES
                                                                          isPlanar:NO
                                                                    colorSpaceName:NSDeviceRGBColorSpace
                                                                       bytesPerRow:(NSInteger)(w * 4)
                                                                      bitsPerPixel:32];
        if (!rep || !rep.bitmapData) return 0;
        memcpy(rep.bitmapData, data.bytes, (size_t)(w * h * 4));
        NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (!png) return 0;
        return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES] ? 1 : 0;
    }
}

uint64_t mvg_shader_compile_msl_only(void* eng, const char* msl_source, char* errbuf, int errcap) {
    // Alias to full compile (compiles md_vs and md_fs) — meta empty
    return mvg_shader_compile(eng, msl_source, "{}", errbuf, errcap);
}

int mvg_render_custom_msl_frame(void* eng, const char* msl_source, double time_s, double dt_seconds,
                                int feedback_enabled, float decay, int wait_complete, char* errbuf, int errcap) {
    (void)msl_source; (void)time_s; (void)dt_seconds; (void)feedback_enabled; (void)decay; (void)wait_complete; (void)errbuf; (void)errcap;
    return 0;
}


/* ---------------- Blood extern service bridge (slice ABI: ptr + len) ---------------- */

static int mvg_scan_dir_into(MVGEngine* e, NSString* dirPath, NSMutableSet<NSString*>* seenBases) {
    NSFileManager* fm = [NSFileManager defaultManager];
    NSArray<NSString*>* items = [fm contentsOfDirectoryAtPath:dirPath error:nil];
    if (!items) return 0;
    NSMutableArray<NSString*>* metalFiles = [NSMutableArray array];
    for (NSString* f in items) {
        if ([[f pathExtension] isEqualToString:@"metal"]) [metalFiles addObject:f];
    }
    [metalFiles sortUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
        return [a localizedCaseInsensitiveCompare:b];
    }];
    int count = 0;
    for (NSString* f in metalFiles) {
        NSString* base = [f stringByDeletingPathExtension];
        NSString* key = base.lowercaseString;
        if (seenBases && [seenBases containsObject:key]) continue;
        if (seenBases) [seenBases addObject:key];
        [e.presetPaths addObject:[dirPath stringByAppendingPathComponent:f]];
        [e.presetNames addObject:base];
        count++;
    }
    return count;
}

uint64_t mvg_c_create(uint32_t w, uint32_t h) {
    void* p = mvg_engine_create(w, h);
    return (uint64_t)(uintptr_t)p;
}

void mvg_c_destroy(uint64_t eng) {
    mvg_engine_destroy((void*)(uintptr_t)eng);
}

uint64_t mvg_c_resize(uint64_t eng, uint32_t w, uint32_t h) {
    return (uint64_t)mvg_engine_resize((void*)(uintptr_t)eng, w, h);
}

uint64_t mvg_c_texture(uint64_t eng) {
    return mvg_output_texture_handle((void*)(uintptr_t)eng);
}

int64_t mvg_c_scan(uint64_t eng, const uint8_t* dir_ptr, size_t dir_len) {
    if (!eng) return -1;
    MVGEngine* e = (__bridge MVGEngine*)(void*)(uintptr_t)eng;
    // Free previously compiled preset pipelines before dropping the cache on rescan.
    NSArray<NSNumber*>* oldHandles = [e.shaders.allKeys copy];
    for (NSNumber* hk in oldHandles) {
        mvg_shader_destroy((void*)(uintptr_t)eng, hk.unsignedLongLongValue);
    }
    [e.presetPaths removeAllObjects];
    [e.presetNames removeAllObjects];
    [e.handleByIx removeAllObjects];
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    NSString* dir = (dir_ptr && dir_len > 0) ? [[NSString alloc] initWithBytes:dir_ptr length:dir_len encoding:NSUTF8StringEncoding] : @"";
    if (dir.length > 0) {
        int count = mvg_scan_dir_into(e, dir, nil);
        return (int64_t)count;
    }
    // Default merge order: user-imported presets first, then any local converted folder, then bundled originals.
    int total = 0;
    NSString* baseAppSupport = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAMP/Presets"];
    total += mvg_scan_dir_into(e, [baseAppSupport stringByAppendingPathComponent:@"Metal"], seen);
    total += mvg_scan_dir_into(e, [baseAppSupport stringByAppendingPathComponent:@"FactoryFragMetal"], seen);
    total += mvg_scan_dir_into(e, @"assets/presets", seen);
    return (int64_t)total;
}

uint64_t mvg_c_count(uint64_t eng) {
    if (!eng) return 0;
    MVGEngine* e = (__bridge MVGEngine*)(void*)(uintptr_t)eng;
    return (uint64_t)e.presetPaths.count;
}

uint64_t mvg_c_name(uint64_t eng, uint64_t idx, uint8_t* out, size_t out_cap) {
    if (!eng || !out || out_cap == 0) return 0;
    MVGEngine* e = (__bridge MVGEngine*)(void*)(uintptr_t)eng;
    if (idx >= e.presetNames.count) return 0;
    const char* s = e.presetNames[(NSUInteger)idx].UTF8String;
    size_t len = strlen(s);
    if (len > out_cap - 1) len = out_cap - 1;
    memcpy(out, s, len);
    out[len] = 0;
    return (uint64_t)len;
}

uint64_t mvg_c_select(uint64_t eng, uint64_t idx) {
    if (!eng) return 0;
    MVGEngine* e = (__bridge MVGEngine*)(void*)(uintptr_t)eng;
    NSNumber* cached = e.handleByIx[@(idx)];
    if (cached) return cached.unsignedLongLongValue;
    if (idx >= e.presetPaths.count) return 0;
    NSString* mp = e.presetPaths[(NSUInteger)idx];
    NSString* jp = [[mp stringByDeletingPathExtension] stringByAppendingPathExtension:@"json"];
    NSString* msl = [NSString stringWithContentsOfFile:mp encoding:NSUTF8StringEncoding error:nil];
    NSString* meta = [NSString stringWithContentsOfFile:jp encoding:NSUTF8StringEncoding error:nil] ?: @"{}";
    if (!msl) return 0;
    char err[512] = {0};
    uint64_t h = mvg_shader_compile((void*)(uintptr_t)eng, msl.UTF8String, meta.UTF8String, err, sizeof(err));
    if (h) e.handleByIx[@(idx)] = @(h);
    return h;
}

void mvg_c_audio(uint64_t eng, float bass, float mid, float treb, float vol, const float* wave, size_t wave_len, const float* spec, size_t spec_len) {
    if (!eng) return;
    MVGEngine* e = (__bridge MVGEngine*)(void*)(uintptr_t)eng;
    float raws[4] = {bass, mid, treb, vol};
    for (int i = 0; i < 4; i++) {
        float r = fmaxf(0.01f, raws[i]);
        float prev = e->attState[i];
        float next = prev * 0.88f + r * 0.12f;
        if (next < 0.05f) next = 0.05f;
        e->attState[i] = next;
        e->audioBands[i] = raws[i];
        e->audioBands[4 + i] = r / next;
    }
    int is_stereo = (wave != NULL && wave_len >= 512);
    for (int i = 0; i < 256; i++) {
        float l = 0.0f, r = 0.0f;
        if (is_stereo) {
            l = wave[2 * i];
            r = wave[2 * i + 1];
        } else if (wave != NULL && wave_len > 0) {
            size_t idx = (size_t)((float)i / 255.0f * (float)(wave_len - 1));
            l = wave[idx]; r = l;
        }
        e->leftWave[i] = l;
        e->rightWave[i] = r;
        e->waveSamples[i] = 0.5f * (l + r);
    }
    e.waveCount = 256;
    for (int b = 0; b < 128; b++) {
        e->stereoSpecL[b] = (spec != NULL && spec_len > (size_t)(2 * b + 1)) ? spec[2 * b] : 0.0f;
        e->stereoSpecR[b] = (spec != NULL && spec_len > (size_t)(2 * b + 1)) ? spec[2 * b + 1] : 0.0f;
    }
    float texData[256][4];
    for (int i = 0; i < 256; i++) {
        int bin = (i * 128) / 256;
        float specL = e->stereoSpecL[bin];
        float specR = e->stereoSpecR[bin];
        float specMix = (specL + specR) * 0.5f;
        // Audio texture RGBA16Float: R = left waveform norm, G = spectrum (0..1), B = right waveform norm, A = 1.
        texData[i][0] = fminf(1.0f, fmaxf(0.0f, e->leftWave[i] * 0.5f + 0.5f));
        texData[i][1] = fminf(1.0f, specMix * 0.6f);
        texData[i][2] = fminf(1.0f, fmaxf(0.0f, e->rightWave[i] * 0.5f + 0.5f));
        texData[i][3] = 1.0f;
    }
    [e.audioTex replaceRegion:MTLRegionMake2D(0, 0, 256, 1) mipmapLevel:0 withBytes:texData bytesPerRow:256 * 16];
}

int64_t mvg_c_render(uint64_t eng, uint64_t handle, double dt, uint64_t wait_flag) {
    return (int64_t)mvg_render_preset_frame((void*)(uintptr_t)eng, handle, dt, wait_flag ? 1 : 0);
}

uint64_t mvg_c_read_pixels(uint64_t eng, uint8_t* out, size_t out_len) {
    if (!eng || !out) return 0;
    MVGEngine* e = (__bridge MVGEngine*)(void*)(uintptr_t)eng;
    size_t need = (size_t)e.width * (size_t)e.height * 4u;
    if (out_len < need) return 0;
    mvg_copy_output_pixels((void*)(uintptr_t)eng, out, 0);
    return 1ULL;
}

uint64_t mvg_c_vis_diag(void) {
    @autoreleasepool {
        uint64_t flags = 0;
        BOOL active = [NSApp isActive];
        if (active) flags |= 4ULL;
        for (NSWindow* w in [NSApp windows]) {
            NSString* t = w.title ?: @"";
            if ([t rangeOfString:@"Visualization"].location != NSNotFound) {
                flags |= 1ULL;
                if (w.styleMask & NSWindowStyleMaskFullScreen) flags |= 2ULL;
                flags |= ((uint64_t)(w.frame.size.width) << 16);
                break;
            }
        }
        return flags;
    }
}

void mvg_c_crossfade(uint64_t eng, double dur) {
    mvg_crossfade_start((void*)(uintptr_t)eng, dur);
}
