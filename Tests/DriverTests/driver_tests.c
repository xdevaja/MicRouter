/*
 * Offline contract and timeline tests for the real MicRouter HAL driver.
 * The driver is compiled into this test directly; no coreaudiod or system
 * install is required.  This proves the forwarding/silence data path and
 * all published properties before any live routing test.
 */
#include <assert.h>
#include <math.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint64_t testNow = 1000000;
uint64_t MRTestHostTime(void) { return testNow; }


#include "../../Driver/MicRouterDriver.c"

static double gTicksPerFrame;

static void hostTicksInit(void) {
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    gTicksPerFrame = 1e9 * (double)tb.denom / (double)tb.numer / MR_SAMPLE_RATE;
}

static void atFrame(int64_t frame) {
    testNow = 1000000u + (uint64_t)((double)frame * gTicksPerFrame);
}

static AudioTimeStamp ts(double sampleTime) {
    AudioTimeStamp t;
    memset(&t, 0, sizeof(t));
    t.mFlags = kAudioTimeStampSampleTimeValid;
    t.mSampleTime = sampleTime;
    return t;
}

static void makeCycle(AudioServerPlugInIOCycleInfo *cycle, double inputSample, double outputSample) {
    memset(cycle, 0, sizeof(*cycle));
    cycle->mIOCycleCounter = 1;
    cycle->mNominalIOBufferFrameSize = 512;
    cycle->mInputTime = ts(inputSample);
    cycle->mOutputTime = ts(outputSample);
    cycle->mCurrentTime = ts(outputSample);
}

static void writeBlock(uint32_t client, double sampleTime,
                       uint32_t frames, const float *src) {
    AudioServerPlugInIOCycleInfo cycle;
    makeCycle(&cycle, sampleTime, sampleTime);
    float *buffer = malloc((size_t)frames * MR_CHANNELS * sizeof(float));
    memcpy(buffer, src, (size_t)frames * MR_CHANNELS * sizeof(float));
    OSStatus st = doIO(gDriver, kWriter, kOutputStream, client,
                       kAudioServerPlugInIOOperationWriteMix, frames, &cycle, buffer, NULL);
    assert(st == noErr);
    free(buffer);
}

static void readBlock(double inputSample, uint32_t frames, float *dst) {
    AudioServerPlugInIOCycleInfo cycle;
    makeCycle(&cycle, inputSample, inputSample);
    OSStatus st = doIO(gDriver, kMic, kInputStream, 100,
                       kAudioServerPlugInIOOperationReadInput, frames, &cycle, dst, NULL);
    assert(st == noErr);
}

static UInt32 getU32(AudioObjectID id, AudioObjectPropertySelector sel,
                     AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = { sel, scope, kAudioObjectPropertyElementMain };
    UInt32 value = 0, size = sizeof(value);
    OSStatus st = getData(gDriver, id, 0, &a, 0, NULL, sizeof(value), &size, &value);
    assert(st == noErr && size == sizeof(value));
    return value;
}

static CFStringRef copyCFString(AudioObjectID id, AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef value = NULL;
    UInt32 size = sizeof(value);
    OSStatus st = getData(gDriver, id, 0, &a, 0, NULL, sizeof(value), &size, &value);
    assert(st == noErr && size == sizeof(value) && value != NULL);
    return value;
}

static void expectString(AudioObjectID id, AudioObjectPropertySelector sel, CFStringRef expected) {
    CFStringRef value = copyCFString(id, sel);
    assert(CFEqual(value, expected));
    CFRelease(value);
}

