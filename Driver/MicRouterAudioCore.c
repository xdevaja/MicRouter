/*
 * MicRouterAudioCore.c
 *
 * Timestamp-addressed, lock-free PCM ring for the MicRouter virtual
 * microphone.  No allocation, locks, file IO or logging is performed
 * on the IO path.
 *
 * Design based on the MIT-licensed CamMicLink Microphone driver by Oscar
 * Zhou (see NOTICE.md).
 */
#include "MicRouterAudioCore.h"

#include <mach/mach_time.h>
#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <string.h>

_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2,
               "Real-time storage requires lock-free 64-bit atomics");
_Static_assert(sizeof(float) == 4, "PCM is Float32");
_Static_assert((MR_RING_FRAMES & (MR_RING_FRAMES - 1)) == 0,
               "Ring size must be a power of two");

typedef struct {
    _Atomic uint64_t session;
    _Atomic uint64_t tag;
    _Atomic uint64_t pcm;
} MRFrame;

typedef struct {
    MRFrame frames[MR_RING_FRAMES];
    // Upper word is a generation (odd while active), lower word is the client.
    _Atomic uint64_t owner;
    _Atomic bool writing;
} MRRoute;

_Static_assert(ATOMIC_BOOL_LOCK_FREE == 2, "Writer admission must be lock-free");
static MRRoute routes[MR_ROUTES];
static uint64_t gAnchor;
static double gTicksPerFrame;

#ifdef MR_TEST
extern uint64_t MRTestHostTime(void);
#define MRNow MRTestHostTime
#else
#define MRNow mach_absolute_time
#endif

void MRInitialize(void) {
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    gTicksPerFrame = 1e9 * (double)tb.denom / (double)tb.numer / MR_SAMPLE_RATE;
    gAnchor = MRNow();
    for (unsigned r = 0; r < MR_ROUTES; ++r) {
        atomic_store(&routes[r].owner, 0);
        atomic_store(&routes[r].writing, false);
        for (unsigned i = 0; i < MR_RING_FRAMES; ++i)
            atomic_store(&routes[r].frames[i].session, 0);
    }
}

#define ACTIVE (UINT64_C(1) << 32)

int MRStartIO(uint32_t route, uint32_t client) {
    if (route >= MR_ROUTES) return -1;
    MRRoute *r = &routes[route];
    uint64_t old = atomic_load(&r->owner);
    if (old & ACTIVE) return (uint32_t)old == client ? 0 : -1;
    uint64_t next = (old + ACTIVE) | client;
    return atomic_compare_exchange_strong(&r->owner, &old, next) ? 0 : -1;
}

int MRWriterRunning(uint32_t route) {
    return route < MR_ROUTES && (atomic_load(&routes[route].owner) & ACTIVE) != 0;
}

void MRStopIO(uint32_t route, uint32_t client) {
    if (route >= MR_ROUTES) return;
    MRRoute *r = &routes[route];
    uint64_t old = atomic_load(&r->owner);
    if (!(old & ACTIVE) || (uint32_t)old != client) return;
    uint64_t idle = (old & ~UINT64_C(0xffffffff)) + ACTIVE;
    atomic_compare_exchange_strong(&r->owner, &old, idle);
}

void MRGetZeroTimeStamp(double *sampleTime, uint64_t *hostTime, uint64_t *seed) {
    uint64_t now = MRNow();
    double elapsed = now >= gAnchor ? (double)(now - gAnchor) / gTicksPerFrame : 0;
    uint64_t periods = (uint64_t)(elapsed / MR_PERIOD_FRAMES);
    *sampleTime = (double)(periods * MR_PERIOD_FRAMES);
    *hostTime = gAnchor + (uint64_t)(*sampleTime * gTicksPerFrame);
    *seed = 1; /* One continuous clock for MicRouter's virtual microphone. */
}

static bool SampleIndex(double time, uint32_t frames, int64_t *start) {
    if (!isfinite(time) || time < -(double)MR_RING_FRAMES || time > 9e15) {
        return false;
    }
    double rounded = nearbyint(time);
    if (fabs(time - rounded) > 0.001) return false;
    *start = (int64_t)rounded;
    return frames <= MR_MAX_IO_FRAMES;
}

void MRWrite(uint32_t route, const float *src, uint32_t frames,
             double sampleTime, uint32_t client) {
    int64_t first;
    if (route >= MR_ROUTES || !src || !frames || !SampleIndex(sampleTime, frames, &first)) return;
    MRRoute *r = &routes[route];
    uint64_t session = atomic_load(&r->owner);
    if (!(session & ACTIVE) || (uint32_t)session != client) return;
    // Drop overlapping callbacks instead of waiting on the audio thread.
    if (atomic_exchange(&r->writing, true)) return;
    if (atomic_load(&r->owner) == session) {
        for (uint32_t i = 0; i < frames; ++i) {
            int64_t time = first + i;
            if (time < 0) continue;
            uint64_t bits;
            memcpy(&bits, src + (size_t)i * MR_CHANNELS, sizeof(bits));
            MRFrame *slot = &r->frames[(uint64_t)time & (MR_RING_FRAMES - 1)];
            atomic_store(&slot->session, 0);
            atomic_store(&slot->tag, (uint64_t)time);
            atomic_store(&slot->pcm, bits);
            atomic_store(&slot->session, session);
        }
    }
    atomic_store(&r->writing, false);
}

void MRRead(uint32_t route, float *dst, uint32_t frames, double sampleTime) {
    if (!dst || !frames) return;
    size_t bytes = (size_t)frames * MR_CHANNELS * sizeof(float);
    memset(dst, 0, bytes);
    int64_t first;
    if (route >= MR_ROUTES || !SampleIndex(sampleTime, frames, &first)) return;
    MRRoute *r = &routes[route];
    uint64_t session = atomic_load(&r->owner);
    if (!(session & ACTIVE)) return;
    for (uint32_t i = 0; i < frames; ++i) {
        int64_t time = first + i;
        if (time < 0) continue;
        MRFrame *slot = &r->frames[(uint64_t)time & (MR_RING_FRAMES - 1)];
        if (atomic_load(&slot->session) != session || atomic_load(&slot->tag) != (uint64_t)time) continue;
        uint64_t bits = atomic_load(&slot->pcm);
        if (atomic_load(&slot->tag) == (uint64_t)time && atomic_load(&slot->session) == session)
            memcpy(dst + (size_t)i * MR_CHANNELS, &bits, sizeof(bits));
    }
    if (atomic_load(&r->owner) != session) memset(dst, 0, bytes);
}
