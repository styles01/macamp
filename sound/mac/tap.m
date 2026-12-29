// The sound of one other process and its children, taken out of the Mac's output before it is heard (a
// Core Audio process tap, muted) and handed over as stereo f32 at 44.1 kHz. For Spotify's Soloist.
//
// `queue` looks at the process and the tap every so often and does what is due; `callback` only copies
// into a ring; `sm_tap_read` empties it. Making a tap waits for as long as macOS asks the person for
// permission, so that is the queue's, and nobody ever waits for the queue: `sm_tap_free` only tells it
// to end. Nothing runs, and nothing is allocated, before `sm_tap_new`.
// If anything fails, the tap goes: then the process is heard by itself again. macOS does the same when
// we crash, as tap and aggregate are private to us.
#include "sound_mac.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/AudioHardwareTapping.h>
#include <CoreAudio/CATapDescription.h>
#include <CoreAudio/CoreAudio.h>
#include <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <libproc.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define RING (1u << 16) // frames, a power of two: more than a second at 48 kHz
#define MOST 16         // processes in one tap
#define MS 1000000ull   // in ns

struct sm_tap {
    pid_t pid;
    bool mute;
    AudioObjectID tap, device; // `device` is an aggregate of nothing but the tap
    AudioDeviceIOProcID proc;
    AudioObjectID inside_of[MOST]; // the process objects tapped now
    uint32_t count;
    double rate;
    uint64_t beats_seen, beat_at;
    dispatch_queue_t queue;
    float *ring;
    // Set by the queue. With every new device begins a turn: a rate, and the frame it begins with.
    _Atomic uint64_t turn, turn_from, opened;
    _Atomic uint32_t turn_rate;
    _Atomic int32_t error;
    _Atomic bool closing, gate;
    // The callback's: `sounded` is the time of the last sample that wasn't 0.
    _Alignas(128) _Atomic uint64_t written, beats, sounded;
    _Atomic bool inside;
    // The reader's.
    _Alignas(128) _Atomic uint64_t read;
    uint64_t turn_read;
    AudioConverterRef resampler;
    float feed[2 * 512];
};

static uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static OSStatus callback(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *at,
                         AudioBufferList *out, const AudioTimeStamp *due, void *context) {
    (void)device; (void)now; (void)at; (void)out; (void)due;
    struct sm_tap *t = context;
    atomic_store(&t->inside, true);
    if (atomic_load(&t->gate) && in->mNumberBuffers && in->mBuffers[0].mNumberChannels == 2 && in->mBuffers[0].mData) {
        const float *from = in->mBuffers[0].mData;
        uint64_t n = in->mBuffers[0].mDataByteSize / 8, written = atomic_load_explicit(&t->written, memory_order_relaxed);
        // Before the ring is asked for room: whether there is sound must be known when nobody reads, too.
        for (uint64_t i = 0; i < 2 * n; i++)
            if (from[i] != 0) { atomic_store_explicit(&t->sounded, now_ns(), memory_order_relaxed); break; }
        uint64_t room = RING - (written - atomic_load_explicit(&t->read, memory_order_acquire));
        if (n > room) n = room; // nobody reads: what comes too late is lost
        uint64_t slot = written % RING, piece = RING - slot < n ? RING - slot : n;
        memcpy(t->ring + 2 * slot, from, piece * 8);
        memcpy(t->ring, from + 2 * piece, (n - piece) * 8);
        atomic_store_explicit(&t->written, written + n, memory_order_release);
        atomic_fetch_add_explicit(&t->beats, 1, memory_order_relaxed);
    }
    atomic_store(&t->inside, false);
    return noErr;
}

