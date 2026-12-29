// What the speaker does when devices come, go and fail, against a Core Audio made up here: two
// outputs, a clock that stands until it is told to move, and every call able to fail. No real device
// is touched. Run by check.sh.
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <unistd.h>

#define SURE(x) do { if (!(x)) { printf("failed: %s (devices.c:%d) in %s\n", #x, __LINE__, story); exit(1); } } while (0)

enum { PHONES = 50, SPEAKERS = 60, THIRD = 70, LATE = 8820 }; // the phones sound 200 ms late
static char story[200];

struct output { bool exists, alive, stalled; double rate; uint32_t given, first, last; };
static struct output outputs[3];
static AudioDeviceID standard;
static uint64_t clock_ns;
static uint32_t calls, fatal_call;  // the call at which `victim` vanishes
static AudioDeviceID victim;
static bool failed_open; // it vanished while it was being opened, the old one already gone
static bool phones_open(void);
static int bad_starts;
static OSStatus bad_start = 'nope';

static struct output *find(AudioDeviceID d) { return d == PHONES || d == SPEAKERS || d == THIRD ? &outputs[(d - 50) / 10] : NULL; }

static bool object(AudioDeviceID d) {
    if (++calls == fatal_call) {
        find(victim)->exists = false;
        failed_open = d == victim && !phones_open();
        if (standard == victim) standard = THIRD;
    }
    return find(d) && find(d)->exists;
}

static OSStatus fake_get(AudioObjectID d, const AudioObjectPropertyAddress *a, UInt32 n, const void *q, UInt32 *size, void *out) {
    (void)n; (void)q;
    if (d == kAudioObjectSystemObject) { object(0); *(UInt32 *)out = standard; return 0; }
    if (d == 7) { *(UInt32 *)out = 0; return 0; } // a stream
    if (!object(d)) return kAudioHardwareBadObjectError;
    struct output *o = find(d);
    switch (a->mSelector) {
    case kAudioDevicePropertyDeviceIsAlive: *(UInt32 *)out = o->alive; return 0;
    case kAudioDevicePropertyNominalSampleRate: *(double *)out = o->rate; return 0;
    case kAudioDevicePropertyLatency: *(UInt32 *)out = d == PHONES ? LATE : 0; return 0;
    case kAudioDevicePropertyStreams: *(UInt32 *)out = 7; *size = 4; return 0;
    default: return kAudioHardwareUnknownPropertyError;
    }
}

struct ear { AudioObjectID d; AudioObjectPropertySelector what; AudioObjectPropertyListenerBlock block; };
static struct ear ears[64];
static int ear_count;
static OSStatus fake_listen(AudioObjectID d, const AudioObjectPropertyAddress *a, dispatch_queue_t q, AudioObjectPropertyListenerBlock b) {
    (void)q;
    if (d != kAudioObjectSystemObject && !object(d)) return kAudioHardwareBadObjectError;
    ears[ear_count++] = (struct ear){d, a->mSelector, b};
    return 0;
}
static OSStatus fake_unlisten(AudioObjectID d, const AudioObjectPropertyAddress *a, dispatch_queue_t q, AudioObjectPropertyListenerBlock b) {
    (void)q; (void)b;
    if (d != kAudioObjectSystemObject) object(d);
    for (int i = 0; i < ear_count; i++)
        if (ears[i].d == d && ears[i].what == a->mSelector) { ears[i] = ears[--ear_count]; return 0; }
    return kAudioHardwareBadObjectError;
}
static void tell(AudioObjectID d, AudioObjectPropertySelector what) {
    AudioObjectPropertyAddress a = {what, 0, 0};
    for (int i = 0; i < ear_count; i++)
        if (ears[i].d == d && ears[i].what == what) { ears[i].block(1, &a); return; }
}