static void properties(void) {
    /* Every supported selector/scope/id combination returns exact sizes and
       never writes past the advertised payload. */
    const UInt32 selectors[] = {
        kAudioObjectPropertyBaseClass, kAudioObjectPropertyClass,
        kAudioObjectPropertyOwner, kAudioObjectPropertyName,
        kAudioObjectPropertyManufacturer, kAudioObjectPropertyOwnedObjects,
        kAudioPlugInPropertyBundleID, kAudioPlugInPropertyDeviceList,
        kAudioPlugInPropertyBoxList, kAudioPlugInPropertyResourceBundle,
        kAudioPlugInPropertyClockDeviceList,
        kAudioBoxPropertyBoxUID, kAudioBoxPropertyAcquired,
        kAudioBoxPropertyDeviceList, kAudioBoxPropertyClockDeviceList,
        kAudioDevicePropertyDeviceUID, kAudioDevicePropertyModelUID,
        kAudioDevicePropertyIsHidden, kAudioDevicePropertyStreams,
        kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset,
        kAudioDevicePropertyNominalSampleRate,
        kAudioDevicePropertyAvailableNominalSampleRates,
        kAudioDevicePropertyPreferredChannelLayout,
        kAudioDevicePropertyPreferredChannelsForStereo,
        kAudioDevicePropertyRelatedDevices,
        kAudioDevicePropertyDeviceCanBeDefaultDevice,
        kAudioDevicePropertyStreamConfiguration,
        kAudioDevicePropertyZeroTimeStampPeriod,
        kAudioObjectPropertyControlList,
        kAudioStreamPropertyVirtualFormat,
        kAudioStreamPropertyAvailableVirtualFormats,
        kAudioStreamPropertyIsActive, kAudioStreamPropertyDirection,
        kAudioStreamPropertyTerminalType, kAudioStreamPropertyStartingChannel,
    };
    const AudioObjectPropertyScope scopes[] = {
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeInput,
        kAudioObjectPropertyScopeOutput,
    };
    unsigned checked = 0;
    for (unsigned id = 1; id <= kLastObject; ++id) {
        for (unsigned si = 0; si < sizeof(selectors) / sizeof(*selectors); ++si) {
            for (unsigned sc = 0; sc < sizeof(scopes) / sizeof(*scopes); ++sc) {
                AudioObjectPropertyAddress a = { selectors[si], scopes[sc], kAudioObjectPropertyElementMain };
                UInt32 size = 0, written = 0;
                OSStatus st = getPropertyDataSize(gDriver, (AudioObjectID)id, 0, &a, 0, NULL, &size);
                assert(hasProperty(gDriver, (AudioObjectID)id, 0, &a) == (st == noErr));
                if (st) continue;
                unsigned char *storage = calloc(1, size + 16);
                memset(storage + size, 0xA7, 16);
                assert(getData(gDriver, (AudioObjectID)id, 0, &a, 0, NULL, size, &written, storage) == noErr);
                assert(written == size);
                for (unsigned i = 0; i < 16; ++i) assert(storage[size + i] == 0xA7);
                if (a.mSelector == kAudioObjectPropertyName ||
                    a.mSelector == kAudioObjectPropertyManufacturer ||
                    a.mSelector == kAudioPlugInPropertyBundleID ||
                    a.mSelector == kAudioPlugInPropertyResourceBundle ||
                    a.mSelector == kAudioBoxPropertyBoxUID ||
                    a.mSelector == kAudioDevicePropertyDeviceUID ||
                    a.mSelector == kAudioDevicePropertyModelUID ||
                    a.mSelector == kAudioObjectPropertyModelName ||
                    a.mSelector == kAudioObjectPropertySerialNumber ||
                    a.mSelector == kAudioObjectPropertyFirmwareVersion) {
                    CFStringRef s = *(CFStringRef *)storage;
                    if (s) CFRelease(s);
                }
                free(storage);
                ++checked;
            }
        }
    }
    printf("properties: %u exact-size payloads PASS\n", checked);

    /* Two public inputs and their hidden writers. */
    assert(kLastObject == 10);
    AudioObjectPropertyAddress list = { kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectID devices[4] = {0};
    UInt32 size = sizeof(devices);
    assert(getData(gDriver, kPlugin, 0, &list, 0, NULL, sizeof(devices), &size, &devices) == noErr);
    assert(size == sizeof(devices));
    assert(devices[0] == kMic && devices[1] == kWriter);
    AudioObjectPropertyAddress boxes = { kAudioPlugInPropertyBoxList, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectID boxList[4] = {0};
    size = sizeof(boxList);
    assert(getData(gDriver, kPlugin, 0, &boxes, 0, NULL, sizeof(boxList), &size, &boxList) == noErr);
    assert(size == sizeof(AudioObjectID) && boxList[0] == kBox);
    AudioObjectPropertyAddress owned = { kAudioObjectPropertyOwnedObjects, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectID ownedList[8] = {0};
    size = sizeof(ownedList);
    assert(getData(gDriver, kPlugin, 0, &owned, 0, NULL, sizeof(ownedList), &size, &ownedList) == noErr);
    assert(size == 5u * sizeof(AudioObjectID));
    assert(ownedList[0] == kBox && !memcmp(ownedList + 1, devices, sizeof(devices)));
    assert(devices[2] == kMic2 && devices[3] == kWriter2);
    list.mSelector = kAudioBoxPropertyDeviceList;
    assert(getData(gDriver, kBox, 0, &list, 0, NULL, sizeof(ownedList), &size, ownedList) == noErr);
    assert(size == sizeof(devices) && !memcmp(ownedList, devices, size));

    const CFStringRef uids[] = {
        CFSTR("com.microuter.microphone.1"), CFSTR("com.microuter.microphone.1.writer"),
        CFSTR("com.microuter.microphone.2"), CFSTR("com.microuter.microphone.2.writer")
    };
    const AudioObjectID streams[] = {kInputStream, kOutputStream, kInputStream2, kOutputStream2};
    AudioObjectPropertyAddress t = { kAudioPlugInPropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectID resolved;
    for (unsigned i = 0; i < 4; ++i) {
        AudioObjectID id = devices[i];
        expectString(id, kAudioDevicePropertyDeviceUID, uids[i]);
        assert(getData(gDriver, kPlugin, 0, &t, sizeof(uids[i]), &uids[i], sizeof(resolved), &size, &resolved) == noErr);
        assert(resolved == id);
        assert(getU32(id, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) == i % 2);
        assert(getU32(streams[i], kAudioObjectPropertyOwner, kAudioObjectPropertyScopeGlobal) == id);
        assert(getU32(streams[i], kAudioStreamPropertyDirection, kAudioObjectPropertyScopeGlobal) == !(i % 2));
        assert(getU32(id, kAudioDevicePropertyClockDomain, kAudioObjectPropertyScopeGlobal) == MR_CLOCK_DOMAIN);
        list.mSelector = kAudioDevicePropertyRelatedDevices;
        assert(getData(gDriver, id, 0, &list, 0, NULL, sizeof(ownedList), &size, ownedList) == noErr);
        assert(size == 2 * sizeof(AudioObjectID) && !memcmp(ownedList, devices + (i / 2) * 2, size));
        for (unsigned output = 0; output < 2; ++output) {
            AudioObjectPropertyScope scope = output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
            AudioObjectPropertyAddress addr = {kAudioDevicePropertyStreams, scope, 0};
            assert(getData(gDriver, id, 0, &addr, 0, NULL, sizeof(resolved), &size, &resolved) == noErr);
            if (output == i % 2) assert(size == sizeof(resolved) && resolved == streams[i]);
            else assert(size == 0);
            addr.mSelector = kAudioDevicePropertyStreamConfiguration;
            AudioBufferList cfg;
            assert(getData(gDriver, id, 0, &addr, 0, NULL, sizeof(cfg), &size, &cfg) == noErr);
            assert(cfg.mNumberBuffers == (output == i % 2));
            if (cfg.mNumberBuffers) assert(cfg.mBuffers[0].mNumberChannels == 2);
        }
    }
    CFStringRef uid = CFSTR("com.example.microphone");
    assert(getData(gDriver, kPlugin, 0, &t, sizeof(uid), &uid, sizeof(resolved), &size, &resolved) == noErr);
    assert(resolved == kAudioObjectUnknown);
    expectString(kMic, kAudioObjectPropertyName, CFSTR("MicRouter 1"));
    expectString(kMic2, kAudioObjectPropertyName, CFSTR("MicRouter 2"));
    expectString(kPlugin, kAudioPlugInPropertyBundleID, CFSTR("com.microuter.audiodriver"));
    assert(getU32(kMic, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) == 0);
    assert(getU32(kWriter, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) == 1);
    assert(getU32(kMic, kAudioDevicePropertyZeroTimeStampPeriod, kAudioObjectPropertyScopeGlobal) == MR_PERIOD_FRAMES);
    assert(getU32(kMic, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeInput) == MR_DELAY_FRAMES);
    assert(getU32(kWriter, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput) == 0);
    assert(getU32(kMic, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) == kAudioDeviceTransportTypeVirtual);
    assert(getU32(kInputStream, kAudioStreamPropertyDirection, kAudioObjectPropertyScopeGlobal) == 1);
    assert(getU32(kOutputStream, kAudioStreamPropertyDirection, kAudioObjectPropertyScopeGlobal) == 0);
    assert(getU32(kInputStream, kAudioStreamPropertyTerminalType, kAudioObjectPropertyScopeGlobal) == kAudioStreamTerminalTypeMicrophone);

    AudioObjectPropertyAddress a;
    /* Sample-rate and format contracts. */
    a = (AudioObjectPropertyAddress){ kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0 };
    double rate = 44100;
    assert(setData(gDriver, kMic, 0, &a, 0, NULL, sizeof(rate), &rate) != noErr);
    rate = 48000;
    assert(setData(gDriver, kMic, 0, &a, 0, NULL, sizeof(rate), &rate) == noErr);
    rate = 48000;
    assert(getData(gDriver, kMic, 0, &a, 0, NULL, sizeof(rate), &size, &rate) == noErr && rate == 48000);

    Boolean will = true, inPlace = false;
    willDo(gDriver, kMic, 1, kAudioServerPlugInIOOperationReadInput, &will, &inPlace);
    assert(will && inPlace);
    willDo(gDriver, kMic, 1, kAudioServerPlugInIOOperationWriteMix, &will, &inPlace);
    assert(!will);
    willDo(gDriver, kWriter, 1, kAudioServerPlugInIOOperationWriteMix, &will, &inPlace);
    assert(will && inPlace);
    willDo(gDriver, kWriter, 1, kAudioServerPlugInIOOperationReadInput, &will, &inPlace);
    assert(!will);

    puts("topology, formats, UIDs and direction contracts PASS");
}

static float toneAt(int64_t sample) {
    /* Known signal: 440 Hz sine on left, a deterministic ramp on right. */
    return (float)(0.25 * sin(2.0 * 3.141592653589793 * 440.0 * (double)sample / MR_SAMPLE_RATE));
}

static void timeline(unsigned writeFrames, unsigned readFrames) {
    atFrame(0);
    initialize(gDriver, NULL);
    assert(startIO(gDriver, kWriter, 17) == noErr);
    assert(startIO(gDriver, kWriter, 18) != noErr); /* second writer refused */
    assert(startIO(gDriver, kMic, 100) == noErr);

    const unsigned maxFrames = 2048;
    float *writeBuf = calloc((size_t)maxFrames * MR_CHANNELS, sizeof(float));
    float *readBuf = calloc((size_t)maxFrames * MR_CHANNELS, sizeof(float));

    int64_t nextW = 0, nextR = 0;
    int64_t end = 250000;
    unsigned reads = 0;
    while (nextW < end) {
        int64_t now = nextW;
        if (readFrames && nextR < now) now = nextR;
        /* The reader reads the block ending MR_DELAY_FRAMES behind "now",
           matching HAL's latency compensation for mInputTime. */
        if (readFrames && nextR == now) {
            int64_t first = now - (int64_t)readFrames - MR_DELAY_FRAMES;
            readBlock((double)first, readFrames, readBuf);
            for (unsigned i = 0; i < readFrames; ++i) {
                int64_t s = first + (int64_t)i;
                if (s < 0) {
                    assert(readBuf[i * 2] == 0 && readBuf[i * 2 + 1] == 0);
                } else {
                    float left = readBuf[i * 2];
                    float expected = toneAt(s);
                    assert(fabsf(left - expected) < 1e-6f);
                    assert(readBuf[i * 2 + 1] == (float)(s + 1));
                }
            }
            nextR += readFrames;
            ++reads;
        }
        if (nextW == now) {
            for (unsigned i = 0; i < writeFrames; ++i) {
                int64_t s = nextW + (int64_t)i;
                writeBuf[i * 2] = toneAt(s);
                writeBuf[i * 2 + 1] = (float)(s + 1);
            }
            writeBlock(17, (double)nextW, writeFrames, writeBuf);
            nextW += writeFrames;
        }
    }

    /* Stopping the writer makes future frames silent; no stale audio replays. */
    assert(stopIO(gDriver, kWriter, 17) == noErr);
    {
        float silence[1024];
        readBlock(300000.0, 512, silence);
        for (unsigned i = 0; i < 1024; ++i) assert(silence[i] == 0);
        readBlock(0.0, 512, silence); /* overwritten ring time */
        for (unsigned i = 0; i < 1024; ++i) assert(silence[i] == 0);
        readBlock(NAN, 512, silence);
        for (unsigned i = 0; i < 1024; ++i) assert(silence[i] == 0);
    }
    /* A new writer may take over and write exact digital silence. */
    assert(startIO(gDriver, kWriter, 18) == noErr);
    {
        float zero[1024] = {0};
        writeBlock(18, 300000.0, 512, zero);
        float out[1024];
        readBlock(300000.0, 512, out);
        for (unsigned i = 0; i < 1024; ++i) assert(out[i] == 0);
    }
    assert(stopIO(gDriver, kWriter, 18) == noErr);
    assert(stopIO(gDriver, kMic, 100) == noErr);

    free(writeBuf);
    free(readBuf);
    printf("timeline W=%u reader=%u: %u blocks, sample-exact PASS\n",
           writeFrames, readFrames, reads);
}

static void muteSilenceThenResume(void) {
    /* The core mute acceptance proof at the driver layer: a block written as
       exact zeros reads back as exact zeros, and the next live block resumes
       without any stale sample replay. */
    atFrame(0);
    initialize(gDriver, NULL);
    assert(startIO(gDriver, kWriter, 17) == noErr);

    const uint32_t frames = 512;
    float writeBuf[512 * 2], readBuf[512 * 2];
    for (int64_t block = 0; block < 100; ++block) {
        int64_t first = block * (int64_t)frames;
        bool muted = block >= 40 && block < 75;
        for (unsigned i = 0; i < frames; ++i) {
            int64_t s = first + (int64_t)i;
            float tone = toneAt(s);
            writeBuf[i * 2] = muted ? 0.0f : tone;
            writeBuf[i * 2 + 1] = muted ? 0.0f : (float)(s + 1);
        }
        writeBlock(17, (double)first, frames, writeBuf);

        /* Read the block written MR_DELAY_FRAMES earlier. */
        int64_t readFirst = first - (int64_t)frames - (int64_t)MR_DELAY_FRAMES;
        readBlock((double)readFirst, frames, readBuf);
        for (unsigned i = 0; i < frames; ++i) {
            int64_t s = readFirst + (int64_t)i;
            bool expectSilent = s >= 0 && ((s / (int64_t)frames) >= 40 && (s / (int64_t)frames) < 75);
            if (s < 0) {
                assert(readBuf[i * 2] == 0 && readBuf[i * 2 + 1] == 0);
                continue;
            }
            if (expectSilent) {
                assert(readBuf[i * 2] == 0.0f && readBuf[i * 2 + 1] == 0.0f);
            } else {
                assert(fabsf(readBuf[i * 2] - toneAt(s)) < 1e-6f);
                assert(readBuf[i * 2 + 1] == (float)(s + 1));
            }
        }
    }
    stopIO(gDriver, kWriter, 17);
    puts("mute path: written zeros read exact silence, live tone resumes PASS");
}

static void clockTenMinutes(void) {
    atFrame(0);
    initialize(gDriver, NULL);
    atFrame(48000 * 600);
    double sample = 0;
    uint64_t host = 0, seed = 0;
    MRGetZeroTimeStamp(&sample, &host, &seed);
    assert(fabs(sample - 48000.0 * 600.0) < (double)MR_PERIOD_FRAMES + 1.0);
    assert(seed == 1);
    puts("shared clock jumps forward ten minutes correctly PASS");
}

static void expectFrame(AudioObjectID device, AudioObjectID stream, UInt32 client,
                        AudioServerPlugInIOCycleInfo *cycle, const float *expected) {
    float actual[2] = {42, 42};
    assert(doIO(gDriver, device, stream, client, kAudioServerPlugInIOOperationReadInput,
                1, cycle, actual, NULL) == noErr);
    assert(!memcmp(actual, expected, sizeof(actual)));
}

static void isolation(void) {
    AudioServerPlugInIOCycleInfo cycle;
    makeCycle(&cycle, 128, 128);
    float a[] = {0.5f, -0.25f}, b[] = {-1, 0.75f}, zero[] = {0, 0};
    assert(startIO(gDriver, kMic, 100) == noErr);
    assert(startIO(gDriver, kMic, 101) == noErr);
    assert(startIO(gDriver, kMic2, 102) == noErr);
    assert(startIO(gDriver, kWriter, 17) == noErr);
    assert(!getU32(kWriter2, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal));
    assert(startIO(gDriver, kWriter2, 18) == noErr);
    assert(startIO(gDriver, kWriter2, 17) != noErr);
    assert(stopIO(gDriver, kWriter2, 17) == noErr);
    assert(getU32(kWriter2, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal));
    UInt32 op = kAudioServerPlugInIOOperationWriteMix;
    assert(doIO(gDriver, kWriter, kOutputStream2, 17, op, 1, &cycle, a, NULL) != noErr);
    assert(doIO(gDriver, kWriter, kOutputStream, 17, op, 1, &cycle, a, NULL) == noErr);
    assert(doIO(gDriver, kWriter2, kOutputStream2, 18, op, 1, &cycle, b, NULL) == noErr);
    expectFrame(kMic, kInputStream, 100, &cycle, a);
    expectFrame(kMic, kInputStream, 101, &cycle, a);
    expectFrame(kMic2, kInputStream2, 102, &cycle, b);

    AudioObjectPropertyAddress active = {kAudioStreamPropertyIsActive, kAudioObjectPropertyScopeGlobal, 0};
    UInt32 off = 0, on = 1;
    assert(setData(gDriver, kInputStream2, 0, &active, 0, NULL, sizeof(off), &off) == noErr);
    expectFrame(kMic2, kInputStream2, 102, &cycle, zero);
    expectFrame(kMic, kInputStream, 101, &cycle, a);
    assert(setData(gDriver, kInputStream2, 0, &active, 0, NULL, sizeof(on), &on) == noErr);
    AudioServerPlugInClientInfo client = {.mClientID = 17};
    assert((*gDriver)->RemoveDeviceClient(gDriver, kWriter, &client) == noErr);
    expectFrame(kMic, kInputStream, 101, &cycle, zero);
    expectFrame(kMic2, kInputStream2, 102, &cycle, b);
    assert(startIO(gDriver, kWriter, 17) == noErr);
    expectFrame(kMic, kInputStream, 101, &cycle, zero);
    assert(stopIO(gDriver, kWriter, 17) == noErr);
    assert(stopIO(gDriver, kWriter2, 18) == noErr);
    assert(stopIO(gDriver, kMic, 100) == noErr);
    assert(getU32(kMic, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal));
    assert(stopIO(gDriver, kMic, 101) == noErr);
    assert(stopIO(gDriver, kMic2, 102) == noErr);
    puts("two routes, multiple readers, stream state and writer removal PASS");
}

int main(void) {
    hostTicksInit();
    atFrame(0);
    initialize(gDriver, NULL);
    properties();
    isolation();
    muteSilenceThenResume();
    unsigned cases[][2] = {
        {1024, 1024}, {512, 512}, {1024, 512}, {1024, 256},
        {512, 1024}, {1024, 480}, {1024, 441}, {2048, 128},
        {64, 2048},
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(*cases); ++i) {
        timeline(cases[i][0], cases[i][1]);
    }
    clockTenMinutes();
    puts("ALL DRIVER TESTS PASSED");
    return 0;
}
