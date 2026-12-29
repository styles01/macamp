// What the tap does when processes come, go and fail, against a Core Audio made up here. No real tap is
// ever made: that would put macOS's question in front of the person. Run by check.sh.
#include <CoreAudio/AudioHardwareTapping.h>
#include <CoreAudio/CATapDescription.h>
#include <CoreAudio/CoreAudio.h>
#include <Foundation/Foundation.h>
#include <libproc.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

#define SURE(x) do { if (!(x)) { printf("failed: %s (taps.m:%d) in %s\n", #x, __LINE__, story); exit(1); } } while (0)
static char story[100] = "";

// Soloist is pid 10, its child 11. A process object is 100 + pid.
static bool alive[2], plays;
static double rate;
static bool stalled;
static int taps, devices, procs, made_devices, calls, fatal_call, settings;
static bool muted;
static uint32_t tapped;
static AudioDeviceIOProc heard;
static void *context;
static bool started;
static uint64_t clock_ns;
static void (^asking)(void); // what happens while macOS asks

static bool dead(void) { return ++calls == fatal_call; }

static OSStatus fake_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 n, const void *q, UInt32 *size, void *out) {
    (void)n; (void)size;
    if (dead()) return kAudioHardwareBadObjectError;
    switch (a->mSelector) {
    case kAudioHardwarePropertyTranslatePIDToProcessObject: {
        pid_t p = *(const pid_t *)q;
        *(AudioObjectID *)out = (p == 10 || p == 11) && alive[p - 10] ? 100 + (AudioObjectID)p : 0;
        return 0; }
    case kAudioProcessPropertyIsRunningOutput: *(UInt32 *)out = plays; return 0;
    case kAudioTapPropertyUID: *(CFStringRef *)out = CFSTR("tap"); return 0;
    case kAudioTapPropertyFormat:
        SURE(o == 5 && taps == 1);
        *(AudioStreamBasicDescription *)out = (AudioStreamBasicDescription){rate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked, 8, 1, 8, 2, 32, 0};
        return 0;
    }
    SURE(!"another property");
    return 0;
}
static void remember(CATapDescription *d) {
    tapped = 0;
    for (NSNumber *x in d.processes) tapped |= 1u << (x.unsignedIntValue - 110);
    muted = d.muteBehavior == CATapMuted;
    SURE(d.privateTap && !d.exclusive && d.mixdown);
}
static OSStatus fake_setting(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 n, const void *q, UInt32 size, const void *in) {
    (void)o; (void)a; (void)n; (void)q; (void)size;
    if (dead()) return kAudioHardwareBadObjectError;
    remember(*(CATapDescription *const *)in);
    settings++;
    return 0;
}
static OSStatus fake_tap(CATapDescription *d, AudioObjectID *out) {
    if (dead()) return 'nope';
    if (asking) asking();
    remember(d);
    SURE(!taps++);
    *out = 5;
    return 0;
}
static OSStatus fake_untap(AudioObjectID o) { SURE(o == 5 && taps-- == 1 && !devices); tapped = 0; return 0; }
static OSStatus fake_device(CFDictionaryRef d, AudioObjectID *out) {
    SURE([((NSDictionary *)d)[@"private"] boolValue] && ((NSDictionary *)d)[@"subdevices"] == nil);
    if (dead()) return 'nope';
    SURE(!devices++);
    made_devices++;
    *out = 6;
    return 0;
}
static OSStatus fake_undevice(AudioObjectID o) { SURE(o == 6 && devices-- == 1 && !procs); return 0; }
static OSStatus fake_proc(AudioObjectID o, AudioDeviceIOProc p, void *c, AudioDeviceIOProcID *id) {
    (void)o;
    if (dead()) return 'nope';
    procs++;
    heard = p;
    context = c;
    *id = p;
    return 0;
}
static OSStatus fake_unproc(AudioObjectID o, AudioDeviceIOProcID p) { (void)o; (void)p; SURE(procs-- == 1 && !started); return 0; }
static OSStatus fake_start(AudioObjectID o, AudioDeviceIOProcID p) { (void)o; (void)p; if (dead()) return 'nope'; started = true; return 0; }
static OSStatus fake_stop(AudioObjectID o, AudioDeviceIOProcID p) { (void)o; (void)p; started = false; return 0; }
static int fake_below(pid_t p, void *out, int size) { (void)size; if (p != 10) return 0; *(pid_t *)out = 11; return 1; }
static uint64_t fake_time(clockid_t c) { (void)c; return clock_ns; }

