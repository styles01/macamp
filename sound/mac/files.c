// Sound files through macOS: any format Core Audio reads, as stereo f32 at 44.1 kHz.
//
// ExtendedAudioFile decodes at the file's own rate, and a converter of ours changes the rate. One
// ExtendedAudioFile could do both, but then a seek in a compressed file lands beside its frame.
#include "sound_mac.h"
#include <AudioToolbox/AudioToolbox.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define RATE 44100.0
#define MOST_CHANNELS 32
#define BLOCK 4096
// Read again and thrown away before the frame asked for, so that the resampler's filter is full.
#define RUN_UP 4096

struct sm_file {
    AudioFileID file;
    ExtAudioFileRef ext;
    double rate;
    uint32_t channels;
    uint32_t format;
    int64_t native_frames;
    // After this many frames of ours, `native_step` whole frames of the file have gone by.
    int64_t our_step, native_step;
    int64_t length, at;
    float mix[MOST_CHANNELS][2];
    float *scratch;
    // Only when the file has another rate than ours:
    AudioConverterRef resampler;
    float *feed;
    char *path;
    size_t path_len;
};

static int64_t gcd(int64_t a, int64_t b) {
    while (b) { int64_t t = a % b; a = b; b = t; }
    return a;
}

// How loud each speaker of a surround file is on our left and right.
static void speaker(AudioChannelLabel label, float *l, float *r) {
    const float half = 0.70710678f;
    switch (label) {
    case kAudioChannelLabel_Left: case kAudioChannelLabel_LeftTotal: *l = 1; break;
    case kAudioChannelLabel_Right: case kAudioChannelLabel_RightTotal: *r = 1; break;
    case kAudioChannelLabel_Center: case kAudioChannelLabel_Mono: *l = *r = half; break;
    case kAudioChannelLabel_LeftSurround: case kAudioChannelLabel_RearSurroundLeft:
    case kAudioChannelLabel_LeftSurroundDirect: case kAudioChannelLabel_LeftCenter:
    case kAudioChannelLabel_LeftWide: *l = half; break;
    case kAudioChannelLabel_RightSurround: case kAudioChannelLabel_RearSurroundRight:
    case kAudioChannelLabel_RightSurroundDirect: case kAudioChannelLabel_RightCenter:
    case kAudioChannelLabel_RightWide: *r = half; break;
    case kAudioChannelLabel_CenterSurround: *l = *r = 0.5f; break;
    default: break; // the deep-effects channel and what we don't know
    }
}

static void plan_mix(struct sm_file *f) {
    memset(f->mix, 0, sizeof f->mix);
    if (f->channels == 1) { f->mix[0][0] = f->mix[0][1] = 1; return; }
    if (f->channels == 2) { f->mix[0][0] = f->mix[1][1] = 1; return; }

    UInt32 size = 0;
    AudioChannelLayout *layout = NULL;
    if (!ExtAudioFileGetPropertyInfo(f->ext, kExtAudioFileProperty_FileChannelLayout, &size, NULL) && size) {
        layout = calloc(1, size);
        if (layout && ExtAudioFileGetProperty(f->ext, kExtAudioFileProperty_FileChannelLayout, &size, layout)) {
            free(layout);
            layout = NULL;
        }
    }
    AudioChannelLayout *full = layout;
    if (layout && layout->mChannelLayoutTag != kAudioChannelLayoutTag_UseChannelDescriptions) {
        bool bits = layout->mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelBitmap;
        AudioFormatPropertyID what =
            bits ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag;
        const void *key = bits ? (void *)&layout->mChannelBitmap : (void *)&layout->mChannelLayoutTag;
        full = NULL;
        if (!AudioFormatGetPropertyInfo(what, 4, key, &size) && size) {
            full = calloc(1, size);
            if (full && AudioFormatGetProperty(what, 4, key, &size, full)) { free(full); full = NULL; }
        }
    }
    float total[2] = {0, 0};
    if (full && full->mNumberChannelDescriptions >= f->channels) {
        for (uint32_t c = 0; c < f->channels; c++) {
            speaker(full->mChannelDescriptions[c].mChannelLabel, &f->mix[c][0], &f->mix[c][1]);
            total[0] += f->mix[c][0];
            total[1] += f->mix[c][1];
        }
    }
    if (full != layout) free(full);
    free(layout);
    if (total[0] == 0 || total[1] == 0) {
        // No layout: the first two are nearly always left and right.
        memset(f->mix, 0, sizeof f->mix);
        f->mix[0][0] = f->mix[1][1] = 1;
        return;
    }
    // Quieter, so that all speakers at once can't pass full scale.
    float most = total[0] > total[1] ? total[0] : total[1];
    for (uint32_t c = 0; c < f->channels; c++) { f->mix[c][0] /= most; f->mix[c][1] /= most; }
}

