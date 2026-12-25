import Foundation
import CoreAudio
import AudioToolbox

public enum CoreAudioError: Error, LocalizedError, Equatable {
    case osStatus(operation: String, status: OSStatus)
    case deviceNotFound(uid: String)
    case noInputChannels(device: String)
    case noOutputChannels(device: String)
    case invalidStreamFormat(device: String, detail: String)
    case unsupportedSampleRate(device: String, rate: Double)
    case startFailed(device: String)
    case writerUnavailable(device: String)

    public var errorDescription: String? {
        switch self {
        case let .osStatus(operation, status):
            return "\(operation) failed (OSStatus \(status))"
        case let .deviceNotFound(uid):
            return "Audio device not found: \(uid)"
        case let .noInputChannels(device):
            return "\(device) has no input channels"
        case let .noOutputChannels(device):
            return "\(device) has no output channels"
        case let .invalidStreamFormat(device, detail):
            return "\(device) has an unsupported audio format: \(detail)"
        case let .unsupportedSampleRate(device, rate):
            return "\(device) reported an invalid sample rate (\(rate) Hz)"
        case let .writerUnavailable(device):
            return "Cannot reserve \(device). Close other writers and refresh devices."
        case let .startFailed(device):
            return "Could not start audio I/O on \(device)"
        }
    }
}

public struct AudioDeviceInfo: Identifiable, Equatable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let manufacturer: String
    public let inputChannels: Int
    public let outputChannels: Int
    public let nominalSampleRate: Double
    public let isAlive: Bool
    public let transportType: UInt32
    public let isHidden: Bool

    // Only public UIDs belong in preferences. Object IDs may change on every restart.
    var nativeWriterUID: String? {
        switch uid {
        case "com.microuter.microphone.1", "com.microuter.microphone.2": return uid + ".writer"
        default: return nil
        }
    }

    public var isNativeEndpoint: Bool { Self.isNativeUID(uid) }

    fileprivate static func isNativeUID(_ uid: String) -> Bool {
        uid.hasPrefix("com.microuter.microphone.")
    }

    fileprivate var hasNativeFormat: Bool {
        isAlive && id != kAudioObjectUnknown && nominalSampleRate == 48_000
            && transportType == kAudioDeviceTransportTypeVirtual
    }

    public var displayName: String { name.isEmpty ? uid : name }

    public var isBlackHole: Bool {
        let lowerUID = uid.lowercased()
        let lowerName = name.lowercased()
        return lowerUID.hasPrefix("blackhole") || lowerName.contains("blackhole")
    }

    /// Virtual devices created by Rogue Amoeba's Loopback app. Their UIDs look
    /// like `com.rogueamoeba.Loopback::<uuid>` and the manufacturer is
    /// "Rogue Amoeba Software, Inc."; users can give each device any name
    /// (for example "Roblox Mic" or "Discord Mic").
    public var isLoopbackAppDevice: Bool {
        let lowerUID = uid.lowercased()
        let lowerManufacturer = manufacturer.lowercased()
        return lowerUID.contains("rogueamoeba.loopback")
            || lowerUID.contains("loopbackaudio")
            || lowerManufacturer.contains("rogue amoeba")
    }

    /// A loopback-style virtual device exposes output channels that a driver
    /// loops back into its input channels, which is what lets MicRouter feed
    /// a virtual microphone without touching speakers.
    public var isVirtualLoopback: Bool {
        guard !isNativeEndpoint, !isHidden, outputChannels > 0 else { return false }
        if isBlackHole || isLoopbackAppDevice { return true }
        let haystack = "\(name) \(uid) \(manufacturer)".lowercased()
        return haystack.contains("loopback")
            || haystack.contains("soundflower")
            || haystack.contains("virtual")
    }

    /// Input-only virtual microphones must never feed the capture ring.
    public var isPhysicalInputCandidate: Bool {
        inputChannels > 0 && !isHidden && !uid.isEmpty && !isNativeEndpoint
            && transportType != kAudioDeviceTransportTypeVirtual
            && !isBlackHole && !isLoopbackAppDevice && !isVirtualLoopback
    }

    public var blackHoleRank: Int {
        let lower = uid.lowercased()
        if lower.contains("blackhole2ch") { return 0 }
        if lower.contains("blackhole16ch") { return 1 }
        if lower.contains("blackhole64ch") { return 2 }
        if isBlackHole { return 3 }
        return 4
    }
}

