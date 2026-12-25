import Foundation
import CoreAudio
@testable import MicRouterCore

private let nativeUIDs = ["com.microuter.microphone.1", "com.microuter.microphone.2"]

func nativeMicrophones() throws -> [AudioDeviceInfo] {
    let available = CoreAudioDevices.virtualOutputDevices()
    return try nativeUIDs.map { uid in
        guard let mic = available.first(where: { $0.uid == uid }) else {
            throw CoreAudioError.deviceNotFound(uid: uid)
        }
        return mic
    }
}

/// A separate producer can exit abruptly without terminating the two consumers.
func runNativeProducer() throws {
    let mics = try nativeMicrophones()
    let groups = mics.map { AudioRoute(id: UUID(), name: $0.displayName, virtualDeviceUID: $0.uid) }
    let engine = AudioEngine()
    try engine.start(inputUID: nil, groups: groups, enabled: true, captureEnabled: false)
    defer { engine.stop() }
    let source = SyntheticPusher(ring: engine.ring, sampleRate: 48_000)
    source.start()
    defer { source.stop() }
    Thread.sleep(forTimeInterval: 0.15)
    engine.enableSyntheticInputForTests()
    engine.updateKeyboard(KeyboardSnapshot(modifiers: .leftOption, heldKeyCodes: [], isCertain: true, isAvailable: true),
                          bindings: [.init(groupID: groups[0].id, shortcut: .leftOption)])
    // Time out even if the test process disappears.
    Thread.sleep(forTimeInterval: 30)
}

func runNativeWriterLossTest() throws {
    let devices = try nativeMicrophones()
    let readers = try devices.map { try LoopbackReader(device: $0) }
    defer { readers.forEach { $0.stop() } }
    let secondReader = try LoopbackReader(device: devices[0])
    defer { secondReader.stop() }
    let child = Process()
    child.executableURL = Bundle.main.executableURL
    child.arguments = ["--native-tone-child"]
    try child.run()
    defer { if child.isRunning { child.terminate() } }
    let deadline = ProcessInfo.processInfo.systemUptime + 4
    while child.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
        if readers[0].latestWindow(frames: 2048).peak > 0.1 { break }
        Thread.sleep(forTimeInterval: 0.02)
    }
    Thread.sleep(forTimeInterval: 0.35)
    let consumers = readers + [secondReader]
    for (i, reader) in consumers.enumerated() {
        let window = reader.latestWindow(frames: 9600)
        expect(window.count == 9600 && reader.ring.inputHealthy)
        expect(i == 1 ? window.peak == 0 : window.peak > 0.25, "consumer \(i) before producer exit: \(window.peak)")
    }
    guard child.isRunning else {
        expect(false, "Synthetic producer exited early")
        return
    }
    // The child owns both writers. Probe from another process without sending
    // another tone, then recheck that the original producer still owns A.
    let contender = AudioEngine()
    let routes = devices.map { AudioRoute(id: UUID(), name: $0.displayName, virtualDeviceUID: $0.uid) }
    let writers = try nativeUIDs.map { uid -> AudioDeviceInfo in
        guard let writer = CoreAudioDevices.device(withUID: uid + ".writer"), writer.isHidden else {
            throw CoreAudioError.deviceNotFound(uid: uid + ".writer")
        }
        return writer
    }
    for writer in writers {
        expectEqual(CoreAudioDevices.uint32Property(writer.id, kAudioDevicePropertyHogMode),
                    UInt32(child.processIdentifier))
        // This unit deliberately bypasses MicRouter's reservation logic, like a
        // different audio application. It can only render zeros.
        let raw = VirtualOutputUnit(deviceID: writer.id, deviceName: writer.name)
        defer { raw.stop() }
        do {
            try raw.configure(format: makeFloat32ASBD(sampleRate: 48_000, channels: 2, interleaved: false),
                              engine: contender, groupID: UUID())
            try raw.start()
            expect(false, "Core Audio allowed a competing raw unit on \(writer.name)")
        } catch {
            print("  competing AUHAL client refused on \(writer.name): \(error.localizedDescription)")
        }
    }
    do {
        try contender.start(inputUID: nil, groups: routes, enabled: true, captureEnabled: false)
        expect(false, "A second process was able to open active writers")
        contender.stop()
    } catch CoreAudioError.writerUnavailable {
        expect(contender.status().isGloballySuppressed)
    }
    Thread.sleep(forTimeInterval: 0.12)
    expect(readers[0].latestWindow(frames: 2400).peak > 0.25, "contention disrupted the original producer")
    let starts = consumers.map { $0.ring.writeIndex }
    // Only the child launched above. Do not call the engine's normal stop path.
    guard child.isRunning, kill(child.processIdentifier, SIGKILL) == 0 else {
        expect(false, "Could not stop the synthetic child")
        return
    }
    child.waitUntilExit()
    expect(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGKILL)
    Thread.sleep(forTimeInterval: 0.30)
    for writer in writers {
        expectEqual(CoreAudioDevices.uint32Property(writer.id, kAudioDevicePropertyHogMode), UInt32.max)
    }
    for (i, reader) in consumers.enumerated() {
        let samples = reader.rangeSamples(from: starts[i], to: reader.ring.writeIndex)
        let tail = (samples.lastIndex { $0 != 0 } ?? -1) + 1
        print("  consumer \(i) after writer loss: \(samples.count) frames, tail \(Double(tail) / 48) ms")
        expect(samples.count >= 9600 && reader.ring.inputHealthy, "stalled consumer")
        expect(samples.suffix(9600).allSatisfy { $0 == 0 }, "residual tone after producer exit")
        if i == 1 { expect(tail == 0, "inactive route received a signal") }
    }

    // A different client got there first on B. The failed start must release A.
    let existing = VirtualOutputUnit(deviceID: writers[1].id, deviceName: writers[1].name)
    defer { existing.stop() }
    try existing.configure(format: makeFloat32ASBD(sampleRate: 48_000, channels: 2, interleaved: false),
                           engine: contender, groupID: UUID())
    try existing.start()
    Thread.sleep(forTimeInterval: 0.15)
    do {
        try contender.start(inputUID: nil, groups: routes, enabled: true, captureEnabled: false)
        expect(false, "An already running writer should prevent startup")
        contender.stop()
    } catch CoreAudioError.writerUnavailable(let name) {
        expectEqual(name, devices[1].displayName)
        expect(contender.status().routes.isEmpty)
        expectEqual(CoreAudioDevices.uint32Property(writers[0].id, kAudioDevicePropertyHogMode), UInt32.max)
    }
}