#define AudioObjectGetPropertyData fake_get
#define AudioObjectSetPropertyData fake_setting
#define AudioHardwareCreateProcessTap fake_tap
#define AudioHardwareDestroyProcessTap fake_untap
#define AudioHardwareCreateAggregateDevice fake_device
#define AudioHardwareDestroyAggregateDevice fake_undevice
#define AudioDeviceCreateIOProcID fake_proc
#define AudioDeviceDestroyIOProcID fake_unproc
#define AudioDeviceStart fake_start
#define AudioDeviceStop fake_stop
#define proc_listchildpids fake_below
#define clock_gettime_nsec_np fake_time
#define FAKE_QUEUE
struct sm_tap;
static uint64_t due;
static void later(struct sm_tap *t, uint32_t ms) { (void)t; due = clock_ns + ms * 1000000ull; }
#include "tap.m"

static struct sm_tap *t;
static float tone[2 * 960];
static uint64_t frames, nonzero;
static bool freed;

// 10 ms at a time: the queue, the tap, the reader.
static void go(int ms) {
    for (; ms > 0; ms -= 10) {
        if (due && clock_ns >= due) { due = 0; freed = t->closing; step(t); if (freed) return; }
        if (started && !stalled) {
            uint32_t n = (uint32_t)(rate / 100);
            AudioBufferList list = {1, {{2, n * 8, tone}}};
            heard(6, NULL, &list, NULL, NULL, NULL, context);
        }
        static float out[2 * 1024];
        uint64_t n;
        while ((n = sm_tap_read(t, out, 2048))) {
            frames += n;
            for (uint64_t i = 0; i < 2 * n; i++) { nonzero += out[i] != 0; SURE(fabsf(out[i]) < 0.6f); }
        }
        clock_ns += 10 * MS;
    }
}
static void begin(void) {
    alive[0] = alive[1] = plays = stalled = false;
    rate = 48000;
    calls = fatal_call = settings = made_devices = 0;
    frames = nonzero = 0;
    clock_ns = 1000 * MS;
    freed = false;
    t = sm_tap_new(10, true);
}
static void finish(void) {
    sm_tap_free(t);
    go(1100);
    SURE(freed && !taps && !devices && !procs && !due);
}
static struct sm_tap_state state(void) { struct sm_tap_state st; sm_tap_state(t, &st); return st; }

int main(void) {
    for (int i = 0; i < 960; i++) tone[2 * i] = tone[2 * i + 1] = 0.5f;

    snprintf(story, sizeof story, "a life");
    begin();
    go(500);
    SURE(!taps && !state().open && state().quiet_ms == UINT64_MAX); // nobody there yet
    alive[0] = plays = true;
    go(30);
    SURE(taps && muted && tapped == 1 && state().open);
    frames = 0;
    go(1000);
    SURE(frames > 44000 && frames < 44200 && nonzero && state().quiet_ms < 20);
    alive[1] = true; // a child: the same tap takes it too, and its sound goes on
    go(300);
    SURE(tapped == 3 && settings == 1 && made_devices == 1);
    rate = 44100; // another output, another rate
    go(300);
    frames = 0;
    go(1000);
    SURE(made_devices == 2 && frames == 44100);
    rate = 96000;
    go(300);
    frames = 0;
    go(1000);
    SURE(made_devices == 3 && frames > 44000 && frames < 44200);
    stalled = true; // the device under it went
    go(1600);
    SURE(made_devices == 4);
    stalled = false;
    frames = 0;
    go(1000);
    SURE(frames > 43000);
    plays = false; // it pauses and nothing comes: that is all right
    stalled = true;
    go(5000);
    SURE(made_devices <= 5 && taps && state().open && state().quiet_ms >= 4900);
    alive[0] = alive[1] = false; // it crashed
    go(300);
    SURE(!taps && !devices && !state().open);
    alive[0] = plays = true; // and was started again (here: with the same pid)
    stalled = false;
    go(100);
    SURE(taps && state().open);
    finish();

    snprintf(story, sizeof story, "it is closed while macOS asks");
    begin();
    alive[0] = plays = true;
    asking = ^{ sm_tap_free(t); };
    go(100);
    asking = nil;
    SURE(freed && !taps && !devices);

    // Any call may fail: then it is heard by itself, nothing is left, and a second later it works.
    int k = 1;
    for (;; k++) {
        snprintf(story, sizeof story, "call %d fails", k);
        begin();
        alive[0] = plays = true;
        fatal_call = k;
        go(20);
        bool hit = calls >= k;
        if (state().error) SURE(!taps && !devices && !procs);
        alive[1] = true;
        go(400);
        hit = hit || calls >= k;
        fatal_call = 0;
        go(2500);
        SURE(taps && devices && started && !state().error && state().open && muted && tapped == 3);
        finish();
        if (!hit) break;
    }
    printf("taps: a life, a refusal to wait, %d failing calls: nothing left behind\nok\n", k - 1);
}