public enum CoreAudioDevices {
    public static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    public static func allDevices() -> [AudioDeviceInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: kAudioObjectUnknown, count: count)
        let status = AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &ids)
        guard status == noErr else { return [] }

        return ids.compactMap { info(for: $0) }
    }

    public static func info(for deviceID: AudioDeviceID) -> AudioDeviceInfo? {
        guard deviceID != kAudioObjectUnknown else { return nil }

        let uid = stringProperty(deviceID, kAudioDevicePropertyDeviceUID) ?? ""
        let name = stringProperty(deviceID, kAudioObjectPropertyName) ?? uid
        let manufacturer = stringProperty(deviceID, kAudioObjectPropertyManufacturer) ?? ""
        let inputChannels = channelCount(deviceID, scope: kAudioObjectPropertyScopeInput)
        let outputChannels = channelCount(deviceID, scope: kAudioObjectPropertyScopeOutput)
        let sampleRate = nominalSampleRate(deviceID) ?? 0
        let alive = uint32Property(deviceID, kAudioDevicePropertyDeviceIsAlive)
        let hidden = uint32Property(deviceID, kAudioDevicePropertyIsHidden)
        if AudioDeviceInfo.isNativeUID(uid), hidden == nil || alive == nil { return nil }
        let transport = uint32Property(deviceID, kAudioDevicePropertyTransportType) ?? 0

        return AudioDeviceInfo(
            id: deviceID,
            uid: uid,
            name: name,
            manufacturer: manufacturer,
            inputChannels: inputChannels,
            outputChannels: outputChannels,
            nominalSampleRate: sampleRate,
            isAlive: (alive ?? 1) != 0,
            transportType: transport,
            isHidden: hidden == 1
        )
    }

    /// Hidden writers are absent from kAudioHardwarePropertyDevices.
    public static func device(withUID uid: String) -> AudioDeviceInfo? {
        guard !uid.isEmpty else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID = uid as CFString
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: &cfUID) { pointer in
            AudioObjectGetPropertyData(systemObject, &address, UInt32(MemoryLayout<CFString>.size), pointer, &size, &deviceID)
        }
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        guard let device = info(for: deviceID), device.uid == uid else { return nil }
        return device
    }

    public static func routingDevices() -> [AudioDeviceInfo] {
        routingSnapshot(visible: allDevices(), lookup: device(withUID:))
    }

    static func routingSnapshot(visible: [AudioDeviceInfo], lookup: (String) -> AudioDeviceInfo?) -> [AudioDeviceInfo] {
        let publicDevices = visible.filter { !$0.isHidden }
        let writers = publicDevices.compactMap { device -> AudioDeviceInfo? in
            guard let uid = device.nativeWriterUID, let writer = lookup(uid),
                  writer.uid == uid, writer.isHidden else { return nil }
            return writer
        }
        return publicDevices + writers
    }

    // Resolve against a single snapshot so discovery and engine validation agree.
    private static func writer(for microphone: AudioDeviceInfo, in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        guard microphone.isAlive, !microphone.isHidden, !microphone.uid.isEmpty else { return nil }
        guard let uid = microphone.nativeWriterUID else {
            return microphone.isVirtualLoopback ? microphone : nil
        }
        guard microphone.hasNativeFormat, microphone.inputChannels == 2, microphone.outputChannels == 0,
              let writer = devices.first(where: { $0.uid == uid }),
              writer.id != microphone.id, writer.hasNativeFormat, writer.isHidden,
              writer.inputChannels == 0, writer.outputChannels == 2 else { return nil }
        return writer
    }

    struct ResolvedOutput {
        let group: AudioRoute
        let microphone: AudioDeviceInfo
        let writer: AudioDeviceInfo
    }

    static func resolveOutputs(_ groups: [AudioRoute], devices: [AudioDeviceInfo]) throws -> [ResolvedOutput] {
        var usedWriters = Set<AudioDeviceID>()
        return try groups.map { group in
            guard let mic = devices.first(where: { $0.uid == group.virtualDeviceUID }),
                  let output = writer(for: mic, in: devices) else {
                throw CoreAudioError.deviceNotFound(uid: group.virtualDeviceUID)
            }
            guard usedWriters.insert(output.id).inserted else {
                throw CoreAudioError.invalidStreamFormat(
                    device: "Virtual outputs", detail: "two groups are assigned the same virtual device"
                )
            }
            return ResolvedOutput(group: group, microphone: mic, writer: output)
        }
    }

    public static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    public static func defaultInputDevice() -> AudioDeviceInfo? {
        guard let id = defaultInputDeviceID() else { return nil }
        return info(for: id)
    }

    public static func physicalInputDevices(from devices: [AudioDeviceInfo]? = nil) -> [AudioDeviceInfo] {
        let source = devices ?? allDevices()
        return source
            .filter { $0.isAlive && $0.isPhysicalInputCandidate }
            .sorted { lhs, rhs in
                if lhs.name.localizedCaseInsensitiveCompare(rhs.name) != .orderedSame {
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
                return lhs.uid < rhs.uid
            }
    }

    /// Public choices for group pickers and readers. The engine opens the
    /// corresponding writer, which may be a separate hidden device.
    public static func virtualOutputDevices(from devices: [AudioDeviceInfo]? = nil) -> [AudioDeviceInfo] {
        let source = devices ?? routingDevices()
        return source
            .filter { writer(for: $0, in: source) != nil }
            .sorted { lhs, rhs in
                if lhs.isNativeEndpoint != rhs.isNativeEndpoint { return lhs.isNativeEndpoint }
                if lhs.blackHoleRank != rhs.blackHoleRank { return lhs.blackHoleRank < rhs.blackHoleRank }
                let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                return lhs.uid < rhs.uid
            }
    }

    /// A pair of unrelated devices cannot satisfy a saved native assignment.
    public static func hasMissingEnabledRoute(_ groups: [RoutingGroup], available: [AudioDeviceInfo]) -> Bool {
        let alive = Set(available.filter(\.isAlive).map(\.uid))
        return groups.contains { group in
            guard group.isEnabled, let uid = group.virtualDeviceUID else { return false }
            return !alive.contains(uid)
        }
    }

    /// Legacy pairing, in priority order:
    /// 1. A virtual device whose name matches the group name, so Loopback
    ///    devices such as "Roblox Mic" and "Discord Mic" are paired naturally.
    /// 2. The classic BlackHole mapping: Roblox -> BlackHole 2ch,
    ///    Discord -> BlackHole 16ch.
    /// 3. Any remaining free virtual device in sorted order.
    public static func assignDefaultVirtualDevices(to groups: inout [RoutingGroup], available: [AudioDeviceInfo]? = nil) {
        // Legacy fallback never assigns a partial native pair.
        let virtual = (available ?? virtualOutputDevices()).filter { !$0.isNativeEndpoint }
        guard !virtual.isEmpty else { return }

        let used = Set(groups.compactMap { $0.virtualDeviceUID }).intersection(virtual.map(\.uid))
        var availableUIDs = virtual.map(\.uid).filter { !used.contains($0) }
        let devicesByUID = Dictionary(uniqueKeysWithValues: virtual.map { ($0.uid, $0) })

        func preferredUID(for group: RoutingGroup) -> String? {
            if group.id == AppSettings.robloxGroupID,
               virtual.contains(where: { $0.uid == "BlackHole2ch_UID" }) {
                return "BlackHole2ch_UID"
            }
            if group.id == AppSettings.discordGroupID,
               virtual.contains(where: { $0.uid == "BlackHole16ch_UID" }) {
                return "BlackHole16ch_UID"
            }
            return nil
        }

        func nameMatchedUID(for group: RoutingGroup) -> String? {
            let groupName = group.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard groupName.count >= 2 else { return nil }
            return availableUIDs.first { uid in
                guard let device = devicesByUID[uid] else { return false }
                let deviceName = device.displayName.lowercased()
                return deviceName.contains(groupName)
            }
        }

        for index in groups.indices where groups[index].virtualDeviceUID == nil {
            if let matched = nameMatchedUID(for: groups[index]) {
                groups[index].virtualDeviceUID = matched
                availableUIDs.removeAll { $0 == matched }
            } else if let preferred = preferredUID(for: groups[index]), availableUIDs.contains(preferred) {
                groups[index].virtualDeviceUID = preferred
                availableUIDs.removeAll { $0 == preferred }
            } else if let next = availableUIDs.first {
                groups[index].virtualDeviceUID = next
                availableUIDs.removeFirst()
            }
        }
    }

    // MARK: - Raw property helpers

    public static func stringProperty(
        _ objectID: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    public static func uint32Property(
        _ objectID: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    public static func nominalSampleRate(_ deviceID: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        guard status == noErr, rate > 0 else { return nil }
        return rate
    }

    public static func channelCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }

        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: max(MemoryLayout<AudioBufferList>.alignment, MemoryLayout<UInt32>.alignment)
        )
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: Int(size))

        var fetched = size
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &fetched, raw) == noErr else {
            return 0
        }

        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

/// Small helper for wrapping OSStatus errors with context.
@discardableResult
public func checkOSStatus(_ status: OSStatus, _ operation: String) throws -> OSStatus {
    if status != noErr {
        throw CoreAudioError.osStatus(operation: operation, status: status)
    }
    return status
}
