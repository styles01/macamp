#import <Foundation/Foundation.h>
#import "../visgpu/mac/vis_gpu.h"
#include <math.h>
#include <stdio.h>
#include <time.h>

static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec * 1e-9;
}

int main(int argc, const char* argv[]) {
    @autoreleasepool {
        if (argc < 4) {
            printf("usage: vis_probe <presets_metal_dir> <out_dir> <preset1> ... [frames]\n");
            return 2;
        }
        NSString* inDir = [NSString stringWithUTF8String:argv[1]];
        NSString* outDir = [NSString stringWithUTF8String:argv[2]];
        [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

        int W = 960, H = 540;
        void* eng = mvg_engine_create(W, H);
        if (getenv("MV_NO_OVERLAYS")) mvg_set_overlays_enabled(eng, 0);
        if (!eng) { printf("engine create failed\n"); return 1; }

        NSMutableArray<NSString*>* names = [NSMutableArray array];
        for (int i = 3; i < argc - 1; i++) [names addObject:[NSString stringWithUTF8String:argv[i]]];
        int frames = atoi(argv[argc - 1]);
        if (frames < 2 || frames > 2000) frames = 90;

        for (NSString* name in names) {
            NSString* mp = [inDir stringByAppendingPathComponent:[name stringByAppendingString:@".metal"]];
            NSString* jp = [inDir stringByAppendingPathComponent:[name stringByAppendingString:@".json"]];
            NSString* msl = [NSString stringWithContentsOfFile:mp encoding:NSUTF8StringEncoding error:nil];
            NSString* meta = [NSString stringWithContentsOfFile:jp encoding:NSUTF8StringEncoding error:nil];
            if (!msl) { printf("MISSING %s\n", mp.UTF8String); fflush(stdout); continue; }

            char err[2048] = {0};
            double c0 = now_sec();
            uint64_t sh = mvg_shader_compile(eng, msl.UTF8String, meta ? meta.UTF8String : "{}", err, sizeof(err));
            double c1 = now_sec();
            if (!sh) { printf("COMPILE_FAIL %s: %s\n", name.UTF8String, err); fflush(stdout); continue; }

            double r0 = now_sec();
            for (int f = 0; f < frames; f++) {
                double t = (double)f / 60.0;
                float beat = powf(fmaxf(0.0f, sinf((float)t * 12.566f)), 8.0f);
                float bass = 1.0f + beat * 0.35f;
                float mid = 1.0f + 0.2f * sinf((float)t * 4.3f) + beat * 0.15f;
                float treb = 0.95f + 0.2f * cosf((float)t * 7.1f);
                float wave[128];
                for (int i = 0; i < 128; i++) {
                    float u = (float)i / 127.0f;
                    wave[i] = 0.35f * sinf(u * 25.0f - (float)t * 9.0f) * (0.6f + beat) + 0.15f * sinf(u * 61.0f + (float)t * 5.0f);
                }
                mvg_set_audio(eng, bass, mid, treb, bass * 0.8f, bass * 0.9f, mid * 0.95f, treb * 0.95f, 1.0f, wave, 128);
                mvg_render_preset_frame(eng, sh, 1.0 / 60.0, (f == frames - 1));
            }
            double r1 = now_sec();
            NSString* outPng = [outDir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
            int ok = mvg_save_png(eng, outPng.UTF8String);
            double fps = (double)frames / (r1 - r0);
            printf("RENDERED %-50s frames=%d gpu_ms/frame=%.2f gpu_fps=%.0f compile_ms=%.0f png_ok=%d\n",
                   name.UTF8String, frames, (r1 - r0) * 1000.0 / frames, fps, (c1 - c0) * 1000.0, ok);
            fflush(stdout);
            mvg_shader_destroy(eng, sh);
        }
        mvg_engine_destroy(eng);
    }
    return 0;
}
