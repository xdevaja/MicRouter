import Foundation
import CoreAudio
import CoreGraphics
import Synchronization
@testable import MicRouterCore

var micRouterHardwareSkipCount = 0

func skipHardware(_ test: String, _ reason: String) {
    micRouterHardwareSkipCount += 1
    print("SKIP  \(test): \(reason)")
}

private func sleepSeconds(_ seconds: Double) {
    Thread.sleep(forTimeInterval: seconds)
}

final class SnapshotCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [KeyboardSnapshot] = []

    func append(_ snapshot: KeyboardSnapshot) {
        lock.lock()
        values.append(snapshot)
        lock.unlock()
    }

    var all: [KeyboardSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

final class LoopbackReader {
    let device: AudioDeviceInfo
    let ring: CaptureRingBuffer
    let capture: AudioInputCapture

    init(device: AudioDeviceInfo, capacity: Int = 32_768) throws {
        self.device = device
        self.ring = CaptureRingBuffer(capacity: capacity)
        self.capture = AudioInputCapture(deviceID: device.id, deviceName: device.name, ring: ring)
        _ = try capture.prepare()
        try capture.start()
    }

    func stop() {
        capture.stop()
    }

    func latestWindow(frames: Int) -> (count: Int, peak: Float) {
        let end = ring.writeIndex
        let start = max(0, end - Int64(frames))
        return (Int(end - start), rangePeak(from: start, to: end))
    }

    func rangePeak(from start: Int64, to end: Int64) -> Float {
        guard end > start else { return 0 }
        var peak: Float = 0
        var index = start
        while index < end {
            let magnitude = abs(ring.sample(at: index))
            if magnitude > peak { peak = magnitude }
            index += 1
        }
        return peak
    }

    func rangeSamples(from start: Int64, to end: Int64) -> [Float] {
        guard end > start else { return [] }
        var samples: [Float] = []
        samples.reserveCapacity(Int(end - start))
        var index = start
        while index < end {
            samples.append(ring.sample(at: index))
            index += 1
        }
        return samples
    }
}

/// Writes a synthetic sine wave into the shared capture ring as the single
/// writer, paced in real time like a microphone callback would.
final class SyntheticPusher: @unchecked Sendable {
    let ring: CaptureRingBuffer
    let sampleRate: Double
    let frequency: Double
    private let running = Atomic<UInt8>(0)
    private let paused = Atomic<UInt8>(0)
    private let amplitudeBits = Atomic<UInt32>(Float(0.4).bitPattern)
    private var thread: Thread?
    private let finished = DispatchSemaphore(value: 0)

    init(ring: CaptureRingBuffer, sampleRate: Double, frequency: Double = 440) {
        self.ring = ring
        self.sampleRate = sampleRate
        self.frequency = frequency
    }

    var amplitude: Float {
        get { Float(bitPattern: amplitudeBits.load(ordering: .relaxed)) }
        set { amplitudeBits.store(newValue.bitPattern, ordering: .relaxed) }
    }

    func start() {
        running.store(1, ordering: .releasing)
        let thread = Thread { [self] in
            self.runLoop()
        }
        thread.name = "MicRouterTests.SyntheticMic"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    /// Temporarily stop publishing samples without tearing down the thread.
    /// Used to simulate a microphone that has stopped delivering audio after
    /// an input error until it is explicitly resumed.
    func pause() {
        paused.store(1, ordering: .releasing)
    }

    func resume() {
        paused.store(0, ordering: .releasing)
    }

    func stop() {
        guard running.load(ordering: .acquiring) != 0 else { return }
        running.store(0, ordering: .releasing)
        _ = finished.wait(timeout: .now() + 1.0)
        thread = nil
    }

    private func runLoop() {
        defer { finished.signal() }

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let nanosToTicks: (UInt64) -> UInt64 = { nanos in
            nanos &* UInt64(timebase.denom) / UInt64(timebase.numer)
        }

        let chunk = 256
        let chunkNanos = UInt64((Double(chunk) / sampleRate * 1_000_000_000.0).rounded())
        let chunkTicks = nanosToTicks(chunkNanos)
        let phaseIncrement = 2.0 * Double.pi * frequency / sampleRate
        var phase = 0.0
        var nextDeadline = mach_absolute_time() + chunkTicks
        var samples = [Float](repeating: 0, count: chunk)

        while running.load(ordering: .acquiring) != 0 {
            if paused.load(ordering: .acquiring) == 0 {
                let amplitude = self.amplitude
                for i in 0..<chunk {
                    samples[i] = amplitude * Float(sin(phase))
                    phase += phaseIncrement
                    if phase >= 2.0 * Double.pi { phase -= 2.0 * Double.pi }
                }
                ring.write(samples)
            }

            let now = mach_absolute_time()
            if nextDeadline > now {
                mach_wait_until(nextDeadline)
            } else if now - nextDeadline > nanosToTicks(20_000_000) {
                nextDeadline = now
            }
            nextDeadline &+= chunkTicks
        }
    }
}

private func cleanSnapshot() -> KeyboardSnapshot {
    KeyboardSnapshot(modifiers: [], heldKeyCodes: [], isCertain: true, isAvailable: true)
}

private func modifierSnapshot(_ modifiers: ModifierSet) -> KeyboardSnapshot {
    KeyboardSnapshot(modifiers: modifiers, heldKeyCodes: [], isCertain: true, isAvailable: true)
}

private func postFlags(keyCode: CGKeyCode, flags: UInt64) {
    guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: keyCode, keyDown: true) else { return }
    event.flags = CGEventFlags(rawValue: flags)
    event.post(tap: .cghidEventTap)
}

private func runKeyboardHardwareTest() {
    let testName = "HardwareTests.globalEventTapDistinguishesLeftAndRightOption"
    guard CGPreflightListenEventAccess() else {
        skipHardware(testName, "Input Monitoring permission is not granted to the test process")
        return
    }

    let monitor = KeyboardMonitor()
    let collector = SnapshotCollector()
    monitor.setSnapshotHandler { snapshot in collector.append(snapshot) }
    expect(monitor.start(), "event tap should start when Input Monitoring is granted")
    defer { monitor.stop() }

    sleepSeconds(0.15)
    let initial = monitor.currentSnapshot
    expect(initial.isAvailable, "initial snapshot should be available")
    expect(initial.isCertain || !initial.modifiers.isEmpty, "initial snapshot should be seeded from hardware flags")

    // Ensure a clean starting point even if a synthetic modifier was left over.
    postFlags(keyCode: 61, flags: 0)
    sleepSeconds(0.08)
    postFlags(keyCode: 58, flags: CGEventFlags.maskAlternate.rawValue | ModifierSet.leftOption.rawValue)
    sleepSeconds(0.08)
    let onlyLeft = monitor.currentSnapshot
    expect(onlyLeft.modifiers == .leftOption, "left Option down should report only leftOption, got \(onlyLeft.modifiers)")
    expect(onlyLeft.isCertain)

    postFlags(keyCode: 61, flags: CGEventFlags.maskAlternate.rawValue | ModifierSet.leftOption.rawValue | ModifierSet.rightOption.rawValue)
    sleepSeconds(0.08)
    let both = monitor.currentSnapshot
    expect(both.modifiers == [.leftOption, .rightOption], "both Options should report both side bits, got \(both.modifiers)")
    expect(both.isCertain)

    // Releasing left Option while right Option remains held.
    postFlags(keyCode: 58, flags: CGEventFlags.maskAlternate.rawValue | ModifierSet.rightOption.rawValue)
    sleepSeconds(0.08)
    let onlyRight = monitor.currentSnapshot
    expect(onlyRight.modifiers == .rightOption, "right Option with left released should report only rightOption, got \(onlyRight.modifiers)")
    expect(onlyRight.isCertain)

    postFlags(keyCode: 61, flags: 0)
    sleepSeconds(0.08)
    let released = monitor.currentSnapshot
    expect(released.modifiers.isEmpty, "both Options released should clear modifiers")
    expect(released.isCertain, "clean state after release should be trusted")

    let observed = collector.all
    expect(observed.contains { $0.modifiers == .leftOption && $0.isCertain })
    expect(observed.contains { $0.modifiers == [.leftOption, .rightOption] && $0.isCertain })
    expect(observed.contains { $0.modifiers == .rightOption && $0.isCertain })
    expect(observed.last?.modifiers.isEmpty == true)

    // Unknown/reset state must never match a shortcut.
    let resolver = ShortcutResolver(bindings: [
        .init(groupID: AppSettings.robloxGroupID, shortcut: .leftOption),
        .init(groupID: AppSettings.discordGroupID, shortcut: .rightOption)
    ])
    expect(resolver.resolve(onlyLeft) == AppSettings.robloxGroupID)
    expect(resolver.resolve(onlyRight) == AppSettings.discordGroupID)
    expect(resolver.resolve(both) == nil)
    expect(resolver.resolve(released) == nil)
}

private func runInputCaptureSmokeTest() {
    let testName = "HardwareTests.physicalMicrophoneCapture"
    let devices = CoreAudioDevices.allDevices()
    guard let input = CoreAudioDevices.defaultInputDevice().flatMap({ $0.isPhysicalInputCandidate ? $0 : nil })
        ?? CoreAudioDevices.physicalInputDevices(from: devices).first else {
        skipHardware(testName, "no physical microphone found")
        return
    }

    let ring = CaptureRingBuffer(capacity: 8192)
    let capture = AudioInputCapture(deviceID: input.id, deviceName: input.displayName, ring: ring)
    defer { capture.stop() }

    do {
        let rate = try capture.prepare()
        expect(rate >= 8000, "capture sample rate should be valid, got \(rate)")
        expect(capture.hardwareChannels > 0)
        try capture.start()
    } catch {
        expect(false, "failed to start physical microphone capture: \(error)")
        return
    }

    sleepSeconds(0.45)
    expect(capture.isRunning)
    expect(ring.inputHealthy, "input ring should become healthy after successful callbacks")
    expect(ring.framesWritten > 0, "input capture should deliver frames")
    expect(ring.inputErrorCount == 0, "input capture should not report errors")
    expect(ring.inputPeak >= 0 && ring.inputPeak <= 1)

    capture.stop()
    expect(!ring.inputHealthy, "stopping capture must mark the ring unhealthy immediately")
    expect(!capture.isRunning)
}

private func runOutputSmokeTest() {
    let testName = "HardwareTests.outputUnitConfigWithSilence"
    let devices = CoreAudioDevices.allDevices()
    guard let output = devices.first(where: { $0.isAlive && $0.outputChannels > 0 && !$0.isVirtualLoopback }) else {
        skipHardware(testName, "no physical output device found for a silent AUHAL smoke test")
        return
    }

    let engine = AudioEngine()
    let unit = VirtualOutputUnit(deviceID: output.id, deviceName: output.displayName)
    defer {
        unit.stop()
        engine.stop()
    }

    do {
        let channels = max(1, min(2, output.outputChannels))
        let format = makeFloat32ASBD(sampleRate: 48_000, channels: channels, interleaved: false)
        try unit.configure(format: format, engine: engine, groupID: UUID())
        try unit.start()
    } catch {
        expect(false, "failed to start silent output unit on \(output.displayName): \(error)")
        return
    }

    // With no active route the callback writes exact digital silence, so this
    // is safe even when the physical output is audible.
    sleepSeconds(0.4)
    expect(unit.isRunning)
    expect(unit.renderPeak == 0, "inactive output unit must render exact zeros, got \(unit.renderPeak)")
}

private func runMissingDeviceFailsClosedTest() {
    let testName = "HardwareTests.missingDevicesFailStart"
    let devices = CoreAudioDevices.allDevices()
    guard let input = CoreAudioDevices.physicalInputDevices(from: devices).first else {
        skipHardware(testName, "no physical microphone found")
        return
    }

    let engine = AudioEngine()
    defer { engine.stop() }

    let missingVirtual = AudioRoute(id: UUID(), name: "Missing", virtualDeviceUID: "MicRouter.NoSuchVirtualDevice")
    do {
        try engine.start(inputUID: input.uid, groups: [missingVirtual], enabled: true)
        expect(false, "start must fail when the configured virtual device is absent")
    } catch {
        expect(error is CoreAudioError, "expected CoreAudioError, got \(error)")
    }
    let status = engine.status()
    expect(status.phase != .running, "engine must not be running after a failed start")
    expect(status.routes.isEmpty, "failed start must not leave partial routes")
    expect(status.activeGroupID == nil, "failed start must not mark a group active")

    // Missing physical input is also a clean failure.
    let existingVirtual = CoreAudioDevices.virtualOutputDevices().first
    let group = AudioRoute(
        id: UUID(),
        name: "Any",
        virtualDeviceUID: existingVirtual?.uid ?? "MicRouter.NoSuchVirtualDevice"
    )
    do {
        try engine.start(inputUID: "MicRouter.NoSuchInput", groups: [group], enabled: true)
        expect(false, "start must fail when the configured input is absent")
    } catch {
        expect(error is CoreAudioError, "expected CoreAudioError for missing input, got \(error)")
    }
    expect(engine.status().phase != .running)
}

private func checkWindow(
    _ reader: LoopbackReader,
    _ label: String,
    expectedAmplitude: Float?
) {
    let window = reader.latestWindow(frames: 2_400)
    expect(window.count >= 2_400, "\(label): loopback reader produced only \(window.count) frames")
    print("  \(label) peak=\(window.peak) frames=\(reader.ring.writeIndex)")
    expect(reader.ring.inputHealthy, "\(label): unhealthy input")
    if let expectedAmplitude {
        let low = expectedAmplitude * 0.45
        let high = expectedAmplitude * 1.25
        expect(
            window.peak > low && window.peak < high,
            "\(label): expected signal peak near \(expectedAmplitude), got \(window.peak)"
        )
    } else {
        expect(window.peak == 0, "\(label): expected exact silence, got peak \(window.peak)")
    }
}

private func runVirtualLoopbackEndToEndTest() {
    let testName = "HardwareTests.twoIndependentVirtualMicrophonesFourStates"

    let devices = CoreAudioDevices.routingDevices()
    let virtualDevices = CoreAudioDevices.virtualOutputDevices(from: devices)
    guard virtualDevices.count >= 2 else {
        skipHardware(
            testName,
            "needs two separately selectable virtual loopback devices; found \(virtualDevices.count). Check that two complete virtual microphone routes are available."
        )
        return
    }
    guard let input = CoreAudioDevices.defaultInputDevice().flatMap({ $0.isPhysicalInputCandidate ? $0 : nil })
        ?? CoreAudioDevices.physicalInputDevices(from: devices).first else {
        skipHardware(testName, "no physical microphone found")
        return
    }

    runRoutingChecks(virtualDevices[0], virtualDevices[1], input: input)
}

func runNativeLiveTest() throws {
    let mics = try nativeMicrophones()
    print("Synthetic 48 kHz source → \(mics[0].uid) and \(mics[1].uid)")
    runRoutingChecks(mics[0], mics[1], input: nil)
}

private func runRoutingChecks(_ outA: AudioDeviceInfo, _ outB: AudioDeviceInfo, input: AudioDeviceInfo?) {
    let engine = AudioEngine()
    defer { engine.stop() }

    let groupA = AudioRoute(id: UUID(), name: "RoutingGroup A", virtualDeviceUID: outA.uid)
    let groupB = AudioRoute(id: UUID(), name: "RoutingGroup B", virtualDeviceUID: outB.uid)
    let bindings: [ShortcutResolver.Binding] = [
        .init(groupID: groupA.id, shortcut: .leftOption),
        .init(groupID: groupB.id, shortcut: .rightOption)
    ]

    do {
        try engine.start(inputUID: input?.uid, groups: [groupA, groupB], enabled: true, captureEnabled: input != nil)
    } catch {
        expect(false, "engine.start failed on real loopback devices (\(outA.displayName), \(outB.displayName)): \(error)")
        return
    }

    // Replace the physical microphone with a deterministic synthetic source.
    if input != nil { engine.suspendInputCaptureForTests() }

    let sampleRate = 48_000.0
    let pusher = SyntheticPusher(ring: engine.ring, sampleRate: sampleRate)
    pusher.amplitude = 0.8
    pusher.start()
    defer { pusher.stop() }

    let readers: [LoopbackReader]
    do {
        readers = [try LoopbackReader(device: outA), try LoopbackReader(device: outB)]
    } catch {
        expect(false, "failed to open loopback readers for virtual devices: \(error)")
        return
    }
    defer { readers.forEach { $0.stop() } }
    let readerA = readers[0]
    let readerB = readers[1]

    sleepSeconds(0.30)
    expect(readerA.ring.writeIndex > 0, "virtual input A should produce frames")
    expect(readerB.ring.writeIndex > 0, "virtual input B should produce frames")
    expect(readerA.ring.inputHealthy, "virtual input A should be healthy")
    expect(readerB.ring.inputHealthy, "virtual input B should be healthy")

    // Start from a known clean keyboard state and open the engine gate.
    if input == nil { engine.enableSyntheticInputForTests() } else { engine.clearFailClosed() }
    engine.updateKeyboard(cleanSnapshot(), bindings: bindings)

    // --- Neither key: both virtual microphones carry exact silence. ---
    pusher.amplitude = 0.4
    sleepSeconds(0.25)
    checkWindow(readerA, "A / neither", expectedAmplitude: nil)
    checkWindow(readerB, "B / neither", expectedAmplitude: nil)

    // --- Left Option only: A carries microphone audio, B is silent. ---
    let activationStart = readerA.ring.writeIndex
    engine.updateKeyboard(modifierSnapshot(.leftOption), bindings: bindings)
    sleepSeconds(0.25)
    let attack = readerA.rangeSamples(from: activationStart, to: readerA.ring.writeIndex)
    if let first = attack.firstIndex(where: { abs($0) > 0.01 }) {
        print("  activation to signal (reader timeline): \(1000 * Double(first) / readerA.capture.sampleRate) ms")
    }
    expect(engine.activeGroupIDSnapshot() == groupA.id)
    checkWindow(readerA, "A / left Option", expectedAmplitude: 0.4)
    checkWindow(readerB, "B / left Option", expectedAmplitude: nil)

    // Measure residual samples already queued on the input timeline.
    let releaseStart = readerA.ring.writeIndex
    engine.updateKeyboard(cleanSnapshot(), bindings: bindings)
    sleepSeconds(0.12)
    let tail = readerA.rangeSamples(from: releaseStart, to: readerA.ring.writeIndex)
    let tailFrames = (tail.lastIndex(where: { $0 != 0 }) ?? -1) + 1
    print("  release to silence (reader timeline): \(1000 * Double(tailFrames) / readerA.capture.sampleRate) ms")
    expect(tail.count >= 2400, "reader stopped during release")
    expect(engine.activeGroupIDSnapshot() == nil)
    checkWindow(readerA, "A / after release", expectedAmplitude: nil)
    checkWindow(readerB, "B / after release", expectedAmplitude: nil)

    // --- Right Option only: B carries microphone audio, A is silent. ---
    engine.updateKeyboard(modifierSnapshot(.rightOption), bindings: bindings)
    sleepSeconds(0.25)
    expect(engine.activeGroupIDSnapshot() == groupB.id)
    checkWindow(readerA, "A / right Option", expectedAmplitude: nil)
    checkWindow(readerB, "B / right Option", expectedAmplitude: 0.4)

    // --- Both keys: both outputs silent. ---
    engine.updateKeyboard(modifierSnapshot([.leftOption, .rightOption]), bindings: bindings)
    sleepSeconds(0.18)
    expect(engine.activeGroupIDSnapshot() == nil)
    checkWindow(readerA, "A / both keys", expectedAmplitude: nil)
    checkWindow(readerB, "B / both keys", expectedAmplitude: nil)

    // --- Neither key again: both outputs silent. ---
    engine.updateKeyboard(cleanSnapshot(), bindings: bindings)
    sleepSeconds(0.18)
    checkWindow(readerA, "A / neither again", expectedAmplitude: nil)
    checkWindow(readerB, "B / neither again", expectedAmplitude: nil)

    // --- No stale pre-activation speech leaks into the first active transmission. ---
    pusher.amplitude = 0.8 // loud "stale" audio while A is inactive
    sleepSeconds(0.30)
    let staleWindowStartA = readerA.ring.writeIndex
    pusher.amplitude = 0.2 // fresh, quieter audio for the new transmission
    engine.updateKeyboard(modifierSnapshot(.leftOption), bindings: bindings)
    sleepSeconds(0.28)
    let staleWindowEndA = readerA.ring.writeIndex
    let activationPeak = readerA.rangePeak(from: staleWindowStartA, to: staleWindowEndA)
    expect(
        activationPeak <= 0.25,
        "A leaked stale pre-activation audio (peak \(activationPeak) > 0.25); stale amplitude was 0.8, fresh is 0.2"
    )
    expect(activationPeak >= 0.10, "A did not carry fresh audio after activation (peak \(activationPeak))")
    checkWindow(readerB, "B / while A re-activates", expectedAmplitude: nil)

    // --- Input error while active fails closed immediately. ---
    // Pause the synthetic writer so the failed input stays unhealthy rather
    // than being marked healthy again by the writer's next 5 ms callback.
    pusher.pause()
    engine.ring.reportInputError()
    sleepSeconds(0.14)
    checkWindow(readerA, "A / input error", expectedAmplitude: nil)
    checkWindow(readerB, "B / input error", expectedAmplitude: nil)

    // Synthetic writer becomes healthy again on its next write. Because the
    // keyboard shortcut is still held, routing recovers with fresh audio.
    pusher.resume()
    sleepSeconds(0.30)
    checkWindow(readerA, "A / recovered after input error", expectedAmplitude: 0.2)
    checkWindow(readerB, "B / recovered after input error", expectedAmplitude: nil)

    // --- Rapid switching, release, and both-key transitions. ---
    for cycle in 0..<12 {
        let modifier: ModifierSet = (cycle % 2 == 0) ? .leftOption : .rightOption
        engine.updateKeyboard(modifierSnapshot(modifier), bindings: bindings)
        sleepSeconds(0.025)
        if cycle % 3 == 0 {
            engine.updateKeyboard(modifierSnapshot([.leftOption, .rightOption]), bindings: bindings)
            sleepSeconds(0.015)
        }
        engine.updateKeyboard(cleanSnapshot(), bindings: bindings)
        sleepSeconds(0.018)
    }
    engine.updateKeyboard(modifierSnapshot(.rightOption), bindings: bindings)
    sleepSeconds(0.30)
    checkWindow(readerA, "A / after rapid switching", expectedAmplitude: nil)
    checkWindow(readerB, "B / after rapid switching", expectedAmplitude: 0.2)

    // --- Explicit routing disable silences both streams; enable resumes. ---
    engine.setRoutingEnabled(false)
    sleepSeconds(0.16)
    checkWindow(readerA, "A / routing disabled", expectedAmplitude: nil)
    checkWindow(readerB, "B / routing disabled", expectedAmplitude: nil)

    engine.setRoutingEnabled(true)
    if input == nil { engine.enableSyntheticInputForTests() } else { engine.clearFailClosed() }
    engine.updateKeyboard(modifierSnapshot(.rightOption), bindings: bindings)
    sleepSeconds(0.30)
    checkWindow(readerA, "A / routing re-enabled", expectedAmplitude: nil)
    checkWindow(readerB, "B / routing re-enabled", expectedAmplitude: 0.2)

    // --- Uncertain keyboard state fails closed even with a held shortcut. ---
    engine.updateKeyboard(
        KeyboardSnapshot(modifiers: .rightOption, heldKeyCodes: [], isCertain: false, isAvailable: true),
        bindings: bindings
    )
    sleepSeconds(0.16)
    checkWindow(readerA, "A / keyboard uncertain", expectedAmplitude: nil)
    checkWindow(readerB, "B / keyboard uncertain", expectedAmplitude: nil)

    // --- Stopping the engine leaves both virtual streams silent. ---
    engine.stop()
    sleepSeconds(0.20)
    checkWindow(readerA, "A / engine stopped", expectedAmplitude: nil)
    checkWindow(readerB, "B / engine stopped", expectedAmplitude: nil)
}

func makeHardwareTests() -> [TestCase] {
    [
        TestCase(name: "HardwareTests.globalEventTapDistinguishesLeftAndRightOption", run: runKeyboardHardwareTest),
        TestCase(name: "HardwareTests.physicalMicrophoneCapture", run: runInputCaptureSmokeTest),
        TestCase(name: "HardwareTests.outputUnitConfigWithSilence", run: runOutputSmokeTest),
        TestCase(name: "HardwareTests.missingDevicesFailStart", run: runMissingDeviceFailsClosedTest),
        TestCase(name: "HardwareTests.twoIndependentVirtualMicrophonesFourStates", run: runVirtualLoopbackEndToEndTest)
    ]
}