static OSStatus get(AudioObjectID object, AudioObjectPropertySelector what, UInt32 asked, const void *question, void *out, UInt32 size) {
    AudioObjectPropertyAddress a = {what, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    return AudioObjectGetPropertyData(object, &a, asked, question, &size, out);
}

// Core Audio's objects for `pid` and everything below it. A process has one once it has touched sound.
static uint32_t find(pid_t pid, AudioObjectID *out, uint32_t n, int depth) {
    AudioObjectID object = 0;
    if (n < MOST && !get(kAudioObjectSystemObject, kAudioHardwarePropertyTranslatePIDToProcessObject, sizeof pid, &pid, &object, sizeof object) && object)
        out[n++] = object;
    pid_t below[64];
    int many = depth < 4 ? proc_listchildpids(pid, below, sizeof below) : 0;
    for (int i = 0; i < many && i < 64; i++) n = find(below[i], out, n, depth + 1);
    return n;
}

static void close_device(struct sm_tap *t) {
    atomic_store(&t->gate, false);
    for (int i = 0; i < 200 && atomic_load(&t->inside); i++) usleep(500);
    if (t->proc) {
        AudioDeviceStop(t->device, t->proc);
        AudioDeviceDestroyIOProcID(t->device, t->proc);
    }
    if (t->device) AudioHardwareDestroyAggregateDevice(t->device);
    t->proc = NULL;
    t->device = 0;
    t->opened = 0;
}

static void close_tap(struct sm_tap *t) {
    close_device(t);
    if (t->tap) AudioHardwareDestroyProcessTap(t->tap);
    t->tap = 0;
    t->count = 0;
}

static CATapDescription *description(struct sm_tap *t, const AudioObjectID *objects, uint32_t n) {
    NSMutableArray *list = [NSMutableArray array];
    for (uint32_t i = 0; i < n; i++) [list addObject:@(objects[i])];
    CATapDescription *d = [[[CATapDescription alloc] initStereoMixdownOfProcesses:list] autorelease];
    d.name = @"Bloodify";
    d.privateTap = YES;
    d.muteBehavior = t->mute ? CATapMuted : CATapUnmuted;
    return d;
}

static OSStatus open_device(struct sm_tap *t) {
    AudioStreamBasicDescription f = {0};
    OSStatus e = get(t->tap, kAudioTapPropertyFormat, 0, NULL, &f, sizeof f);
    if (e) return e;
    if (f.mChannelsPerFrame != 2 || f.mBytesPerFrame != 8 || !(f.mFormatFlags & kAudioFormatFlagIsFloat) || f.mSampleRate < 8000)
        return kAudioFormatUnsupportedDataFormatError;
    CFStringRef uid = NULL;
    if ((e = get(t->tap, kAudioTapPropertyUID, 0, NULL, &uid, sizeof uid))) return e;
    NSDictionary *what = @{
        @kAudioAggregateDeviceNameKey: @"Bloodify", @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
        @kAudioAggregateDeviceIsPrivateKey: @YES,
        @kAudioAggregateDeviceTapListKey: @[@{@kAudioSubTapUIDKey: (NSString *)uid}],
    };
    CFRelease(uid);
    if ((e = AudioHardwareCreateAggregateDevice((CFDictionaryRef)what, &t->device))) return e;
    if ((e = AudioDeviceCreateIOProcID(t->device, callback, t, &t->proc))) return e;
    t->rate = f.mSampleRate;
    t->beats_seen = t->beats;
    t->beat_at = t->opened = now_ns();
    t->turn_from = t->written; // what is older has another rate
    t->turn_rate = (uint32_t)(f.mSampleRate + 0.5);
    atomic_fetch_add(&t->turn, 1);
    atomic_store(&t->gate, true);
    return AudioDeviceStart(t->device, t->proc);
}

// Looks at everything and does what is due: a tap when there is something to tap, another list when a
// child came or went, a new device when the rate changed or no sound has come through for a second.
// Answers in how many ms to look again.
static uint32_t look(struct sm_tap *t) {
    uint64_t now = now_ns();
    AudioObjectID objects[MOST];
    uint32_t n = t->pid > 0 ? find(t->pid, objects, 0, 0) : 0;
    if (!n) { // not yet, or no more
        if (t->tap) close_tap(t);
        return 20;
    }
    @autoreleasepool {
        OSStatus e = 0;
        bool same = t->tap && n == t->count && !memcmp(objects, t->inside_of, n * sizeof *objects);
        if (!same) {
            CATapDescription *d = description(t, objects, n);
            AudioObjectPropertyAddress a = {kAudioTapPropertyDescription, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
            if (t->tap && AudioObjectSetPropertyData(t->tap, &a, 0, NULL, sizeof d, &d)) close_tap(t);
            if (!t->tap) e = AudioHardwareCreateProcessTap(d, &t->tap);
            memcpy(t->inside_of, objects, sizeof objects);
            t->count = n;
        }
        if (t->closing) return 0; // it ended while macOS was asking
        // A process that plays nothing may well be silent.
        UInt32 plays = 0;
        for (uint32_t i = 0; i < n && !plays; i++) get(objects[i], kAudioProcessPropertyIsRunningOutput, 0, NULL, &plays, sizeof plays);
        if (t->beats != t->beats_seen || !plays) { t->beats_seen = t->beats; t->beat_at = now; }
        AudioStreamBasicDescription f = {0};
        if (!e && t->device && (now - t->beat_at > 1000 * MS || get(t->tap, kAudioTapPropertyFormat, 0, NULL, &f, sizeof f) || f.mSampleRate != t->rate))
            close_device(t);
        if (!e && !t->device) e = open_device(t);
        t->error = e;
        if (e) {
            close_tap(t);
            return 1000; // not over and over
        }
    }
    return 250;
}

static void later(struct sm_tap *t, uint32_t ms);

static void step(struct sm_tap *t) {
    if (!t->closing) { later(t, look(t)); return; }
    // The only step that is ever on its way is this one, so nothing comes after it.
    close_tap(t);
    if (t->resampler) AudioConverterDispose(t->resampler);
    if (t->queue) dispatch_release(t->queue);
    free(t->ring);
    free(t);
}

#ifndef FAKE_QUEUE // the checks bring their own
static void later(struct sm_tap *t, uint32_t ms) {
    if (!t->queue) t->queue = dispatch_queue_create("bloodify.tap", DISPATCH_QUEUE_SERIAL);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms * MS)), t->queue, ^{ step(t); });
}
#endif

