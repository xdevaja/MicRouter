/*
 * MicRouter HAL plug-in. See NOTICE.md for driver credits.
 * A pair has one public input and one hidden output on the same timeline.
 * The Swift app supplies audio or silence and owns all shortcut policy.
 */
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreAudio/AudioHardware.h>
#include <CoreFoundation/CFPlugInCOM.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <math.h>
#include "MicRouterAudioCore.h"

/* ------------------------------------------------------------------------- */
#pragma mark Object IDs
/* ------------------------------------------------------------------------- */

// Devices and their streams use the same ordering, with one slot per device.
enum {
    kPlugin = kAudioObjectPlugInObject,
    kMic = 2, kWriter, kMic2, kWriter2,
    kInputStream, kOutputStream, kInputStream2, kOutputStream2,
    kBox, kLastObject = kBox,
    kDeviceCount = 2 * MR_ROUTES
};
_Static_assert(kInputStream - kMic == kDeviceCount, "Update the device table for new routes");

static bool validDriver(AudioServerPlugInDriverRef driver);
static bool isObject(AudioObjectID id) { return id >= kPlugin && id <= kLastObject; }
static bool isMic(AudioObjectID id)    { return id == kMic || id == kMic2; }
static bool isWriter(AudioObjectID id) { return id == kWriter || id == kWriter2; }
static bool isDevice(AudioObjectID id) { return isMic(id) || isWriter(id); }
static bool isStream(AudioObjectID id) { return id >= kInputStream && id <= kOutputStream2; }
static bool isBox(AudioObjectID id)    { return id == kBox; }
static unsigned routeFor(AudioObjectID device) { return (device - kMic) / 2; }
static AudioObjectID deviceFor(AudioObjectID stream) { return stream - kDeviceCount; }
static AudioObjectID streamFor(AudioObjectID device) { return device + kDeviceCount; }

#define MR_BUNDLE_ID    "com.microuter.audiodriver"
#define MR_MODEL_UID    "com.microuter.model"
#define MR_MANUFACTURER "MicRouter"
#define MR_CLOCK_DOMAIN 0x4D523031u /* MR01 */
#define MR_DELAY_FRAMES 1024u

static CFStringRef deviceUID(AudioObjectID id) {
    switch (id) {
        case kMic:     return CFSTR("com.microuter.microphone.1");
        case kWriter:  return CFSTR("com.microuter.microphone.1.writer");
        case kMic2:    return CFSTR("com.microuter.microphone.2");
        case kWriter2: return CFSTR("com.microuter.microphone.2.writer");
        default:       return NULL;
    }
}
static CFStringRef boxUID(void)    { return CFSTR("com.microuter.microphone.box"); }
static CFStringRef boxName(void)   { return CFSTR("MicRouter Audio"); }
static CFStringRef boxSerial(void) { return CFSTR("MR-MIC-1"); }

static AudioStreamBasicDescription format(void) {
    AudioStreamBasicDescription f = {0};
    f.mSampleRate = MR_SAMPLE_RATE;
    f.mFormatID = kAudioFormatLinearPCM;
    f.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian |
                     kAudioFormatFlagIsPacked;
    f.mBytesPerPacket = MR_CHANNELS * sizeof(Float32);
    f.mBytesPerFrame = f.mBytesPerPacket;
    f.mFramesPerPacket = 1;
    f.mChannelsPerFrame = MR_CHANNELS;
    f.mBitsPerChannel = 32;
    return f;
}

static bool supportedFormat(const AudioStreamBasicDescription *f) {
    AudioStreamBasicDescription wanted = format();
    return f->mSampleRate == wanted.mSampleRate &&
           f->mFormatID == wanted.mFormatID &&
           f->mFormatFlags == wanted.mFormatFlags &&
           f->mBytesPerPacket == wanted.mBytesPerPacket &&
           f->mFramesPerPacket == 1 &&
           f->mBytesPerFrame == wanted.mBytesPerFrame &&
           f->mChannelsPerFrame == MR_CHANNELS &&
           f->mBitsPerChannel == 32;
}

/* ------------------------------------------------------------------------- */
#pragma mark State
/* ------------------------------------------------------------------------- */

static AudioServerPlugInHostRef gHost;
static _Atomic UInt32 gRefs = 1;
static _Atomic UInt32 gReaders[MR_ROUTES];
static _Atomic bool gStreamActive[kDeviceCount];
static AudioServerPlugInDriverInterface gInterface;
static AudioServerPlugInDriverInterface *gInterfacePointer = &gInterface;
static AudioServerPlugInDriverRef gDriver = &gInterfacePointer;

