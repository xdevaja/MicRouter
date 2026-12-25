#include "MicRouterAudioCore.h"
#include <assert.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static uint64_t now = 1000000;
uint64_t MRTestHostTime(void) { return now; }

static const float a[] = {0.125f, -0.25f, 0.5f, -1};
static const float b[] = {-1, 0.75f, 0.25f, 0.5f};
static const float silence[4] = {0};

static void expect(uint32_t route, double time, const float *expected) {
    float result[4];
    memset(result, 0xff, sizeof(result));
    MRRead(route, result, 2, time);
    assert(memcmp(result, expected, sizeof(result)) == 0);
}

static void clockTest(void) {
    uint64_t host, seed;
    double sample;
    MRGetZeroTimeStamp(&sample, &host, &seed);
    assert(sample == 0 && host == now && seed == 1);
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    now += (uint64_t)(1e9 * tb.denom / tb.numer * (MR_PERIOD_FRAMES + 1) / MR_SAMPLE_RATE);
    MRGetZeroTimeStamp(&sample, &host, &seed);
    assert(sample == MR_PERIOD_FRAMES && host <= now && host > 1000000 && seed == 1);
}

int main(void) {
    MRInitialize();
    clockTest();
    const double t = MR_RING_FRAMES - 1; // Both blocks cross the ring boundary.
    assert(MRStartIO(0, 7) == 0);
    assert(MRStartIO(1, 9) == 0);
    assert(MRStartIO(0, 7) == 0);
    assert(MRStartIO(0, 9) != 0);
    MRWrite(0, a, 2, t, 7);
    MRWrite(1, b, 2, t, 9);
    MRWrite(0, b, 2, t, 9);
    MRStopIO(0, 9);
    expect(0, t, a);
    expect(1, t, b);
    expect(0, t + 2, silence);
    expect(0, t + 1, (float[]){0.5f, -1, 0, 0});
    MRWrite(0, b, 2, t + MR_RING_FRAMES, 7);
    expect(0, t, silence);
    expect(0, t + MR_RING_FRAMES, b);
    expect(1, t, b);

    MRStopIO(1, 9);
    expect(1, t, silence);
    expect(0, t + MR_RING_FRAMES, b);
    assert(MRStartIO(1, 9) == 0);
    expect(1, t, silence);
    MRWrite(1, a, 2, t, 9);
    expect(1, t, a);
    MRStopIO(1, 9);
    assert(MRStartIO(1, 7) == 0);
    expect(1, t, silence);
    MRWrite(1, a, 2, t, 9);
    MRWrite(1, a, 2, NAN, 7);
    MRWrite(1, a, 2, t + 0.5, 7);
    expect(1, t, silence);
    expect(1, INFINITY, silence);
    assert(MRStartIO(MR_ROUTES, 7) != 0);
    expect(MR_ROUTES, t, silence);
    MRWrite(1, a, 2, t, 7);
    MRStopIO(0, 7);
    expect(1, t, a);
    puts("PASS  shared clock, route isolation, writer ownership, wraparound, gaps, restart and invalid input");
}
