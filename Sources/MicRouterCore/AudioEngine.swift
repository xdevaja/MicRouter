import Foundation
import CoreAudio
import AudioToolbox
import Synchronization
import Darwin

public enum RoutingPhase: Equatable, Sendable {
    case stopped
    case starting
    case running
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// Snapshot of routing state for the menu bar UI. Computed on demand by the
/// view model; never allocated on a real-time audio thread.
public struct RoutingStatus: Equatable, Sendable {
    public var phase: RoutingPhase
    public var inputName: String?
    public var inputUID: String?
    public var inputHealthy: Bool
    public var inputPeak: Float
    public var activeGroupID: UUID?
    public var isGloballySuppressed: Bool
    public var routes: [RouteStatus]
    public var lastError: String?

    public init(
        phase: RoutingPhase = .stopped,
        inputName: String? = nil,
        inputUID: String? = nil,
        inputHealthy: Bool = false,
        inputPeak: Float = 0,
        activeGroupID: UUID? = nil,
        isGloballySuppressed: Bool = false,
        routes: [RouteStatus] = [],
        lastError: String? = nil
    ) {
        self.phase = phase
        self.inputName = inputName
        self.inputUID = inputUID
        self.inputHealthy = inputHealthy
        self.inputPeak = inputPeak
        self.activeGroupID = activeGroupID
        self.isGloballySuppressed = isGloballySuppressed
        self.routes = routes
        self.lastError = lastError
    }
}

public struct RouteStatus: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var outputDeviceName: String
    public var outputHealthy: Bool
    public var renderPeak: Float
    public var underruns: UInt64
    public var overflows: UInt64
    public var isTransmitting: Bool
}

/// Coordinates one physical capture and N virtual output units. All callbacks
/// share the preallocated ring and a lock-free publication of the active
/// route mask. Every fail-closed condition (disabled routing, keyboard loss,
/// input/output error, manual suppression) results in exact zero samples.
public final class AudioEngine: @unchecked Sendable {
    public let ring: CaptureRingBuffer
    public let resolver: ShortcutResolver

    private let stateLock = NSRecursiveLock()
    private var routes: [UUID: OutputRoute] = [:]
    private var routeOrder: [UUID] = []
    private var inputCapture: AudioInputCapture?
    private var outputUnits: [UUID: VirtualOutputUnit] = [:]
    private var preparedOutputDeviceIDs: [UUID: AudioDeviceID] = [:]
    private var inputFormat = AudioStreamBasicDescription()
    private var lastError: String?
    private var phase: RoutingPhase = .stopped

    private let routingEnabled = Atomic<Bool>(false)
    // Independent of graph state so a concurrent start cannot undo a lock.
    private let suspended = Atomic<Bool>(false)
    public func setSuspended(_ value: Bool) {
        suspended.store(value, ordering: .releasing)
        if value { setFailClosed(reason: "Routing paused for sleep or lock") }
    }

    private let engineReady = Atomic<Bool>(false)
    private let keyboardBlocked = Atomic<Bool>(true)
    fileprivate let gate = RouteGate()
    private var resolvedMask: UInt8 = 0
    private var pushToMute = false
    private var cleanKeyboard = false
    // Independent of graph rebuilds. Only explicit user actions reopen this latch.
    private let mutedAll = Atomic<Bool>(false)
    private let armedErrorCount = Atomic<UInt64>(.max)
    private var faultActive = true
    private var faultReason: String?
    private var keyboardBlockReason: String? = "Waiting for keyboard state"

    private let deviceSnapshot: @Sendable () -> [AudioDeviceInfo]

    public convenience init(resolver: ShortcutResolver = ShortcutResolver(), ringCapacity: Int = 16_384) {
        self.init(resolver: resolver, ringCapacity: ringCapacity, deviceSnapshot: { CoreAudioDevices.routingDevices() })
    }

    init(resolver: ShortcutResolver = ShortcutResolver(), ringCapacity: Int = 16_384,
         deviceSnapshot: @escaping @Sendable () -> [AudioDeviceInfo]) {
        self.deviceSnapshot = deviceSnapshot
        self.resolver = resolver
        self.ring = CaptureRingBuffer(capacity: ringCapacity)
    }