static struct { bool made, ready, started; AudioDeviceID d; AURenderCallbackStruct call; } unit;
static bool phones_open(void) { return unit.made && unit.d == PHONES; }
static OSStatus fake_new(AudioComponent c, AudioUnit *out) {
    (void)c;
    SURE(!unit.made); // never two at once
    memset(&unit, 0, sizeof unit);
    unit.made = true;
    *out = (AudioUnit)&unit;
    return 0;
}
static OSStatus fake_set(AudioUnit u, AudioUnitPropertyID p, AudioUnitScope s, AudioUnitElement e, const void *v, UInt32 n) {
    (void)u; (void)s; (void)e; (void)n;
    if (p == kAudioOutputUnitProperty_CurrentDevice) unit.d = *(const AudioDeviceID *)v;
    if (p == kAudioUnitProperty_SetRenderCallback) unit.call = *(const AURenderCallbackStruct *)v;
    return object(unit.d) ? 0 : kAudioHardwareBadObjectError;
}
static OSStatus fake_unit_get(AudioUnit u, AudioUnitPropertyID p, AudioUnitScope s, AudioUnitElement e, void *v, UInt32 *n) {
    (void)u; (void)p; (void)s; (void)e; (void)n;
    *(Float64 *)v = 0;
    return 0;
}
static OSStatus fake_init(AudioUnit u) { (void)u; unit.ready = object(unit.d); return unit.ready ? 0 : kAudioHardwareBadObjectError; }
static OSStatus fake_start(AudioUnit u) {
    (void)u;
    if (!object(unit.d)) return kAudioHardwareBadObjectError;
    if (bad_starts) { bad_starts--; return bad_start; }
    SURE(unit.ready);
    unit.started = true;
    return 0;
}
static OSStatus fake_stop(AudioUnit u) { (void)u; unit.started = false; return object(unit.d) ? 0 : kAudioHardwareBadObjectError; }
static OSStatus fake_uninit(AudioUnit u) { (void)u; return object(unit.d) ? 0 : kAudioHardwareBadObjectError; }
static OSStatus fake_dispose(AudioUnit u) { (void)u; unit.made = unit.started = false; return 0; }
static uint64_t fake_time(void) { return clock_ns; }
static kern_return_t fake_base(mach_timebase_info_t t) { t->numer = t->denom = 1; return 0; }
static int fake_sleep(useconds_t us) { (void)us; return 0; }

#define AudioObjectGetPropertyData fake_get
#define AudioObjectAddPropertyListenerBlock fake_listen
#define AudioObjectRemovePropertyListenerBlock fake_unlisten
#define AudioComponentInstanceNew fake_new
#define AudioUnitSetProperty fake_set
#define AudioUnitGetProperty fake_unit_get
#define AudioUnitInitialize fake_init
#define AudioUnitUninitialize fake_uninit
#define AudioComponentInstanceDispose fake_dispose
#define AudioOutputUnitStart fake_start
#define AudioOutputUnitStop fake_stop
#define mach_absolute_time fake_time
#define mach_timebase_info(t) fake_base(t)
#define usleep fake_sleep

#define FAKE_QUEUE
static bool wished;
static uint64_t timer_at;
struct sm_speaker;
static void soon(struct sm_speaker *s) { (void)s; wished = true; }
static void again(struct sm_speaker *s, uint64_t ns) { (void)s; timer_at = clock_ns + ns; }
static void open_queue(struct sm_speaker *s) { (void)s; timer_at = 0; wished = false; }
static void close_queue(struct sm_speaker *s);
#include "speaker.c"
static void close_queue(struct sm_speaker *s) { end(s); }

static struct sm_speaker *s;
static uint32_t next; // left is the number of the frame, from 1; right is 1.0, less while it fades

static struct sm_speaker_state state(void) {
    struct sm_speaker_state st;
    sm_speaker_state(s, 0, &st);
    return st;
}

// Lets time go by in steps of 10 ms, as the caller, the queue and the device would.
static void go(uint32_t ms) {
    for (uint32_t t = 0; t < ms; t += 10) {
        float in[2 * 441], out[2 * 441];
        for (int turn = 0; turn < 40; turn++) {
            for (uint32_t i = 0; i < 441; i++) { in[2 * i] = (float)(next + i); in[2 * i + 1] = 1; }
            uint64_t took = sm_speaker_write(s, in, 882);
            next += (uint32_t)took;
            if (took < 441) break;
        }
        if (wished) { wished = false; step(s); }
        if (timer_at && clock_ns >= timer_at) { timer_at = 0; step(s); }
        struct output *o = unit.made ? find(unit.d) : NULL;
        if (unit.started && o->exists && !o->stalled) {
            AudioUnitRenderActionFlags flags = 0;
            AudioTimeStamp at = {.mHostTime = clock_ns, .mFlags = kAudioTimeStampHostTimeValid};
            AudioBufferList list = {1, {{2, sizeof out, out}}};
            unit.call.inputProc(unit.call.inputProcRefCon, &flags, &at, 0, 441, &list);
            for (uint32_t i = 0; i < 441; i++)
                if (out[2 * i] != 0) {
                    o->given++;
                    if (out[2 * i + 1] != 1) continue;
                    uint32_t frame = (uint32_t)out[2 * i];
                    if (i > 0 && out[2 * i - 1] == 1) SURE(frame == (uint32_t)out[2 * i - 2] + 1);
                    if (!o->first) o->first = frame;
                    o->last = frame;
                }
        }
        clock_ns += 10 * MS;
    }
}