static void initState(void) {
    for (unsigned k = 0; k < MR_ROUTES; ++k) atomic_store(&gReaders[k], 0);
    for (unsigned k = 0; k < kDeviceCount; ++k) {
        atomic_store(&gStreamActive[k], true);
    }
}

static bool isIOScope(AudioObjectPropertyScope scope) {
    return scope == kAudioObjectPropertyScopeInput ||
           scope == kAudioObjectPropertyScopeOutput;
}

/* Does this device expose a stream in the given direction? */
static bool populatedScope(AudioObjectID id, AudioObjectPropertyScope scope) {
    return scope == kAudioObjectPropertyScopeGlobal ||
           (isMic(id) && scope == kAudioObjectPropertyScopeInput) ||
           (isWriter(id) && scope == kAudioObjectPropertyScopeOutput);
}

static unsigned streamSlot(AudioObjectID stream) {
    return stream - kInputStream;
}

/* ------------------------------------------------------------------------- */
#pragma mark Small helpers
/* ------------------------------------------------------------------------- */

static OSStatus copyValue(UInt32 capacity, UInt32 *written, void *out,
                          const void *value, UInt32 bytes) {
    *written = 0;
    if (capacity < bytes || (bytes && !out)) return kAudioHardwareBadPropertySizeError;
    if (bytes) memcpy(out, value, bytes);
    *written = bytes;
    return noErr;
}

static OSStatus copyArray(UInt32 capacity, UInt32 *written, void *out,
                          const void *values, UInt32 count, UInt32 stride) {
    UInt32 n = capacity / stride;
    if (n > count) n = count;
    return copyValue(capacity, written, out, values, n * stride);
}

static OSStatus copyString(UInt32 capacity, UInt32 *written, void *out, CFStringRef value) {
    if (capacity < sizeof(value) || !out) return kAudioHardwareBadPropertySizeError;
    CFRetain(value);
    return copyValue(capacity, written, out, &value, sizeof(value));
}

static CFStringRef objectName(AudioObjectID id) {
    if (id == kPlugin) return CFSTR("MicRouter Audio Driver");
    if (isMic(id)) return id == kMic ? CFSTR("MicRouter 1") : CFSTR("MicRouter 2");
    if (isWriter(id)) return id == kWriter ? CFSTR("MicRouter Writer 1") : CFSTR("MicRouter Writer 2");
    if (isMic(deviceFor(id))) return CFSTR("Microphone Input");
    if (isWriter(deviceFor(id))) return CFSTR("Audio Feed");
    if (isBox(id)) return boxName();
    return CFSTR("MicRouter Audio");
}

static UInt32 ownedObjects(AudioObjectID id, AudioObjectPropertyScope scope, AudioObjectID out[8]) {
    UInt32 n = 0;
    if (id == kPlugin || isBox(id)) {
        if (id == kPlugin && scope == kAudioObjectPropertyScopeGlobal) out[n++] = kBox;
        for (AudioObjectID device = kMic; device <= kWriter2; ++device) {
            if (populatedScope(device, scope)) out[n++] = device;
        }
    } else if (isDevice(id) && populatedScope(id, scope)) {
        out[n++] = streamFor(id);
    }
    return n;
}

/* ------------------------------------------------------------------------- */
#pragma mark Property size
/* ------------------------------------------------------------------------- */