    deinit {
        stop()
    }

    // MARK: - Configuration

    /// Start routing. If already running, configuration changes are applied
    /// safely: fail closed, rebuild I/O, then resume only when healthy.
    public func start(
        inputUID: String?,
        groups: [AudioRoute],
        enabled: Bool,
        captureEnabled: Bool = true,
        captureUnavailableReason: String? = nil
    ) throws {
        stateLock.lock()
        defer { stateLock.unlock() }

        // Close the audio gate and disable routing before touching the route
        // table; then stop input before outputs.
        closeGate(reason: "Starting")
        routingEnabled.store(false, ordering: .releasing)
        resolvedMask = 0
        keyboardBlocked.store(true, ordering: .releasing)
        gate.publish(0)
        stopIOOnly()
        gate.resetAfterStop()

        do {
            phase = .starting
            faultActive = false
            faultReason = nil
            lastError = "Starting"
            keyboardBlockReason = "Waiting for keyboard state"

            // Validate the complete graph before opening any audio unit.
            let devices = deviceSnapshot()
            var inputDevice: AudioDeviceInfo?
            if captureEnabled {
                guard let uid = inputUID ?? CoreAudioDevices.defaultInputDevice()?.uid,
                      let resolvedInput = devices.first(where: { $0.uid == uid }) else {
                    throw CoreAudioError.deviceNotFound(uid: inputUID ?? "system default input")
                }
                guard resolvedInput.isAlive, resolvedInput.isPhysicalInputCandidate else {
                    throw CoreAudioError.noInputChannels(device: resolvedInput.displayName)
                }
                inputDevice = resolvedInput
            }

            guard groups.count <= 8, Set(groups.map(\.id)).count == groups.count else {
                throw CoreAudioError.invalidStreamFormat(device: "Virtual outputs", detail: "Expected up to eight unique groups")
            }
            guard !groups.isEmpty else {
                throw CoreAudioError.noOutputChannels(device: "No virtual outputs configured")
            }
            let resolvedOutputs = try CoreAudioDevices.resolveOutputs(groups, devices: devices)

            var input: AudioInputCapture?
            var inputASBD = AudioStreamBasicDescription()
            let sampleRate: Double
            if let inputDevice {
                let capture = AudioInputCapture(deviceID: inputDevice.id, deviceName: inputDevice.displayName, ring: ring)
                let preparedRate = try capture.prepare()
                let captureASBD = try inputStreamFormat(for: inputDevice.id, expectedRate: preparedRate)
                input = capture
                inputASBD = captureASBD
                sampleRate = preparedRate
            } else {
                // Outputs-only fail-closed mode: virtual devices stay active
                // and receive exact silence while capture is unavailable.
                sampleRate = resolvedOutputs.first?.writer.nominalSampleRate ?? 48_000
            }

            // AUHAL converts the capture-rate client stream to each writer's hardware rate.
            let outputASBD = makeFloat32ASBD(sampleRate: sampleRate, channels: 2, interleaved: false)
            var outputUnitsToStart: [(VirtualOutputUnit, AudioRoute, AudioDeviceInfo)] = []
            var units: [UUID: VirtualOutputUnit] = [:]
            var deviceIDs: [UUID: AudioDeviceID] = [:]

            do {
                for (slot, output) in resolvedOutputs.enumerated() {
                    let group = output.group
                    let device = output.writer
                    let unit = VirtualOutputUnit(deviceID: device.id, deviceName: output.microphone.displayName,
                                                 nativeWriterUID: output.microphone.nativeWriterUID, slot: slot)
                    do {
                        try unit.configure(format: outputASBD, engine: self, groupID: group.id)
                    } catch {
                        // Keep legacy fallback local to this unit. Never reinterpret
                        // captured frames at a different rate on a native route.
                        guard !device.isNativeEndpoint else { throw error }
                        let nominal = device.nominalSampleRate
                        if nominal >= 8_000, abs(nominal - sampleRate) > 1 {
                            let fallback = makeFloat32ASBD(sampleRate: nominal, channels: 2, interleaved: false)
                            try unit.configure(format: fallback, engine: self, groupID: group.id)
                        } else {
                            throw error
                        }
                    }
                    units[group.id] = unit
                    deviceIDs[group.id] = device.id
                    outputUnitsToStart.append((unit, group, output.microphone))
                }
            } catch {
                for unit in units.values { unit.teardown() }
                input?.teardown()
                throw error
            }

            // Install state only after all units are prepared successfully.
            // Outputs are not running yet, so audio callbacks cannot observe
            // the new route table until start() below.
            self.inputCapture = input
            self.outputUnits = units
            self.preparedOutputDeviceIDs = deviceIDs
            self.inputFormat = inputASBD
            self.routeOrder = groups.map(\.id)
            self.routes = Dictionary(uniqueKeysWithValues: outputUnitsToStart.map { entry in
                (entry.1.id, OutputRoute(groupID: entry.1.id, name: entry.1.name, deviceName: entry.2.displayName))
            })
            // Start output units first with the gate closed, then input.
            // Outputs therefore emit zeros even before any microphone data
            // exists, and cannot underflow due to a late output start.
            do {
                for (unit, _, _) in outputUnitsToStart {
                    try unit.start()
                }
            } catch {
                faultActive = true
                faultReason = describe(error)
                stopIOOnly()
                resolvedMask = 0
                gate.publish(0)
                throw error
            }

            var captureFailureReason: String?
            if let capture = input {
                do {
                    try capture.start()
                } catch {
                    // Keep virtual streams alive with silence rather than
                    // tearing them down when only capture failed.
                    capture.stop()
                    self.inputCapture = nil
                    captureFailureReason = "Microphone capture unavailable — sending silence"
                }
            }

            routingEnabled.store(enabled, ordering: .releasing)
            phase = .running
            if self.inputCapture == nil {
                // Outputs-only fail-closed mode (permission missing, physical
                // microphone disconnected, or capture failed to start).
                faultActive = true
                engineReady.store(false, ordering: .releasing)
                let reason = captureFailureReason
                    ?? captureUnavailableReason
                    ?? "Microphone unavailable — sending silence"
                faultReason = reason
                lastError = reason
                gate.publish(0)
            } else if !faultActive {
                engineReady.store(enabled, ordering: .releasing)
                recomputeGateLocked()
                lastError = enabled ? "Waiting for keyboard state" : "Routing disabled"
            }
        } catch {
            stopIOOnly()
            phase = .failed(describe(error))
            lastError = describe(error)
            faultActive = true
            faultReason = describe(error)
            routingEnabled.store(false, ordering: .releasing)
            engineReady.store(false, ordering: .releasing)
            resolvedMask = 0
            gate.publish(0)
            keyboardBlocked.store(true, ordering: .releasing)
            throw error
        }
    }