struct sm_tap *sm_tap_new(int32_t pid, bool mute) {
    struct sm_tap *t = aligned_alloc(128, (sizeof *t + 127) / 128 * 128);
    if (!t) return NULL;
    memset(t, 0, sizeof *t);
    t->pid = pid;
    t->mute = mute;
    t->ring = malloc(RING * 8);
    if (!t->ring) { free(t); return NULL; }
    t->turn_rate = 44100;
    // A pid of 0 is nobody: only `sm_tap_put` brings sound.
    later(t, 0);
    return t;
}

void sm_tap_free(struct sm_tap *t) { if (t) t->closing = true; }

static uint32_t take(struct sm_tap *t, float *out, uint64_t most) {
    uint64_t read = atomic_load_explicit(&t->read, memory_order_relaxed), n = atomic_load_explicit(&t->written, memory_order_acquire) - read;
    if (n > most) n = most;
    uint64_t slot = read % RING, piece = RING - slot < n ? RING - slot : n;
    memcpy(out, t->ring + 2 * slot, piece * 8);
    memcpy(out + 2 * piece, t->ring, (n - piece) * 8);
    atomic_store_explicit(&t->read, read + n, memory_order_release);
    return (uint32_t)n;
}

static OSStatus feed(AudioConverterRef c, UInt32 *n, AudioBufferList *list, AudioStreamPacketDescription **d, void *context) {
    (void)c; (void)d;
    struct sm_tap *t = context;
    *n = take(t, t->feed, *n < 512 ? *n : 512);
    list->mBuffers[0] = (AudioBuffer){2, *n * 8, t->feed};
    return *n ? noErr : 1; // 1: nothing more for now, which isn't the end
}

uint64_t sm_tap_read(struct sm_tap *t, float *out, size_t samples) {
    uint64_t turn = atomic_load(&t->turn);
    if (turn != t->turn_read) {
        t->turn_read = turn;
        if (t->read < t->turn_from) atomic_store_explicit(&t->read, t->turn_from, memory_order_release);
        if (t->resampler) AudioConverterDispose(t->resampler);
        t->resampler = NULL;
        AudioStreamBasicDescription theirs = {t->turn_rate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked, 8, 1, 8, 2, 32, 0}, ours = theirs;
        ours.mSampleRate = 44100;
        if (t->turn_rate != 44100) AudioConverterNew(&theirs, &ours, &t->resampler);
    }
    if (!t->resampler) return take(t, out, samples / 2);
    UInt32 n = (UInt32)(samples / 2);
    AudioBufferList list = {1, {{2, n * 8, out}}};
    OSStatus e = AudioConverterFillComplexBuffer(t->resampler, feed, t, &n, &list, NULL);
    return e && e != 1 ? 0 : n;
}

void sm_tap_state(struct sm_tap *t, struct sm_tap_state *out) {
    uint64_t now = now_ns(), sounded = t->sounded, opened = t->opened, read = t->read, written = t->written;
    out->waiting = (written - read) * 44100 / t->turn_rate;
    out->quiet_ms = !sounded ? UINT64_MAX : now > sounded ? (now - sounded) / MS : 0;
    out->open_ms = opened && now > opened ? (now - opened) / MS : 0;
    out->error = t->error;
    out->open = opened != 0;
}

// The callback's work without a device, for tests.
void sm_tap_put(struct sm_tap *t, const float *in, size_t samples) {
    AudioBufferList list = {1, {{2, (UInt32)samples * 4, (void *)in}}};
    t->gate = true;
    callback(0, NULL, &list, NULL, NULL, NULL, t);
}