static void begin(void) {
    for (int i = 0; i < 3; i++) outputs[i] = (struct output){.exists = true, .alive = true, .rate = i == 1 ? 48000 : 44100};
    standard = PHONES;
    clock_ns = 100000 * MS;
    fatal_call = 0;
    failed_open = false;
    bad_starts = 0;
    ear_count = 0;
    next = 1;
    s = sm_speaker_new(8820);
    SURE(!sm_speaker_connect(s));
    go(50);
    SURE(!unit.made); // nothing before `play`
}

static void finish(void) {
    sm_speaker_free(s);
    SURE(ear_count == 0 && !unit.made);
}

static void event(char e) {
    if (e == 'D') { standard = SPEAKERS; tell(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice); }
    if (e == 'N') { outputs[0].alive = false; tell(PHONES, kAudioDevicePropertyDeviceIsAlive); }
    if (e == 'O') outputs[0].exists = false; // from here on every call says '!obj', and nobody tells
    if (e == 'S') outputs[0].stalled = true; // it takes no more samples, and nobody tells
}

static int vanished;
static void vanish(const char *order, uint32_t gap) {
    snprintf(story, sizeof story, "order %s, %u ms apart", order, gap);
    begin();
    sm_speaker_play(s, true);
    go(1000);
    SURE(outputs[0].given && state().playing);
    uint64_t heard = state().heard;
    SURE(heard > 44100 - LATE - 900 && heard < 44100 - LATE + 900);
    for (const char *e = order; *e; e++) { event(*e); go(gap); }
    go(2500);
    struct sm_speaker_state st = state();
    SURE(!st.playing && st.unplugged && st.error == 0);
    SURE(outputs[1].given == 0 && !unit.made);
    // Where the music stopped: when the first of it showed, and at the latest when a look found it.
    SURE(st.heard >= heard && st.heard <= heard + 44100 * (gap * 4 + 520) / 1000);
    if (*order == 'D' || *order == 'N') SURE(st.heard <= heard + 882);
    go(3000);
    SURE(state().heard == st.heard && outputs[1].given == 0);

    // The headphones come back while it is paused: nothing starts.
    if (gap == 10) {
        uint32_t given = outputs[0].given;
        outputs[0] = (struct output){.exists = true, .alive = true, .rate = 44100, .given = given};
        standard = PHONES;
        tell(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice);
        go(3000);
        SURE(outputs[0].given == given && !state().playing && !unit.made);
        sm_speaker_play(s, true);
        go(500);
        SURE(outputs[0].given > given && state().playing);
        finish();
        vanished++;
        return;
    }
    // Play on: on the loudspeakers, from the frame that wasn't heard; also when macOS takes a while.
    uint64_t stopped = st.heard;
    sm_speaker_play(s, true);
    if (!strchr(order, 'D')) { go(700); SURE(state().error == 0 && state().playing); event('D'); }
    go(500);
    st = state();
    SURE(st.playing && !st.unplugged && st.error == 0);
    uint64_t at = s->moments[s->forgotten % MOMENTS].first;
    SURE(outputs[1].given && at + 1 <= outputs[1].first && outputs[1].first <= at + 1 + FADE);
    SURE(at == stopped); // to the frame
    SURE(st.heard > at);
    finish();
    vanished++;
}

// Every order of every choice of the four that leaves no doubt that the headphones went.
static void orders(char *order, int n) {
    order[n] = 0;
    if (n && strcmp(order, "D") && strcmp(order, "S"))
        for (int g = 0; g < 4; g++) vanish(order, (const uint32_t[]){0, 10, 50, 300}[g]);
    for (const char *e = "DNOS"; *e; e++)
        if (!strchr(order, *e)) { order[n] = *e; orders(order, n + 1); order[n] = 0; }
}