    public func muteAll() {
        // Inhibit callbacks before waiting for an in-progress rebuild.
        mutedAll.store(true, ordering: .releasing)
        stateLock.lock()
        disarmLocked()
        stateLock.unlock()
    }

    private func disarmLocked() {
        mutedAll.store(true, ordering: .releasing)
        gate.publish(0)
    }

    public func selectPushToMute(_ selected: Bool) {
        stateLock.lock()
        disarmLocked()
        pushToMute = selected
        armedErrorCount.store(.max, ordering: .releasing)
        resolvedMask = 0
        stateLock.unlock()
    }

    /// Call only after explicit confirmation. Verify the latest keyboard
    /// observation under the same lock as updates, without replaying a snapshot.
    public func armPushToMute() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        let errors = ring.inputErrorCount
        guard pushToMute, mutedAll.load(ordering: .acquiring), cleanKeyboard,
              !keyboardBlocked.load(ordering: .acquiring), !suspended.load(ordering: .acquiring),
              phase.isRunning, !faultActive, !gate.hasFailed, ring.inputHealthy,
              !routeOrder.isEmpty, outputUnits.count == routeOrder.count,
              outputUnits.values.allSatisfy({ $0.isRunning && $0.isHealthy }) else { return false }
        let clean = KeyboardSnapshot(isCertain: true, isAvailable: true)
        let mask = resolver.routeMask(clean, order: routeOrder, mode: .pushToMute)
        guard mask.nonzeroBitCount == routeOrder.count else { return false }
        resolvedMask = mask
        lastError = nil
        routingEnabled.store(true, ordering: .releasing)
        engineReady.store(true, ordering: .releasing)
        armedErrorCount.store(errors, ordering: .releasing)
        mutedAll.store(false, ordering: .releasing)
        recomputeGateLocked()
        return true
    }

    private var inhibited: Bool {
        let baseline = armedErrorCount.load(ordering: .acquiring)
        return mutedAll.load(ordering: .acquiring) || (baseline != .max && baseline != ring.inputErrorCount)
    }

    /// Apply routing enabled/disabled without rebuilding devices. Disabling
    /// keeps both virtual streams running with silence; enabling recomputes
    /// the gate from the last trusted keyboard state.
    public func setRoutingEnabled(_ enabled: Bool) {
        stateLock.lock()
        if !enabled {
            mutedAll.store(true, ordering: .releasing)
        } else if !pushToMute {
            mutedAll.store(false, ordering: .releasing)
        }
        routingEnabled.store(enabled, ordering: .releasing)
        if !enabled {
            engineReady.store(false, ordering: .releasing)
            lastError = "Routing disabled"
        } else if phase.isRunning && !faultActive {
            engineReady.store(true, ordering: .releasing)
            lastError = nil
        } else {
            engineReady.store(false, ordering: .releasing)
            if phase.isRunning {
                // Preserve the concrete capture/output fault reason when
                // routing is toggled back on.
                lastError = faultReason ?? "Routing unavailable"
            }
        }
        recomputeGateLocked()
        stateLock.unlock()
    }

    public func setGloballySuppressed(_ suppressed: Bool, reason: String) {
        if suppressed {
            closeGate(reason: reason)
        } else {
            clearFailClosed()
        }
    }

    /// Stop everything and guarantee silence. Safe to call repeatedly.
    public func stop() {
        stateLock.lock()
        defer { stateLock.unlock() }
        routingEnabled.store(false, ordering: .releasing)
        closeGate(reason: "Engine stopped")
        stopIOOnly()
        phase = .stopped
        resolvedMask = 0
        keyboardBlocked.store(true, ordering: .releasing)
        gate.publish(0)
    }

    private func stopIOOnly() {
        // Fail closed first, then stop input before outputs so no callback can
        // observe half-torn-down state.
        engineReady.store(false, ordering: .releasing)
        gate.publish(0)
        ring.setInputStopped()
        inputCapture?.stop()
        inputCapture = nil

        // Keep the route table alive until every output callback has been
        // stopped; it is immutable while running and is only cleared below.
        let oldOutputs = outputUnits
        outputUnits.removeAll()
        preparedOutputDeviceIDs.removeAll()

        for unit in oldOutputs.values { unit.stop() }

        routes.removeAll()
        routeOrder.removeAll()
    }

    // MARK: - Audio-thread publication

    /// Called from the keyboard monitor on every state transition. The audio
    /// callbacks read the atomic mask using preassigned output slots.
    ///
    /// `bindings` is optional: the app updates `resolver` when preferences
    /// change and then calls this with only the snapshot, while tests may pass
    /// bindings directly.
    public func updateKeyboard(_ snapshot: KeyboardSnapshot, bindings: [ShortcutResolver.Binding]? = nil) {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let bindings { resolver.update(bindings: bindings) }
        let trusted = snapshot.isAvailable && snapshot.isCertain
        keyboardBlocked.store(!trusted, ordering: .releasing)
        cleanKeyboard = trusted && snapshot.isClean
        if pushToMute && !trusted { mutedAll.store(true, ordering: .releasing) }
        resolvedMask = resolver.routeMask(snapshot, order: routeOrder, mode: pushToMute ? .pushToMute : .pushToTalk)
        keyboardBlockReason = trusted
            ? nil
            : (snapshot.isAvailable ? "Keyboard state uncertain" : "Keyboard monitoring unavailable")
        recomputeGateLocked()
    }

    private func recomputeGateLocked() {
        let ready = !inhibited && !keyboardBlocked.load(ordering: .acquiring)
            && engineReady.load(ordering: .acquiring) && !suspended.load(ordering: .acquiring)
        gate.publish(ready ? resolvedMask : 0)
    }

    fileprivate func activation(slot: Int) -> RouteGate.Activation? {
        guard !inhibited, !suspended.load(ordering: .acquiring), engineReady.load(ordering: .acquiring),
              !keyboardBlocked.load(ordering: .acquiring) else { return nil }
        return gate.activation(slot: slot, ring: ring)
    }

    public func activeGroupIDsSnapshot() -> [UUID] {
        stateLock.lock()
        defer { stateLock.unlock() }
        let mask = inhibited ? 0 : gate.current
        return routeOrder.enumerated().compactMap { mask & (1 << $0.offset) != 0 ? $0.element : nil }
    }

    public func activeGroupIDSnapshot() -> UUID? {
        let ids = activeGroupIDsSnapshot()
        return ids.count == 1 ? ids.first : nil
    }

    /// Force-fail-closed: silence all outputs and mark the engine faulted until
    /// `clearFailClosed()` or a successful `start(...)` is called.
    public func setFailClosed(reason: String?) {
        closeGate(reason: reason)
    }

    private func closeGate(reason: String?) {
        stateLock.lock()
        if pushToMute { mutedAll.store(true, ordering: .releasing) }
        faultActive = true
        engineReady.store(false, ordering: .releasing)
        if let reason {
            lastError = reason
            faultReason = reason
        }
        gate.publish(0)
        stateLock.unlock()
    }

    /// Re-open the gate once the caller has confirmed the engine is healthy.
    /// Keyboard trust is tracked separately by `updateKeyboard`.
    public func clearFailClosed() {
        stateLock.lock()
        if phase.isRunning, inputCapture != nil {
            faultActive = false
            faultReason = nil
            lastError = nil
            engineReady.store(routingEnabled.load(ordering: .acquiring), ordering: .releasing)
        } else {
            engineReady.store(false, ordering: .releasing)
        }
        recomputeGateLocked()
        stateLock.unlock()
    }

    public func handleInputError(_ status: OSStatus) {
        setFailClosed(reason: "Microphone capture error (\(status))")
    }

    public func handleOutputError(groupID: UUID, status: OSStatus) {
        setFailClosed(reason: "Virtual output error (\(status))")
    }

    public func handleConfigurationChange() {
        setFailClosed(reason: "Audio configuration changed")
    }

    // MARK: - Status

    public func status() -> RoutingStatus {
        stateLock.lock()
        let localInput = inputCapture
        let activeIDs = activeGroupIDsSnapshot()
        let localRoutes = routeOrder.compactMap { routes[$0] }
        let localOutputs = outputUnits
        let localPhase = phase
        let localLastError = lastError
        let localFault = faultActive
        let localFaultReason = faultReason
        let localKeyboardReason = keyboardBlockReason
        stateLock.unlock()

        let ready = engineReady.load(ordering: .acquiring)
        let kbBlocked = keyboardBlocked.load(ordering: .acquiring)
        let enabled = routingEnabled.load(ordering: .acquiring)
        let captureExpected = localInput != nil
        let inputHealthyNow = localInput?.isRunning == true && ring.inputHealthy
        let outputsHealthy = !gate.hasFailed && localRoutes.count == localOutputs.count
            && localOutputs.values.allSatisfy { $0.isRunning && $0.isHealthy }
        let suppressed = inhibited || suspended.load(ordering: .acquiring) || !(ready && !kbBlocked)
            || (captureExpected && !inputHealthyNow)
            || !outputsHealthy

        let reason: String?
        if !suppressed {
            reason = nil
        } else if localPhase.isRunning && inhibited && !localFault {
            reason = "All groups muted"
        } else if localPhase.isRunning && !enabled {
            reason = "Routing disabled"
        } else if localFault {
            reason = localFaultReason ?? localLastError ?? "Audio unavailable"
        } else if kbBlocked {
            reason = localKeyboardReason ?? "Waiting for keyboard state"
        } else if captureExpected && !inputHealthyNow {
            reason = "Microphone capture inactive — silence"
        } else if !outputsHealthy {
            reason = "Virtual output inactive — silence"
        } else {
            reason = localLastError ?? "Silent"
        }

        let transmitting = localPhase.isRunning && !suppressed
        let reportedActiveID = !suppressed && activeIDs.count == 1 ? activeIDs.first : nil
        let routeStatuses = localRoutes.map { route -> RouteStatus in
            let unit = localOutputs[route.groupID]
            return RouteStatus(
                id: route.groupID,
                name: route.name,
                outputDeviceName: route.deviceName,
                outputHealthy: unit?.isRunning == true && unit?.isHealthy == true,
                renderPeak: unit?.renderPeak ?? 0,
                underruns: unit?.reader.underrunCount ?? 0,
                overflows: unit?.reader.overflowCount ?? 0,
                isTransmitting: transmitting && activeIDs.contains(route.groupID)
            )
        }

        return RoutingStatus(
            phase: localPhase,
            inputName: localInput?.deviceName,
            inputUID: nil,
            inputHealthy: inputHealthyNow,
            inputPeak: ring.inputPeak,
            activeGroupID: reportedActiveID,
            isGloballySuppressed: suppressed,
            routes: routeStatuses,
            lastError: reason
        )
    }

    public func clearError() {
        stateLock.lock()
        if phase.isRunning { lastError = nil }
        stateLock.unlock()
    }

    #if DEBUG
    /// Exercise the production render path with memory buffers only.
    func prepareOfflineOutputs(_ ids: [UUID]) -> [VirtualOutputUnit] {
        precondition(phase == .stopped && ids.count <= 8)
        routeOrder = ids
        phase = .running
        routingEnabled.store(true, ordering: .releasing)
        let units = ids.enumerated().map { slot, id in
            let unit = VirtualOutputUnit(deviceID: 0, deviceName: "Offline", slot: slot)
            unit.prepareOffline(engine: self)
            outputUnits[id] = unit
            routes[id] = OutputRoute(groupID: id, name: "Test", deviceName: "Offline")
            return unit
        }
        enableSyntheticInputForTests()
        return units
    }

    /// Debug harness only. Open an outputs-only graph after a synthetic
    /// producer has published samples. No physical input is ever opened.
    func enableSyntheticInputForTests() {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard phase.isRunning, inputCapture == nil, ring.inputHealthy else { return }
        faultActive = false
        faultReason = nil
        lastError = nil
        engineReady.store(routingEnabled.load(ordering: .acquiring), ordering: .releasing)
    }

    /// Test-only hook: stops physical capture while leaving virtual outputs
    /// running so an integration test can publish deterministic synthetic
    /// samples into `ring` as the single writer.
    public func suspendInputCaptureForTests() {
        stateLock.lock()
        ring.setInputStopped()
        inputCapture?.stop()
        stateLock.unlock()
    }
    #endif

    // MARK: - Helpers

    private func inputStreamFormat(for deviceID: AudioDeviceID, expectedRate: Double) throws -> AudioStreamBasicDescription {
        let channels = max(1, CoreAudioDevices.channelCount(deviceID, scope: kAudioObjectPropertyScopeInput))
        return makeFloat32ASBD(sampleRate: expectedRate, channels: channels, interleaved: false)
    }

    private func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }
}

