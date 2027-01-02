#ifndef MACAMP_VIS_GPU_H
#define MACAMP_VIS_GPU_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Opaque Metal GPU visual engine (Apple Silicon / macOS). */

void* mvg_engine_create(uint32_t width, uint32_t height);
void mvg_engine_destroy(void* eng);
int mvg_engine_resize(void* eng, uint32_t width, uint32_t height);
uint32_t mvg_engine_width(void* eng);
uint32_t mvg_engine_height(void* eng);

/* Returns pointer (bridged void*) to id<MTLTexture> final output texture (BGRA8Unorm).
 * Lifetime owned by engine; safe to bind into Blood ui.Window.bind_external as MetalTexture. */
uint64_t mvg_output_texture_handle(void* eng);

/* Copy final frame RGBA8 or BGRA8 into caller buffer (row-major width*height*4). */
void mvg_copy_output_pixels(void* eng, uint8_t* out, int bgra_order);
int mvg_save_png(void* eng, const char* path);

/* Compile a translated Metal preset (with `md_fs` and `md_vs` entry points).
 * Returns opaque shader handle (>=1) or 0 on compile failure (error string copied to errbuf). */
uint64_t mvg_shader_compile(void* eng, const char* msl_source, const char* meta_json, char* errbuf, int errcap);
void mvg_shader_destroy(void* eng, uint64_t shader_handle);

/* Set audio levels (bass, mid, treb, vol and attack values) and waveform samples (up to 256 floats in [-1,1]). */
void mvg_set_overlays_enabled(void* eng, int enabled);
void mvg_set_audio(void* eng, float bass, float mid, float treb, float vol,
                   float bass_att, float mid_att, float treb_att, float vol_att,
                   const float* wave, int wave_count);

/* Advance EEL per-frame and render one frame on GPU. dt_seconds typical 1/60.
 * Returns 1 on success, 0 on failure. */
int mvg_render_preset_frame(void* eng, uint64_t shader_handle, double dt_seconds, int wait_complete);
int mvg_render_custom_msl_frame(void* eng, const char* msl_source, double time_s, double dt_seconds,
                                int feedback_enabled, float decay, int wait_complete, char* errbuf, int errcap);

/* Bind an original GLSL-style fragment shader body (`void mainImage(out float4 fragColor, in float2 fragCoord)`
 * written in MSL directly, or translated via Python tool into full MSL). For raw custom MSL with md_fs entry: */
uint64_t mvg_shader_compile_msl_only(void* eng, const char* msl_source, char* errbuf, int errcap);

#ifdef __cplusplus
}
#endif

#endif
