// Load only the local build in this process. Never register a system device.
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreAudio/AudioHardware.h>
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    assert(argc == 2);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[1],
                                                          strlen(argv[1]), true);
    assert(url);
    CFPlugInRef plugin = CFPlugInCreate(NULL, url);
    assert(plugin);
    CFBundleRef bundle = CFPlugInGetBundle(plugin);
    assert(CFEqual(CFBundleGetIdentifier(bundle), CFSTR("com.microuter.audiodriver")));
    CFArrayRef factories = CFPlugInFindFactoriesForPlugInTypeInPlugIn(kAudioServerPlugInTypeUUID, plugin);
    assert(factories && CFArrayGetCount(factories) == 1);
    CFUUIDRef factory = CFArrayGetValueAtIndex(factories, 0);
    CFUUIDRef expected = CFUUIDCreateFromString(NULL, CFSTR("D0F359CF-9CD5-4A0E-9037-E61C99CB9FF3"));
    assert(CFEqual(factory, expected));
    IUnknownVTbl **unknown = CFPlugInInstanceCreate(NULL, factory, kAudioServerPlugInTypeUUID);
    assert(unknown);
    AudioServerPlugInDriverRef driver = NULL;
    assert((*unknown)->QueryInterface(unknown, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID),
                                      (LPVOID *)&driver) == S_OK);
    AudioServerPlugInHostInterface host = {0};
    assert(driver && (*driver)->Initialize(driver, &host) == noErr);
    AudioObjectPropertyAddress list = { kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectID devices[4];
    UInt32 bytes = 0;
    assert((*driver)->GetPropertyDataSize(driver, kAudioObjectPlugInObject, 0, &list, 0, NULL, &bytes) == noErr);
    assert(bytes == sizeof(devices));
    assert((*driver)->GetPropertyData(driver, kAudioObjectPlugInObject, 0, &list, 0, NULL,
                                      sizeof(devices), &bytes, devices) == noErr);
    assert(bytes == sizeof(devices));
    for (unsigned i = 0; i < 4; ++i) {
        assert(devices[i] != kAudioObjectUnknown);
        for (unsigned j = 0; j < i; ++j) assert(devices[i] != devices[j]);
        AudioObjectPropertyAddress hidden = { kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal, 0 };
        UInt32 value = 0;
        assert((*driver)->GetPropertyData(driver, devices[i], 0, &hidden, 0, NULL,
                                          sizeof(value), &bytes, &value) == noErr);
        assert(bytes == sizeof(value) && value == i % 2);
    }
    (*driver)->Release(driver);
    (*unknown)->Release(unknown);
    CFRelease(expected);
    CFRelease(factories);
    CFRelease(plugin);
    CFRelease(url);
    puts("PASS  local bundle factory, driver interface and four distinct devices");
}