private struct OutputRoute {
    let groupID: UUID
    let name: String
    let deviceName: String
}

/// A single virtual output device (AUHAL output-only unit) fed by the shared
/// capture ring through its own DriftReader.
public final class VirtualOutputUnit {
    public let deviceID: AudioDeviceID
    public let deviceName: String
    public private(set) var reader: DriftReader
    private let running = Atomic<Bool>(false)
    public var isRunning: Bool { running.load(ordering: .acquiring) }
    public var isHealthy: Bool { healthyAtomic.load(ordering: .acquiring) != 0 }

    private var audioUnit: AudioUnit?
    private let outputScratch: UnsafeMutablePointer<Float>
    private let scratchCapacity = 8_192
    private let healthyAtomic = Atomic<UInt8>(0)
    weak var engine: AudioEngine?
    private let slot: Int
    private let peakBits = Atomic<UInt32>(0)

    public var renderPeak: Float {
        Float(bitPattern: peakBits.load(ordering: .relaxed))
    }

    private let nativeWriterUID: String?
    private var ownsWriter = false

    init(deviceID: AudioDeviceID, deviceName: String, nativeWriterUID: String? = nil, slot: Int = -1) {
        self.slot = slot
        self.nativeWriterUID = nativeWriterUID
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.reader = DriftReader(sampleRate: 48_000)
        self.outputScratch = UnsafeMutablePointer<Float>.allocate(capacity: scratchCapacity)
        self.outputScratch.initialize(repeating: 0, count: scratchCapacity)
    }