static OSStatus propertySize(AudioObjectID id, const AudioObjectPropertyAddress *a, UInt32 *size) {
    if (!isObject(id)) return kAudioHardwareBadObjectError;
    if (!a || !size) return kAudioHardwareIllegalOperationError;
    if (a->mElement != kAudioObjectPropertyElementMain) return kAudioHardwareUnknownPropertyError;

    const AudioObjectPropertySelector s = a->mSelector;
    const AudioObjectPropertyScope scope = a->mScope;
    const bool global = scope == kAudioObjectPropertyScopeGlobal;

    if (s == kAudioObjectPropertyOwnedObjects) {
        AudioObjectID values[8];
        *size = ownedObjects(id, scope, values) * (UInt32)sizeof(AudioObjectID);
        return noErr;
    }
    if (!global && !(isDevice(id) && isIOScope(scope))) {
        return kAudioHardwareUnknownPropertyError;
    }

    switch (s) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
            if (!global) break;
            *size = sizeof(UInt32);
            return noErr;
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
            if (!global) break;
            *size = sizeof(CFStringRef);
            return noErr;
    }

    if (id == kPlugin && global) {
        switch (s) {
            case kAudioPlugInPropertyBundleID:
            case kAudioPlugInPropertyResourceBundle:
                *size = sizeof(CFStringRef);
                return noErr;
            case kAudioPlugInPropertyDeviceList:
                *size = kDeviceCount * (UInt32)sizeof(AudioObjectID);
                return noErr;
            case kAudioPlugInPropertyBoxList:
                *size = (UInt32)sizeof(AudioObjectID);
                return noErr;
            case kAudioPlugInPropertyTranslateUIDToDevice:
            case kAudioPlugInPropertyTranslateUIDToBox:
                *size = sizeof(AudioObjectID);
                return noErr;
            case kAudioPlugInPropertyClockDeviceList:
                *size = 0;
                return noErr;
        }
    }

    if (isBox(id) && global) {
        switch (s) {
            case kAudioBoxPropertyBoxUID:
            case kAudioObjectPropertyModelName:
            case kAudioObjectPropertySerialNumber:
            case kAudioObjectPropertyFirmwareVersion:
                *size = sizeof(CFStringRef);
                return noErr;
            case kAudioBoxPropertyTransportType:
            case kAudioBoxPropertyHasAudio:
            case kAudioBoxPropertyHasVideo:
            case kAudioBoxPropertyHasMIDI:
            case kAudioBoxPropertyIsProtected:
            case kAudioBoxPropertyAcquired:
            case kAudioBoxPropertyAcquisitionFailed:
            case kAudioObjectPropertyIdentify:
                *size = sizeof(UInt32);
                return noErr;
            case kAudioBoxPropertyDeviceList:
                *size = kDeviceCount * (UInt32)sizeof(AudioObjectID);
                return noErr;
            case kAudioBoxPropertyClockDeviceList:
                *size = 0;
                return noErr;
        }
    }

    if (isDevice(id)) {
        switch (s) {
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID:
                if (!global) break;
                *size = sizeof(CFStringRef);
                return noErr;
            case kAudioDevicePropertyTransportType:
            case kAudioDevicePropertyClockDomain:
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceIsRunningSomewhere:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyZeroTimeStampPeriod:
            case kAudioDevicePropertyClockIsStable:
                if (!global) break;
                *size = sizeof(UInt32);
                return noErr;
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertySafetyOffset:
                if (!isIOScope(scope)) break;
                *size = sizeof(UInt32);
                return noErr;
            case kAudioDevicePropertyStreams:
                *size = populatedScope(id, scope) ? (UInt32)sizeof(AudioObjectID) : 0;
                return noErr;
            case kAudioDevicePropertyStreamConfiguration:
                if (!isIOScope(scope)) break;
                *size = (UInt32)offsetof(AudioBufferList, mBuffers) +
                        (populatedScope(id, scope) ? (UInt32)sizeof(AudioBuffer) : 0);
                return noErr;
            case kAudioObjectPropertyControlList:
                *size = 0;
                return noErr;
            case kAudioDevicePropertyNominalSampleRate:
                if (!global) break;
                *size = sizeof(Float64);
                return noErr;
            case kAudioDevicePropertyAvailableNominalSampleRates:
                if (!global) break;
                *size = sizeof(AudioValueRange);
                return noErr;
            case kAudioDevicePropertyRelatedDevices:
                if (!global) break;
                *size = 2u * (UInt32)sizeof(AudioObjectID);
                return noErr;

            case kAudioDevicePropertyPreferredChannelsForStereo:
                if (!isIOScope(scope) || !populatedScope(id, scope)) break;
                *size = 2u * (UInt32)sizeof(UInt32);
                return noErr;
            case kAudioDevicePropertyPreferredChannelLayout:
                if (!isIOScope(scope) || !populatedScope(id, scope)) break;
                *size = (UInt32)offsetof(AudioChannelLayout, mChannelDescriptions) +
                        2u * (UInt32)sizeof(AudioChannelDescription);
                return noErr;
        }
    }

    if (isStream(id) && global) {
        switch (s) {
            case kAudioStreamPropertyIsActive:
            case kAudioStreamPropertyDirection:
            case kAudioStreamPropertyTerminalType:
            case kAudioStreamPropertyStartingChannel:
            case kAudioStreamPropertyLatency:
                *size = sizeof(UInt32);
                return noErr;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                *size = sizeof(AudioStreamBasicDescription);
                return noErr;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                *size = sizeof(AudioStreamRangedDescription);
                return noErr;
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

/* ------------------------------------------------------------------------- */
#pragma mark Property get
/* ------------------------------------------------------------------------- */

static OSStatus getData(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                        const AudioObjectPropertyAddress *a, UInt32 qsize, const void *qdata,
                        UInt32 capacity, UInt32 *written, void *out) {
    (void)pid; (void)qsize; (void)qdata;
    if (!validDriver(d)) return kAudioHardwareBadObjectError;
    if (!written) return kAudioHardwareIllegalOperationError;
    *written = 0;
    UInt32 size;
    OSStatus err = propertySize(id, a, &size);
    if (err) return err;

    const UInt32 s = a->mSelector;
    const AudioObjectPropertyScope scope = a->mScope;
    UInt32 u = 0;
    AudioObjectID ids[8];

#define RETURN_U(v) do { u = (UInt32)(v); return copyValue(capacity, written, out, &u, sizeof(u)); } while (0)
#define RETURN_IDS(n) return copyArray(capacity, written, out, ids, (n), sizeof(AudioObjectID))

    switch (s) {
        case kAudioObjectPropertyBaseClass:
            RETURN_U(kAudioObjectClassID);
        case kAudioObjectPropertyClass:
            RETURN_U(id == kPlugin ? kAudioPlugInClassID :
                     isBox(id) ? kAudioBoxClassID :
                     isDevice(id) ? kAudioDeviceClassID : kAudioStreamClassID);
        case kAudioObjectPropertyOwner:
            RETURN_U(id == kPlugin ? kAudioObjectUnknown :
                     isStream(id) ? deviceFor(id) : kPlugin);
        case kAudioObjectPropertyName:
            return copyString(capacity, written, out, objectName(id));
        case kAudioObjectPropertyManufacturer:
            return copyString(capacity, written, out, CFSTR(MR_MANUFACTURER));
        case kAudioObjectPropertyOwnedObjects: {
            UInt32 n = ownedObjects(id, scope, ids);
            RETURN_IDS(n);
        }
    }

    if (id == kPlugin) {
        switch (s) {
            case kAudioPlugInPropertyBundleID:
                return copyString(capacity, written, out, CFSTR(MR_BUNDLE_ID));
            case kAudioPlugInPropertyResourceBundle:
                return copyString(capacity, written, out, CFSTR(""));
            case kAudioPlugInPropertyDeviceList:
                RETURN_IDS(ownedObjects(kBox, scope, ids));
            case kAudioPlugInPropertyBoxList:
                ids[0] = kBox;
                RETURN_IDS(1);
            case kAudioPlugInPropertyTranslateUIDToBox:
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                if (qsize != sizeof(CFStringRef) || !qdata) return kAudioHardwareBadPropertySizeError;
                CFStringRef uid = *(const CFStringRef *)qdata;
                if (!uid || CFGetTypeID(uid) != CFStringGetTypeID()) return kAudioHardwareIllegalOperationError;
                u = kAudioObjectUnknown;
                if (s == kAudioPlugInPropertyTranslateUIDToBox) {
                    if (CFEqual(uid, boxUID())) u = kBox;
                } else {
                    for (AudioObjectID device = kMic; device <= kWriter2; ++device) {
                        if (CFEqual(uid, deviceUID(device))) { u = device; break; }
                    }
                }
                return copyValue(capacity, written, out, &u, sizeof(u));
            }
            case kAudioPlugInPropertyClockDeviceList:
                RETURN_IDS(0);
        }
    }

    if (isBox(id)) {
        switch (s) {
            case kAudioBoxPropertyBoxUID:
                return copyString(capacity, written, out, boxUID());
            case kAudioObjectPropertyModelName:
                return copyString(capacity, written, out, CFSTR("MicRouter Virtual Audio"));
            case kAudioObjectPropertySerialNumber:
                return copyString(capacity, written, out, boxSerial());
            case kAudioObjectPropertyFirmwareVersion:
                return copyString(capacity, written, out, CFSTR("1.0.0"));
            case kAudioBoxPropertyTransportType:
                RETURN_U(kAudioDeviceTransportTypeVirtual);
            case kAudioBoxPropertyHasAudio:
            case kAudioBoxPropertyAcquired:
                RETURN_U(1);
            case kAudioBoxPropertyHasVideo:
            case kAudioBoxPropertyHasMIDI:
            case kAudioBoxPropertyIsProtected:
            case kAudioBoxPropertyAcquisitionFailed:
            case kAudioObjectPropertyIdentify:
                RETURN_U(0);
            case kAudioBoxPropertyDeviceList:
                RETURN_IDS(ownedObjects(kBox, scope, ids));
            case kAudioBoxPropertyClockDeviceList:
                RETURN_IDS(0);
        }
    }

    if (isDevice(id)) {
        switch (s) {
            case kAudioDevicePropertyDeviceUID:
                return copyString(capacity, written, out, deviceUID(id));
            case kAudioDevicePropertyModelUID:
                return copyString(capacity, written, out, CFSTR(MR_MODEL_UID));
            case kAudioDevicePropertyTransportType:
                RETURN_U(kAudioDeviceTransportTypeVirtual);
            case kAudioDevicePropertyClockDomain:
                RETURN_U(MR_CLOCK_DOMAIN);
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyClockIsStable:
                RETURN_U(1);
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceIsRunningSomewhere:
                if (isWriter(id)) RETURN_U(MRWriterRunning(routeFor(id)));
                RETURN_U(atomic_load_explicit(&gReaders[routeFor(id)],
                                              memory_order_relaxed) != 0);
            case kAudioDevicePropertyIsHidden:
                RETURN_U(isWriter(id) ? 1 : 0);
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                RETURN_U(isMic(id) && scope == kAudioObjectPropertyScopeInput);
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                RETURN_U(0);
            case kAudioDevicePropertyLatency:
                RETURN_U(isMic(id) && scope == kAudioObjectPropertyScopeInput ? MR_DELAY_FRAMES : 0);
            case kAudioDevicePropertySafetyOffset:
                RETURN_U(0);
            case kAudioDevicePropertyZeroTimeStampPeriod:
                RETURN_U(MR_PERIOD_FRAMES);
            case kAudioDevicePropertyStreams:
                if (!populatedScope(id, scope)) RETURN_IDS(0);
                ids[0] = streamFor(id);
                RETURN_IDS(1);
            case kAudioDevicePropertyStreamConfiguration: {
                UInt32 n = populatedScope(id, scope) ? 1u : 0u;
                UInt32 need = (UInt32)offsetof(AudioBufferList, mBuffers) +
                              n * (UInt32)sizeof(AudioBuffer);
                if (capacity < need || !out) return kAudioHardwareBadPropertySizeError;
                memset(out, 0, need);
                AudioBufferList *abl = (AudioBufferList *)out;
                abl->mNumberBuffers = n;
                if (n) {
                    abl->mBuffers[0].mNumberChannels = MR_CHANNELS;
                    abl->mBuffers[0].mDataByteSize = 0;
                    abl->mBuffers[0].mData = NULL;
                }
                *written = need;
                return noErr;
            }
            case kAudioObjectPropertyControlList:
                RETURN_IDS(0);
            case kAudioDevicePropertyRelatedDevices:
                ids[0] = kMic + 2 * routeFor(id);
                ids[1] = ids[0] + 1;
                RETURN_IDS(2);
            case kAudioDevicePropertyNominalSampleRate: {
                Float64 rate = MR_SAMPLE_RATE;
                return copyValue(capacity, written, out, &rate, sizeof(rate));
            }
            case kAudioDevicePropertyAvailableNominalSampleRates: {
                AudioValueRange range = { MR_SAMPLE_RATE, MR_SAMPLE_RATE };
                return copyArray(capacity, written, out, &range, 1, sizeof(range));
            }
            case kAudioDevicePropertyPreferredChannelsForStereo:
                ids[0] = 1; ids[1] = 2;
                RETURN_IDS(2);
            case kAudioDevicePropertyPreferredChannelLayout: {
                struct {
                    AudioChannelLayout layout;
                    AudioChannelDescription extra;
                } storage;
                memset(&storage, 0, sizeof(storage));
                storage.layout.mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
                storage.layout.mNumberChannelDescriptions = 2;
                storage.layout.mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Left;
                storage.extra.mChannelLabel = kAudioChannelLabel_Right;
                return copyValue(capacity, written, out, &storage, size);
            }
        }
    }

    if (isStream(id)) {
        unsigned slot = streamSlot(id);
        switch (s) {
            case kAudioStreamPropertyIsActive:
                RETURN_U(atomic_load_explicit(&gStreamActive[slot],
                                              memory_order_relaxed) ? 1u : 0u);
            case kAudioStreamPropertyDirection:
                RETURN_U(isMic(deviceFor(id)) ? 1u : 0u);
            case kAudioStreamPropertyTerminalType:
                RETURN_U(isMic(deviceFor(id)) ?
                         kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine);
            case kAudioStreamPropertyStartingChannel:
                RETURN_U(1);
            case kAudioStreamPropertyLatency:
                RETURN_U(0);
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat: {
                AudioStreamBasicDescription f = format();
                return copyValue(capacity, written, out, &f, sizeof(f));
            }
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats: {
                AudioStreamRangedDescription rd;
                memset(&rd, 0, sizeof(rd));
                rd.mFormat = format();
                rd.mSampleRateRange.mMinimum = MR_SAMPLE_RATE;
                rd.mSampleRateRange.mMaximum = MR_SAMPLE_RATE;
                return copyArray(capacity, written, out, &rd, 1, sizeof(rd));
            }
        }
    }

    return kAudioHardwareUnknownPropertyError;
#undef RETURN_U
#undef RETURN_IDS
}

/* ------------------------------------------------------------------------- */
#pragma mark Property set
/* ------------------------------------------------------------------------- */

static OSStatus settable(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                         const AudioObjectPropertyAddress *a, Boolean *outIsSettable) {
    (void)pid;
    if (!validDriver(d)) return kAudioHardwareBadObjectError;
    if (!outIsSettable) return kAudioHardwareIllegalOperationError;
    UInt32 size;
    OSStatus err = propertySize(id, a, &size);
    if (err) return err;
    *outIsSettable = (Boolean)(
        (isDevice(id) && a->mSelector == kAudioDevicePropertyNominalSampleRate) ||
        (isStream(id) && (a->mSelector == kAudioStreamPropertyIsActive ||
                          a->mSelector == kAudioStreamPropertyVirtualFormat ||
                          a->mSelector == kAudioStreamPropertyPhysicalFormat)));
    return noErr;
}

static OSStatus setData(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                        const AudioObjectPropertyAddress *a, UInt32 qsize, const void *qdata,
                        UInt32 size, const void *data) {
    (void)qsize; (void)qdata;
    Boolean canSet = false;
    OSStatus err = settable(d, id, pid, a, &canSet);
    if (err) return err;
    if (!canSet) return kAudioHardwareUnsupportedOperationError;
    if (!data) return kAudioHardwareIllegalOperationError;

    if (isDevice(id)) {
        if (size != sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        return *(const Float64 *)data == MR_SAMPLE_RATE ? noErr : kAudioHardwareIllegalOperationError;
    }
    if (isStream(id)) {
        if (a->mSelector == kAudioStreamPropertyIsActive) {
            if (size != sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            bool active = *(const UInt32 *)data != 0;
            unsigned slot = streamSlot(id);
            if (atomic_exchange_explicit(&gStreamActive[slot], active,
                                         memory_order_relaxed) != active && gHost) {
                AudioObjectPropertyAddress changed = *a;
                gHost->PropertiesChanged(gHost, id, 1, &changed);
            }
            return noErr;
        }
        if (size != sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        return supportedFormat(data) ? noErr : kAudioDeviceUnsupportedFormatError;
    }
    return kAudioHardwareUnsupportedOperationError;
}

/* ------------------------------------------------------------------------- */
#pragma mark Driver entry points
/* ------------------------------------------------------------------------- */

static bool validDriver(AudioServerPlugInDriverRef d) { return d == gDriver; }

static ULONG addRef(void *d) {
    if (d != gDriver) return 0;
    return atomic_fetch_add_explicit(&gRefs, 1, memory_order_relaxed) + 1;
}

static ULONG releaseRef(void *d) {
    if (d != gDriver) return 0;
    UInt32 n = atomic_load_explicit(&gRefs, memory_order_relaxed);
    while (n && !atomic_compare_exchange_weak_explicit(&gRefs, &n, n - 1,
                                                       memory_order_relaxed,
                                                       memory_order_relaxed)) {}
    return n ? n - 1 : 0;
}

static HRESULT queryInterface(void *d, REFIID iid, LPVOID *out) {
    if (!out) return E_POINTER;
    *out = NULL;
    if (d != gDriver) return E_NOINTERFACE;
    CFUUIDRef uuid = CFUUIDCreateFromUUIDBytes(NULL, iid);
    /* Newer hosts use the new interface UUID; older hosts still query the
       historical one.  Accept both plus IUnknown. */
    static const CFUUIDBytes legacyBytes = {
        0xEA, 0xAF, 0x5B, 0x97, 0xB9, 0x65, 0x4F, 0x68,
        0x98, 0x15, 0xE7, 0x18, 0x33, 0x08, 0x62, 0xD5
    };
    CFUUIDRef legacy = CFUUIDCreateFromUUIDBytes(NULL, legacyBytes);
    bool match = CFEqual(uuid, IUnknownUUID) ||
                 CFEqual(uuid, kAudioServerPlugInDriverInterfaceUUID) ||
                 (legacy && CFEqual(uuid, legacy));
    if (legacy) CFRelease(legacy);
    CFRelease(uuid);
    if (!match) return E_NOINTERFACE;
    addRef(d);
    *out = gDriver;
    return S_OK;
}

__attribute__((visibility("default")))
void *MicRouter_Create(CFAllocatorRef allocator, CFUUIDRef requestedType) {
    (void)allocator;
    if (!requestedType || !CFEqual(requestedType, kAudioServerPlugInTypeUUID)) return NULL;
    return gDriver;
}

static OSStatus initialize(AudioServerPlugInDriverRef d, AudioServerPlugInHostRef host) {
    if (!validDriver(d)) return kAudioHardwareBadObjectError;
    gHost = host;
    initState();
    MRInitialize();
    return noErr;
}

static OSStatus createDevice(AudioServerPlugInDriverRef d, CFDictionaryRef desc,
                             const AudioServerPlugInClientInfo *client, AudioObjectID *out) {
    (void)desc; (void)client;
    if (out) *out = kAudioObjectUnknown;
    return validDriver(d) ? kAudioHardwareUnsupportedOperationError : kAudioHardwareBadObjectError;
}

static OSStatus destroyDevice(AudioServerPlugInDriverRef d, AudioObjectID id) {
    return validDriver(d) && isDevice(id) ? kAudioHardwareUnsupportedOperationError
                                          : kAudioHardwareBadObjectError;
}

static OSStatus clientChange(AudioServerPlugInDriverRef d, AudioObjectID id,
                             const AudioServerPlugInClientInfo *client) {
    if (!validDriver(d) || !isDevice(id)) return kAudioHardwareBadObjectError;
    return client ? noErr : kAudioHardwareIllegalOperationError;
}

static OSStatus removeClient(AudioServerPlugInDriverRef d, AudioObjectID id,
                             const AudioServerPlugInClientInfo *client) {
    OSStatus status = clientChange(d, id, client);
    if (status == noErr && isWriter(id)) MRStopIO(routeFor(id), client->mClientID);
    return status;
}

static OSStatus performChange(AudioServerPlugInDriverRef d, AudioObjectID id,
                              UInt64 action, void *info) {
    (void)action; (void)info;
    return validDriver(d) && isDevice(id) ? kAudioHardwareUnsupportedOperationError
                                          : kAudioHardwareBadObjectError;
}

static OSStatus abortChange(AudioServerPlugInDriverRef d, AudioObjectID id,
                            UInt64 action, void *info) {
    (void)action; (void)info;
    return validDriver(d) && isDevice(id) ? noErr : kAudioHardwareBadObjectError;
}

static OSStatus startIO(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 clientID) {
    if (!validDriver(d) || !isDevice(id)) return kAudioHardwareBadObjectError;
    if (isWriter(id)) {
        return MRStartIO(routeFor(id), clientID) == 0 ? noErr : kAudioHardwareIllegalOperationError;
    }
    atomic_fetch_add_explicit(&gReaders[routeFor(id)], 1, memory_order_relaxed);
    return noErr;
}

static OSStatus stopIO(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 clientID) {
    if (!validDriver(d) || !isDevice(id)) return kAudioHardwareBadObjectError;
    if (isWriter(id)) {
        MRStopIO(routeFor(id), clientID);
        return noErr;
    }
    _Atomic UInt32 *slot = &gReaders[routeFor(id)];
    UInt32 n = atomic_load_explicit(slot, memory_order_relaxed);
    while (n && !atomic_compare_exchange_weak_explicit(slot, &n, n - 1,
                                                       memory_order_relaxed,
                                                       memory_order_relaxed)) {}
    return noErr;
}

static OSStatus zeroTime(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 clientID,
                         Float64 *outSampleTime, UInt64 *outHostTime, UInt64 *outSeed) {
    (void)clientID;
    if (!validDriver(d) || !isDevice(id)) return kAudioHardwareBadObjectError;
    if (!outSampleTime || !outHostTime || !outSeed) return kAudioHardwareIllegalOperationError;
    double sample;
    uint64_t host, seed;
    MRGetZeroTimeStamp(&sample, &host, &seed);
    *outSampleTime = sample;
    *outHostTime = host;
    *outSeed = seed;
    return noErr;
}

static OSStatus willDo(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 clientID,
                       UInt32 operationID, Boolean *outWillDo, Boolean *outWillDoInPlace) {
    (void)clientID;
    if (!validDriver(d) || !isDevice(id)) return kAudioHardwareBadObjectError;
    if (outWillDo) {
        *outWillDo = (isMic(id) && operationID == kAudioServerPlugInIOOperationReadInput) ||
                     (isWriter(id) && operationID == kAudioServerPlugInIOOperationWriteMix);
    }
    if (outWillDoInPlace) *outWillDoInPlace = true;
    return noErr;
}

static OSStatus beginEnd(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 clientID,
                         UInt32 operationID, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle) {
    (void)clientID; (void)operationID; (void)frames; (void)cycle;
    return validDriver(d) && isDevice(id) ? noErr : kAudioHardwareBadObjectError;
}

static OSStatus doIO(AudioServerPlugInDriverRef d, AudioObjectID id, AudioObjectID stream,
                     UInt32 clientID, UInt32 operationID, UInt32 frames,
                     const AudioServerPlugInIOCycleInfo *cycle, void *mainBuffer,
                     void *secondaryBuffer) {
    (void)secondaryBuffer;
    if (!validDriver(d) || !isDevice(id) || stream != streamFor(id)) return kAudioHardwareBadObjectError;
    if (!frames) return noErr;
    if (!mainBuffer || !cycle) return kAudioHardwareIllegalOperationError;

    if (isMic(id) && operationID == kAudioServerPlugInIOOperationReadInput) {
        bool active = atomic_load_explicit(&gStreamActive[streamSlot(stream)], memory_order_relaxed);
        bool valid = (cycle->mInputTime.mFlags & kAudioTimeStampSampleTimeValid) != 0 &&
                     isfinite(cycle->mInputTime.mSampleTime);
        if (!active || !valid) {
            memset(mainBuffer, 0, (size_t)frames * MR_CHANNELS * sizeof(Float32));
        } else {
            MRRead(routeFor(id), (float *)mainBuffer, frames, cycle->mInputTime.mSampleTime);
        }
        return noErr;
    }

    if (isWriter(id) && operationID == kAudioServerPlugInIOOperationWriteMix) {
        bool active = atomic_load_explicit(&gStreamActive[streamSlot(stream)], memory_order_relaxed);
        bool valid = (cycle->mOutputTime.mFlags & kAudioTimeStampSampleTimeValid) != 0 &&
                     isfinite(cycle->mOutputTime.mSampleTime);
        if (active && valid) {
            MRWrite(routeFor(id), (const float *)mainBuffer, frames,
                    cycle->mOutputTime.mSampleTime, clientID);
        }
        return noErr;
    }

    return kAudioHardwareUnsupportedOperationError;
}

/* ------------------------------------------------------------------------- */
#pragma mark Wrappers
/* ------------------------------------------------------------------------- */

static Boolean hasProperty(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                           const AudioObjectPropertyAddress *a) {
    (void)pid;
    UInt32 size;
    return validDriver(d) && propertySize(id, a, &size) == noErr;
}

static OSStatus isPropertySettable(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                                   const AudioObjectPropertyAddress *a, Boolean *out) {
    return settable(d, id, pid, a, out);
}

static OSStatus getPropertyDataSize(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                                    const AudioObjectPropertyAddress *a, UInt32 qsize,
                                    const void *qdata, UInt32 *out) {
    (void)pid; (void)qsize; (void)qdata;
    if (!validDriver(d)) return kAudioHardwareBadObjectError;
    return propertySize(id, a, out);
}

static OSStatus getPropertyData(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                                const AudioObjectPropertyAddress *a, UInt32 qsize,
                                const void *qdata, UInt32 inDataSize, UInt32 *outDataSize,
                                void *outData) {
    return getData(d, id, pid, a, qsize, qdata, inDataSize, outDataSize, outData);
}

static OSStatus setPropertyData(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid,
                                const AudioObjectPropertyAddress *a, UInt32 qsize,
                                const void *qdata, UInt32 inDataSize, const void *inData) {
    return setData(d, id, pid, a, qsize, qdata, inDataSize, inData);
}

static AudioServerPlugInDriverInterface gInterface = {
    NULL,
    queryInterface,
    addRef,
    releaseRef,
    initialize,
    createDevice,
    destroyDevice,
    clientChange,
    removeClient,
    performChange,
    abortChange,
    hasProperty,
    isPropertySettable,
    getPropertyDataSize,
    getPropertyData,
    setPropertyData,
    startIO,
    stopIO,
    zeroTime,
    willDo,
    beginEnd,
    doIO,
    beginEnd
};