static int32_t set_up(struct sm_file *f, struct sm_file_info *info) {
    AudioStreamBasicDescription in = {0};
    UInt32 size = sizeof in;
    OSStatus e = ExtAudioFileGetProperty(f->ext, kExtAudioFileProperty_FileDataFormat, &size, &in);
    if (e) return e;
    if (in.mChannelsPerFrame == 0 || in.mChannelsPerFrame > MOST_CHANNELS || !(in.mSampleRate >= 1000) ||
        in.mSampleRate > 1e6)
        return kAudioFileUnsupportedDataFormatError;
    f->rate = in.mSampleRate;
    f->channels = in.mChannelsPerFrame;
    f->format = in.mFormatID;

    AudioStreamBasicDescription own = {
        .mSampleRate = f->rate, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked,
        .mBytesPerPacket = 4 * f->channels, .mFramesPerPacket = 1, .mBytesPerFrame = 4 * f->channels,
        .mChannelsPerFrame = f->channels, .mBitsPerChannel = 32,
    };
    e = ExtAudioFileSetProperty(f->ext, kExtAudioFileProperty_ClientDataFormat, sizeof own, &own);
    if (e) return e;
    if (f->rate != RATE) {
        AudioStreamBasicDescription ours = own;
        ours.mSampleRate = RATE;
        e = AudioConverterNew(&own, &ours, &f->resampler);
        if (e) return e;
        UInt32 best = kAudioConverterQuality_Max;
        AudioConverterSetProperty(f->resampler, kAudioConverterSampleRateConverterQuality, sizeof best, &best);
        f->feed = malloc(sizeof(float) * BLOCK * f->channels);
        if (!f->feed) return kAudio_MemFullError;
    }

    SInt64 frames = 0;
    size = sizeof frames;
    e = ExtAudioFileGetProperty(f->ext, kExtAudioFileProperty_FileLengthFrames, &size, &frames);
    if (e) return e;
    f->native_frames = frames < 0 ? 0 : frames;
    int64_t whole = (int64_t)(f->rate + 0.5);
    if ((double)whole != f->rate) { f->our_step = 0; f->native_step = 0; }
    else {
        int64_t d = gcd(whole, (int64_t)RATE);
        f->our_step = (int64_t)RATE / d;
        f->native_step = whole / d;
    }
    f->length = (int64_t)((double)f->native_frames * RATE / f->rate + 0.999999);
    plan_mix(f);
    f->scratch = malloc(sizeof(float) * BLOCK * f->channels);
    if (!f->scratch) return kAudio_MemFullError;

    info->frames = (uint64_t)f->length;
    info->rate = f->rate;
    info->channels = f->channels;
    info->format = in.mFormatID;
    info->bits = in.mBitsPerChannel;
    if (in.mFormatID == kAudioFormatAppleLossless || in.mFormatID == kAudioFormatFLAC) {
        static const uint32_t depth[] = {0, 16, 20, 24, 32};
        info->bits = in.mFormatFlags < 5 ? depth[in.mFormatFlags] : 0;
    }
    UInt32 bits = 0;
    size = sizeof bits;
    info->bit_rate = AudioFileGetProperty(f->file, kAudioFilePropertyBitRate, &size, &bits) ? 0 : bits;
    return 0;
}

static int32_t reopen(struct sm_file *f) {
    if (f->ext) { ExtAudioFileDispose(f->ext); f->ext = NULL; }
    if (f->file) { AudioFileClose(f->file); f->file = NULL; }
    if (f->resampler) { AudioConverterDispose(f->resampler); f->resampler = NULL; }
    free(f->scratch); f->scratch = NULL;
    free(f->feed); f->feed = NULL;
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)f->path, (CFIndex)f->path_len, false);
    if (!url) return kAudioFileInvalidFileError;
    int32_t e = AudioFileOpenURL(url, kAudioFileReadPermission, 0, &f->file);
    CFRelease(url);
    if (!e) e = ExtAudioFileWrapAudioFileID(f->file, false, &f->ext);
    if (!e) {
        struct sm_file_info info = {0};
        e = set_up(f, &info);
    }
    return e;
}

int32_t sm_file_open(const uint8_t *path, size_t len, struct sm_file_info *info, struct sm_file **out) {
    *out = NULL;
    // Core Audio has one vague answer for a file that isn't there.
    char *name = strndup((const char *)path, len);
    bool there = name && access(name, R_OK) == 0;
    free(name);
    if (!there) return SM_NO_ENTRY;
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, path, (CFIndex)len, false);
    if (!url) return kAudioFileInvalidFileError;
    struct sm_file *f = calloc(1, sizeof *f);
    if (!f) { CFRelease(url); return kAudio_MemFullError; }
    f->path = strndup((const char *)path, len);
    f->path_len = len;
    if (!f->path) { free(f); CFRelease(url); return kAudio_MemFullError; }
    int32_t e = AudioFileOpenURL(url, kAudioFileReadPermission, 0, &f->file);
    CFRelease(url);
    if (!e) e = ExtAudioFileWrapAudioFileID(f->file, false, &f->ext);
    if (!e) e = set_up(f, info);
    if (e) { sm_file_close(f); return e; }
    *out = f;
    return 0;
}