    deinit {
        teardown()
        outputScratch.deinitialize(count: scratchCapacity)
        outputScratch.deallocate()
    }

    // HAL can mix multiple processes before the driver's WriteMix callback.
    // Reserve only the hidden writer. Never claim the reader or a legacy device.
    private var hogOwner: pid_t? {
        CoreAudioDevices.uint32Property(deviceID, kAudioDevicePropertyHogMode).map { pid_t(bitPattern: $0) }
    }

    private func toggleExclusiveAccess() -> OSStatus {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyHogMode,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var pid = getpid()
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<pid_t>.size), &pid)
    }

    private func reserveWriter() throws {
        guard let nativeWriterUID else { return }
        guard CoreAudioDevices.device(withUID: nativeWriterUID)?.id == deviceID,
              hogOwner == -1,
              CoreAudioDevices.uint32Property(deviceID, kAudioDevicePropertyDeviceIsRunningSomewhere) == 0,
              toggleExclusiveAccess() == noErr else {
            throw CoreAudioError.writerUnavailable(device: deviceName)
        }
        ownsWriter = true
        guard hogOwner == getpid() else {
            throw CoreAudioError.writerUnavailable(device: deviceName)
        }
    }

    public func configure(format: AudioStreamBasicDescription, engine: AudioEngine, groupID: UUID) throws {
        // Dispose any previous instance before reconfiguring.
        teardown()
        try reserveWriter()
        self.engine = engine
        self.reader = DriftReader(sampleRate: format.mSampleRate)

        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw CoreAudioError.startFailed(device: deviceName)
        }

        var unit: AudioUnit?
        try checkOSStatus(AudioComponentInstanceNew(component, &unit), "Create output AudioUnit")
        guard let unit else { throw CoreAudioError.startFailed(device: deviceName) }

        do {
            var enableOutput: UInt32 = 1
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enableOutput, UInt32(MemoryLayout<UInt32>.size)),
                "Enable output I/O"
            )
            var disableInput: UInt32 = 0
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &disableInput, UInt32(MemoryLayout<UInt32>.size)),
                "Disable output unit input I/O"
            )

            var device = deviceID
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size)),
                "Select output device"
            )

            var clientFormat = format
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &clientFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)),
                "Set output client format"
            )

            var maxFrames = UInt32(scratchCapacity)
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, UInt32(MemoryLayout<UInt32>.size)),
                "Set output slice size"
            )

            var callback = AURenderCallbackStruct(
                inputProc: micRouterOutputCallback,
                inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
            )
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)),
                "Install output callback"
            )

            self.audioUnit = unit
            healthyAtomic.store(1, ordering: .releasing)
            return
        } catch {
            AudioComponentInstanceDispose(unit)
            self.audioUnit = nil
            throw error
        }
    }

    public func start() throws {
        guard let unit = audioUnit, !isRunning else { return }
        try checkOSStatus(AudioUnitInitialize(unit), "Initialize output AudioUnit")
        let status = AudioOutputUnitStart(unit)
        guard status == noErr else {
            AudioUnitUninitialize(unit)
            throw CoreAudioError.startFailed(device: deviceName)
        }
        running.store(true, ordering: .releasing)
        healthyAtomic.store(1, ordering: .releasing)
    }

    public func stop() {
        healthyAtomic.store(0, ordering: .releasing)
        if let unit = audioUnit {
            if isRunning { AudioOutputUnitStop(unit) }
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }
        if ownsWriter, let nativeWriterUID,
           CoreAudioDevices.device(withUID: nativeWriterUID)?.id == deviceID, hogOwner == getpid() {
            _ = toggleExclusiveAccess()
        }
        ownsWriter = false
        running.store(false, ordering: .releasing)
        reader.reset()
    }

    public func teardown() {
        stop()
    }

    #if DEBUG
    fileprivate func prepareOffline(engine: AudioEngine) {
        precondition(audioUnit == nil)
        self.engine = engine
        running.store(true, ordering: .releasing)
        healthyAtomic.store(1, ordering: .releasing)
    }
    #endif

    func render(
        actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        frameCount: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        let frames = Int(frameCount)
        guard let ioData else { return noErr }
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)

        // Fail closed if units are not fully running or an engine error was
        // signalled.
        guard healthyAtomic.load(ordering: .acquiring) != 0,
              isRunning,
              let engine else {
            reader.reset()
            zeroFill(buffers: buffers)
            return noErr
        }

        guard let activation = engine.activation(slot: slot) else {
            // Discard any history so a later activation starts from fresh
            // post-keypress audio only.
            reader.reset()
            zeroFill(buffers: buffers)
            return noErr
        }

        guard frames > 0 else {
            zeroFill(buffers: buffers)
            return noErr
        }
        guard frames <= scratchCapacity, (1...2).contains(buffers.count),
              buffers.allSatisfy({ buffer in
                  let channels = Int(buffer.mNumberChannels)
                  return buffer.mData != nil && (1...2).contains(channels)
                      && Int(buffer.mDataByteSize) >= frames * channels * MemoryLayout<Float>.size
              }) else {
            reader.reset()
            engine.gate.reportFailure()
            healthyAtomic.store(0, ordering: .releasing)
            zeroFill(buffers: buffers)
            return noErr
        }

        let ring = engine.ring
        reader.render(into: outputScratch, frameCount: frames, ring: ring, activation: activation)

        var peak: Float = 0
        for i in 0..<frames {
            let magnitude = abs(outputScratch[i])
            if magnitude > peak { peak = magnitude }
        }
        peakBits.store(peak.bitPattern, ordering: .relaxed)

        writeToBuffers(samples: outputScratch, frames: frames, buffers: buffers)
        // A control transition may have raced this callback. Do not hand
        // the device a buffer rendered under an expired activation.
        if engine.activation(slot: slot) != activation {
            reader.reset()
            zeroFill(buffers: buffers)
        }
        return noErr
    }

    private func zeroFill(buffers: UnsafeMutableAudioBufferListPointer) {
        for index in 0..<buffers.count {
            if let data = buffers[index].mData {
                memset(data, 0, Int(buffers[index].mDataByteSize))
            }
        }
        peakBits.store(Float(0).bitPattern, ordering: .relaxed)
    }

    private func writeToBuffers(samples: UnsafePointer<Float>, frames: Int, buffers: UnsafeMutableAudioBufferListPointer) {
        // Non-interleaved format: one Float32 mono stream per channel buffer.
        // For stereo buffers we duplicate the mono signal into both channels,
        // which keeps left/right intelligibility identical in apps configured
        // for 2-channel microphones.
        for index in 0..<buffers.count {
            let buffer = buffers[index]
            guard let data = buffer.mData else { continue }
            let channels = max(1, Int(buffer.mNumberChannels))
            let destination = data.assumingMemoryBound(to: Float.self)
            if channels == 1 {
                destination.update(from: samples, count: frames)
            } else {
                for frame in 0..<frames {
                    destination[frame * 2] = samples[frame]
                    destination[frame * 2 + 1] = samples[frame]
                }
            }
            buffers[index].mDataByteSize = UInt32(frames * channels * MemoryLayout<Float>.size)
        }
    }
}

private func micRouterOutputCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let output = Unmanaged<VirtualOutputUnit>.fromOpaque(inRefCon).takeUnretainedValue()
    return output.render(actionFlags: ioActionFlags, frameCount: inNumberFrames, ioData: ioData)
}