static void chosen(void) {
    snprintf(story, sizeof story, "the owner chooses another output");
    begin();
    sm_speaker_play(s, true);
    go(1000);
    event('D');
    go(500);
    SURE(outputs[1].given == 0 && state().playing);
    go(2000);
    struct sm_speaker_state st = state();
    SURE(st.playing && !st.unplugged && !st.error && st.underruns == 0);
    // Nothing missing between the two: the last frame here faded out, the first there fades in.
    SURE(outputs[1].given > 30000 && outputs[1].first > outputs[0].last && outputs[1].first <= outputs[0].last + 2 * FADE + 2);
    // Chosen and changed back at once: it never left.
    uint32_t given = outputs[0].given;
    standard = PHONES;
    tell(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice);
    go(200);
    event('D');
    go(2000);
    SURE(outputs[0].given == given && state().playing);
    // Its rate changes: a new unit, and on it goes.
    given = outputs[1].given;
    outputs[1].rate = 96000;
    tell(SPEAKERS, kAudioDevicePropertyNominalSampleRate);
    go(1000);
    SURE(state().playing && s->device_rate == 96000 && outputs[1].given > given + 30000);
    // A pause in doubt, and on again: no harm.
    standard = PHONES;
    tell(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice);
    go(300);
    sm_speaker_play(s, false);
    go(300);
    sm_speaker_play(s, true);
    go(3000);
    SURE(state().playing && !state().unplugged && unit.d == PHONES);
    // The Mac sleeps in the middle of a change.
    event('D');
    go(100);
    clock_ns += 3600000 * MS;
    go(2000);
    SURE(state().playing && unit.d == SPEAKERS);
    sm_speaker_play(s, false);
    go(2000);
    SURE(!unit.made && !state().playing);
    finish();
}

// The device being moved to vanishes at the k-th call: that is a pause, never an error.
static int move_steps(void) {
    int k = 1, while_opening = 0;
    for (;; k++) {
        snprintf(story, sizeof story, "the new output vanishes at call %d of the move", k);
        begin();
        sm_speaker_play(s, true);
        go(1000);
        victim = SPEAKERS;
        calls = 0;
        fatal_call = (uint32_t)k;
        event('D');
        go(1300);
        bool died = !outputs[1].exists;
        fatal_call = 0;
        go(3000);
        struct sm_speaker_state st = state();
        SURE(st.error == 0 && st.playing != st.unplugged);
        // Only sounding on if it was found out before the old one was left.
        if (died && outputs[1].given) SURE(st.unplugged);
        if (failed_open) SURE(st.unplugged && !outputs[2].given);
        if (st.unplugged) SURE(!unit.made);
        while_opening += failed_open;
        finish();
        if (!died) { SURE(while_opening > 5); return k - 1; }
    }
}

// Play is pressed, and the device it starts on vanishes at the k-th call: it tries the next one.
static int play_steps(void) {
    int k = 1;
    for (;; k++) {
        snprintf(story, sizeof story, "the output vanishes at call %d of a start", k);
        begin();
        victim = PHONES;
        calls = 0;
        fatal_call = (uint32_t)k;
        sm_speaker_play(s, true);
        go(10);
        bool died = !outputs[0].exists;
        fatal_call = 0;
        go(1500);
        struct sm_speaker_state st = state();
        SURE(st.error == 0);
        if (died) SURE(outputs[0].given ? st.unplugged : (st.playing && outputs[2].given && outputs[2].first <= FADE));
        finish();
        if (!died) return k - 1;
    }
}

static void failing(void) {
    snprintf(story, sizeof story, "a start that fails");
    begin();
    bad_starts = 5;
    sm_speaker_play(s, true);
    go(400);
    SURE(!outputs[0].given && state().playing && !state().error);
    go(1000);
    SURE(outputs[0].given && state().playing);
    finish();
    begin();
    bad_starts = 1000;
    sm_speaker_play(s, true);
    go(7000);
    SURE(state().error == 'nope' && !state().playing && !unit.made);
    bad_starts = 0;
    sm_speaker_play(s, true);
    go(500);
    SURE(!state().error && outputs[0].given);
    finish();
}

int main(void) {
    char order[8];
    orders(order, 0);
    printf("headphones gone: %d stories, each paused, silent elsewhere, and going on where it stopped\n", vanished);
    chosen();
    printf("chosen outputs: played on\n");
    printf("vanishing at each of %d calls of a move", move_steps());
    printf(" and %d of a start: no error\n", play_steps());
    failing();
    puts("ok");
}
