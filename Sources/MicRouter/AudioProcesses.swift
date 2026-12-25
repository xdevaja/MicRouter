import AppKit
import CoreAudio
import Darwin
import Foundation
import MicRouterCore

// Ported from QuietHold's AudioProcesses (Sources/QuietHoldApp/AudioProcesses.swift)
// and adapted to inspect multiple virtual microphone device UIDs.

/// Public-API view of which processes are currently capturing from one or more
/// virtual microphones. Uses `kAudioHardwarePropertyProcessObjectList`, the
/// per-process `kAudioProcessPropertyDevices` input list, and bundle
/// identifiers. Nothing here runs on a real-time audio path, reads audio,
/// changes another process, or touches the physical microphone.
enum AudioProcesses {
    static func consumers(for deviceUIDs: [String]) -> [LiveConsumer] {
        var uidsByDeviceID: [AudioDeviceID: [String]] = [:]
        var seenUIDs = Set<String>()
        for uid in deviceUIDs where !uid.isEmpty && seenUIDs.insert(uid).inserted {
            guard let device = CoreAudioDevices.device(withUID: uid) else { continue }
            uidsByDeviceID[device.id, default: []].append(uid)
        }
        guard !uidsByDeviceID.isEmpty else { return [] }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            CoreAudioDevices.systemObject, &address, 0, nil, &size
        ) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }
        var processes = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(
            CoreAudioDevices.systemObject, &address, 0, nil, &size, &processes
        ) == noErr else {
            return []
        }

        var result: [LiveConsumer] = []
        var seen = Set<String>()
        for process in processes {
            let devices = inputDevices(for: process)
            guard !devices.isEmpty else { continue }
            let matchedUIDs = devices.flatMap { uidsByDeviceID[$0] ?? [] }
            guard !matchedUIDs.isEmpty else { continue }

            let pid = pidForProcessObject(process)
            let bundleID = bundleIDForProcessObject(process, pid: pid)
            let name = nameForProcessObject(process, pid: pid, bundleID: bundleID)
            for deviceUID in matchedUIDs {
                let key = "\(deviceUID)|\(pid)|\(bundleID)"
                guard seen.insert(key).inserted else { continue }
                result.append(LiveConsumer(
                    bundleID: bundleID,
                    name: name,
                    pid: pid,
                    deviceUID: deviceUID
                ))
            }
        }
        return result
    }

    private static func pidForProcessObject(_ object: AudioObjectID) -> Int32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &pid) == noErr else {
            return 0
        }
        return pid
    }

    private static func bundleIDForProcessObject(_ object: AudioObjectID, pid: Int32) -> String {
        if let bundle = stringProperty(object, kAudioProcessPropertyBundleID), !bundle.isEmpty {
            return bundle
        }
        return bundleIdentifier(forPID: pid)
    }

    private static func nameForProcessObject(_ object: AudioObjectID, pid: Int32, bundleID: String) -> String {
        if let name = bundleDisplayName(forPID: pid), !name.isEmpty {
            return name
        }
        if let running = NSRunningApplication(processIdentifier: pid),
           let name = running.localizedName, !name.isEmpty {
            return name
        }
        if let name = stringProperty(object, kAudioObjectPropertyName), !name.isEmpty {
            return name
        }
        if let path = executablePath(forPID: pid) {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        return bundleID
    }

    /// Display name from the running process's `.app` bundle, so a helper
    /// launched by executable path is still named by its bundle rather than
    /// by its executable filename.
    private static func bundleDisplayName(forPID pid: Int32) -> String? {
        guard let bundlePath = applicationBundlePath(forPID: pid),
              let bundle = Bundle(path: bundlePath) else { return nil }
        let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        for candidate in [display, name] {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return nil
    }

    private static func inputDevices(for process: AudioObjectID) -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyDevices,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(process, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        guard count > 0 else { return [] }
        var devices = [AudioDeviceID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &devices) == noErr else {
            return []
        }
        return devices
    }

    private static func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: CFString? = nil
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value as String
    }

    // MARK: - Process identity helpers

    static func executablePath(forPID pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Bundle identifier for any process, including one launched from inside
    /// an `.app` bundle without LaunchServices registration.
    static func bundleIdentifier(forPID pid: Int32) -> String {
        guard pid > 0 else { return "" }
        if let running = NSRunningApplication(processIdentifier: pid),
           let bundleID = running.bundleIdentifier, !bundleID.isEmpty {
            return bundleID
        }
        guard let bundlePath = applicationBundlePath(forPID: pid),
              let bundle = Bundle(path: bundlePath),
              let bundleID = bundle.bundleIdentifier, !bundleID.isEmpty else {
            return ""
        }
        return bundleID
    }

    private static func applicationBundlePath(forPID pid: Int32) -> String? {
        guard pid > 0, let path = executablePath(forPID: pid) else { return nil }
        guard let range = path.range(of: ".app/Contents/MacOS/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }
}