/// Measure the HAL buffer quantum separately from the driver's published latency.
/// Only touch MicRouter endpoints, with no other client running.
func runNativeBufferTest(_ frames: UInt32) throws {
    let mics = try nativeMicrophones()
    let writers = try CoreAudioDevices.resolveOutputs(mics.map {
        AudioRoute(id: UUID(), name: $0.name, virtualDeviceUID: $0.uid)
    }, devices: CoreAudioDevices.routingDevices()).map(\.writer)
    let endpoints = mics + writers
    func size(_ d: AudioDeviceInfo) -> UInt32? {
        CoreAudioDevices.uint32Property(d.id, kAudioDevicePropertyBufferFrameSize)
    }
    func setSize(_ d: AudioDeviceInfo, _ frames: UInt32) throws {
        guard CoreAudioDevices.device(withUID: d.uid)?.id == d.id else {
            throw CoreAudioError.deviceNotFound(uid: d.uid)
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var value = frames
        try checkOSStatus(AudioObjectSetPropertyData(d.id, &address, 0, nil, 4, &value), "Set virtual buffer size")
    }
    let original = endpoints.compactMap(size)
    guard original.count == 4, endpoints.allSatisfy({
        CoreAudioDevices.uint32Property($0.id, kAudioDevicePropertyDeviceIsRunningSomewhere) == 0
    }) else {
        expect(false, "Close all clients of both native devices before the sweep")
        return
    }
    defer {
        for (device, frames) in zip(endpoints, original) {
            do { try setSize(device, frames) } catch { expect(false, "Restore failed: \(error)") }
        }
        Thread.sleep(forTimeInterval: 0.25)
        expectEqual(endpoints.compactMap(size), original)
        print("  restored buffer sizes: \(endpoints.compactMap(size))")
    }
    for device in endpoints { try setSize(device, frames) }
    Thread.sleep(forTimeInterval: 0.25)
    try measureTone(mics) {
        let sizes = endpoints.compactMap(size)
        guard sizes.count == 4 else { expect(false, "Could not read back all four sizes"); return false }
        guard sizes == Array(repeating: frames, count: 4) else {
            skipHardware("NativeLive.buffer.\(frames)", "requested \(frames), HAL applied \(sizes)")
            return false
        }
        print("  confirmed buffer sizes: \(sizes)")
        return true
    }
}

func runNativeSteadyTest() throws {
    try measureTone(nativeMicrophones()) { true }
}

private func measureTone(_ mics: [AudioDeviceInfo], checkSize: () -> Bool) throws {
    let readers = try mics.map { try LoopbackReader(device: $0, capacity: 131072) }
    defer { readers.forEach { $0.stop() } }
    let groups = mics.map { AudioRoute(id: UUID(), name: $0.name, virtualDeviceUID: $0.uid) }
    let engine = AudioEngine()
    try engine.start(inputUID: nil, groups: groups, enabled: true, captureEnabled: false)
    defer { engine.stop() }
    let source = SyntheticPusher(ring: engine.ring, sampleRate: 48_000)
    source.start()
    defer { source.stop() }
    Thread.sleep(forTimeInterval: 0.2)
    guard checkSize() else { return }
    engine.enableSyntheticInputForTests()
    let bindings: [ShortcutResolver.Binding] = [
        .init(groupID: groups[0].id, shortcut: .leftOption),
        .init(groupID: groups[1].id, shortcut: .rightOption)
    ]
    for i in 0...1 {
        let active = readers[i], inactive = readers[1 - i]
        let start = active.ring.writeIndex
        let otherStart = inactive.ring.writeIndex
        engine.updateKeyboard(KeyboardSnapshot(modifiers: i == 0 ? .leftOption : .rightOption,
                                               heldKeyCodes: [], isCertain: true, isAvailable: true), bindings: bindings)
        Thread.sleep(forTimeInterval: 1.2)
        let release = active.ring.writeIndex
        engine.updateKeyboard(KeyboardSnapshot(modifiers: [], heldKeyCodes: [], isCertain: true, isAvailable: true))
        Thread.sleep(forTimeInterval: 0.2)
        let samples = active.rangeSamples(from: start, to: release)
        let after = active.rangeSamples(from: release, to: active.ring.writeIndex)
        let quiet = inactive.rangeSamples(from: otherStart, to: inactive.ring.writeIndex)
        expect(samples.count >= 48000 && after.count >= 4800 && quiet.count >= 57600)
        expect(quiet.allSatisfy { $0 == 0 }, "cross-route signal on inactive microphone")
        expect(after.suffix(4800).allSatisfy { $0 == 0 })
        guard let onset = samples.firstIndex(where: { abs($0) > 0.01 }) else {
            expect(false, "No tone received")
            continue
        }
        let tail = (after.lastIndex { $0 != 0 } ?? -1) + 1
        let steady = samples.dropFirst(9600)
        var longestGap = 0, gap = 0
        for sample in steady {
            gap = sample == 0 ? gap + 1 : 0
            longestGap = max(longestGap, gap)
        }
        print("  \(mics[i].name) onset \(Double(onset)/48) ms, release \(Double(tail)/48) ms, longest zero run \(longestGap) frames, underruns \(engine.status().routes[i].underruns)")
        expect(longestGap < 48, "sustained tone dropout on \(mics[i].name)")
        expectEqual(engine.status().routes[i].underruns, 0, "synthetic source underrun on \(mics[i].name)")
    }
}

func runNativeRebuildTest() throws {
    let devices = try nativeMicrophones()
    let routes = devices.map { AudioRoute(id: UUID(), name: $0.displayName, virtualDeviceUID: $0.uid) }
    let engine = AudioEngine()
    defer { engine.stop() }
    let readers = try devices.map { try LoopbackReader(device: $0) }
    defer { readers.forEach { $0.stop() } }
    for _ in 0..<4 {
        try engine.start(inputUID: nil, groups: routes, enabled: true, captureEnabled: false)
        let starts = readers.map { $0.ring.writeIndex }
        Thread.sleep(forTimeInterval: 0.15)
        expect(engine.status().isGloballySuppressed)
        for (i, reader) in readers.enumerated() {
            let end = reader.ring.writeIndex
            expect(end - starts[i] >= 2400)
            expect(reader.rangePeak(from: starts[i], to: end) == 0)
        }
    }
    engine.stop()
    for uid in nativeUIDs {
        guard let writer = CoreAudioDevices.device(withUID: uid + ".writer") else {
            throw CoreAudioError.deviceNotFound(uid: uid)
        }
        expectEqual(CoreAudioDevices.uint32Property(writer.id, kAudioDevicePropertyHogMode), UInt32.max)
    }
}

/// Native receivers only. No physical microphone or synthesized keyboard events.
func runNativePushToMuteTest() throws {
    let devices = try nativeMicrophones()
    let routes = devices.map { AudioRoute(id: UUID(), name: $0.name, virtualDeviceUID: $0.uid) }
    let readers = try (devices + devices).map { try LoopbackReader(device: $0) }
    defer { readers.forEach { $0.stop() } }
    let engine = AudioEngine(resolver: ShortcutResolver(bindings: [
        .init(groupID: routes[0].id, shortcut: .leftOption),
        .init(groupID: routes[1].id, shortcut: .rightOption)
    ]))
    engine.selectPushToMute(true)
    try engine.start(inputUID: nil, groups: routes, enabled: false, captureEnabled: false)
    defer { engine.stop() }
    let source = SyntheticPusher(ring: engine.ring, sampleRate: 48_000)
    source.amplitude = 0.4
    source.start()
    defer { source.stop() }
    func keys(_ flags: ModifierSet) {
        engine.updateKeyboard(KeyboardSnapshot(modifiers: flags, isCertain: true, isAvailable: true))
    }
    func verify(_ label: String, _ live: [Bool]) {
        let starts = readers.map { $0.ring.writeIndex }
        Thread.sleep(forTimeInterval: 0.32)
        for (i, reader) in readers.enumerated() {
            let window = reader.latestWindow(frames: 4800)
            expect(reader.ring.inputHealthy && reader.ring.writeIndex - starts[i] >= 9600 && window.count == 4800)
            expect(live[i % 2] ? window.peak > 0.25 : window.peak == 0,
                   "\(label) receiver \(i) peak \(window.peak)")
        }
    }
    keys([])
    verify("startup", [false, false])
    engine.enableSyntheticInputForTests()
    expect(engine.armPushToMute())
    verify("open", [true, true])
    keys(.leftOption)
    verify("left", [false, true])
    keys(.rightOption)
    verify("right", [true, false])
    keys([.leftOption, .rightOption])
    verify("both", [false, false])
    keys([])
    verify("released", [true, true])
    let starts = readers.map { $0.ring.writeIndex }
    engine.muteAll()
    verify("Mute All", [false, false])
    for (index, reader) in readers.enumerated() {
        let samples = reader.rangeSamples(from: starts[index], to: reader.ring.writeIndex)
        let tail = (samples.lastIndex(where: { $0 != 0 }) ?? -1) + 1
        print("  Mute All receiver \(index) queued audio: \(Double(tail) / 48) ms")
    }
    expect(engine.armPushToMute())
    verify("confirmed", [true, true])
    engine.updateKeyboard(.unavailable)
    keys([])
    verify("lost keyboard then clean", [false, false])
    expect(engine.armPushToMute())
    verify("confirmed again", [true, true])
    engine.setSuspended(true)
    engine.setSuspended(false)
    engine.enableSyntheticInputForTests()
    keys([])
    verify("resumed without confirmation", [false, false])
}