void sm_file_close(struct sm_file *f) {
    if (!f) return;
    if (f->ext) ExtAudioFileDispose(f->ext);
    if (f->file) AudioFileClose(f->file);
    if (f->resampler) AudioConverterDispose(f->resampler);
    free(f->scratch);
    free(f->feed);
    free(f->path);
    free(f);
}

// Hands the resampler its next frames, at the file's rate.
static OSStatus feed(AudioConverterRef c, UInt32 *packets, AudioBufferList *list,
                     AudioStreamPacketDescription **descriptions, void *context) {
    (void)c;
    (void)descriptions;
    struct sm_file *f = context;
    UInt32 n = *packets < BLOCK ? *packets : BLOCK;
    AudioBufferList mine = {1, {{f->channels, n * f->channels * 4, f->feed}}};
    OSStatus e = ExtAudioFileRead(f->ext, &n, &mine);
    if (e) n = 0;
    *packets = n;
    list->mBuffers[0].mNumberChannels = f->channels;
    list->mBuffers[0].mDataByteSize = n * f->channels * 4;
    list->mBuffers[0].mData = f->feed;
    return e;
}

static OSStatus next(struct sm_file *f, UInt32 *n) {
    AudioBufferList list = {1, {{f->channels, *n * f->channels * 4, f->scratch}}};
    if (!f->resampler) return ExtAudioFileRead(f->ext, n, &list);
    return AudioConverterFillComplexBuffer(f->resampler, feed, f, n, &list, NULL);
}

// Reads whole frames of ours; `out` may be NULL to skip them.
static int64_t pull(struct sm_file *f, float *out, int64_t want) {
    int64_t done = 0;
    while (done < want) {
        UInt32 n = want - done < BLOCK ? (UInt32)(want - done) : BLOCK;
        OSStatus e = next(f, &n);
        if (e) return done ? done : -(int64_t)(e < 0 ? -(int64_t)e : (int64_t)e);
        if (n == 0) break;
        if (out) {
            float *o = out + done * 2;
            const float *s = f->scratch;
            if (f->channels == 2) memcpy(o, s, n * 8);
            else if (f->channels == 1) for (UInt32 i = 0; i < n; i++) o[i * 2] = o[i * 2 + 1] = s[i];
            else for (UInt32 i = 0; i < n; i++, s += f->channels) {
                float l = 0, r = 0;
                for (uint32_t c = 0; c < f->channels; c++) { l += s[c] * f->mix[c][0]; r += s[c] * f->mix[c][1]; }
                o[i * 2] = l;
                o[i * 2 + 1] = r;
            }
        }
        done += n;
    }
    f->at += done;
    return done;
}

int64_t sm_file_read(struct sm_file *f, float *out, size_t samples) { return pull(f, out, (int64_t)(samples / 2)); }

static bool aac_format(uint32_t format) {
    // 'aac ' LC, 'aach' HE, 'aacp' HE v2, 'aacl' LD, 'aace' ELD and the other AAC variants.
    return (format & 0xFFFFFF00u) == 0x61616300u;
}

int32_t sm_file_seek(struct sm_file *f, uint64_t to) {
    int64_t frame = to > (uint64_t)f->length ? f->length : (int64_t)to;
    int aac = aac_format(f->format);
    // Seek in the container, then read and throw away only the bounded run-up before the target.
    // That refills our resampler and settles the decoder's overlap state without touching `frame`
    // frames of audio. `from` is a whole number of our_step frames so it maps to an exact native
    // frame and the discard lands on `frame` to the sample.
    int64_t from = frame, native = frame;
    if (f->rate != RATE || aac) {
        from = frame > RUN_UP ? frame - RUN_UP : 0;
        if (f->our_step) {
            from -= from % f->our_step;
            native = from / f->our_step * f->native_step;
        } else {
            native = (int64_t)((double)from * f->rate / RATE + 0.5);
        }
    }
    if (aac && from == 0) {
        // ExtAudioFileSeek(0) on an AAC stream skips the encoder priming trim. A fresh decoder
        // already sits at exact frame 0; the skip below is still bounded by RUN_UP + our_step.
        OSStatus e = reopen(f);
        if (e) return e;
        f->at = 0;
    } else {
        OSStatus e = ExtAudioFileSeek(f->ext, native);
        if (e) return e;
        if (f->resampler) AudioConverterReset(f->resampler);
        f->at = from;
    }
    if (frame > from) {
        int64_t n = pull(f, NULL, frame - from);
        if (n < 0) return (int32_t)n;
    }
    return 0;
}
