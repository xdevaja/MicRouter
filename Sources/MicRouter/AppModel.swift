import AppKit
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import ServiceManagement
import MicRouterCore

enum MicrophonePermission: Equatable {
    case notDetermined
    case denied
    case restricted
    case authorized

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .authorized: self = .authorized
        @unknown default: self = .denied
        }
    }

    var isAuthorized: Bool { self == .authorized }
}

/// A snapshot of everything needed to build the audio graph. Built on the main
/// thread, consumed on the serial engine queue; never touches UI state.
struct EnginePlan: Sendable {
    let generation: UInt64
    let inputUID: String?
    let groups: [AudioRoute]
    let routingEnabled: Bool
    let captureEnabled: Bool
    let captureUnavailableReason: String?
    let configurationIssue: String?
}

final class AppModel: ObservableObject {
    // MARK: - Published state (main thread only)

    @Published private(set) var groups: [RoutingGroup]
    @Published private(set) var physicalInputUID: String?
    @Published var showGroupIcon: Bool {
        didSet { store.showGroupIcon = showGroupIcon }
    }
    @Published private(set) var routingEnabled: Bool
    @Published private(set) var pushToMute: Bool
    @Published private(set) var inputDevices: [AudioDeviceInfo]
    @Published private(set) var virtualDevices: [AudioDeviceInfo]
    @Published private(set) var routerStatus = RoutingStatus()
    @Published private(set) var keyboardSnapshot: KeyboardSnapshot = .unavailable
    @Published private(set) var micPermission: MicrophonePermission
    @Published private(set) var inputMonitoringGranted: Bool
    @Published private(set) var keyboardMonitorRunning = false
    @Published private(set) var launchAtLogin: Bool
    @Published private(set) var launchAtLoginError: String?
    @Published private(set) var configurationIssue: String?
    @Published private(set) var isReconfiguring = false
    @Published private(set) var inputPeakDisplay: Float = 0
    @Published private(set) var outputPeaksDisplay: [UUID: Float] = [:]
    @Published private(set) var recordingGroupID: UUID?
    @Published private(set) var shortcutError: String?
    @Published private(set) var nativeDriverState: NativeDriver.State?
    @Published private(set) var bundledDriverVersion: String?
    @Published private(set) var nativeDriverMessage: String?
    @Published private(set) var changingNativeDriver = false
    @Published private(set) var liveConsumersByUID: [String: [ResolvedConsumer]] = [:]

    // MARK: - Private

    let engine: AudioEngine
    private let store: PreferencesStore
    @Published private(set) var previousRoutes: NativeMigration?
    private let driverQueue = DispatchQueue(label: "com.microuter.driver", qos: .userInitiated)
    private let engineQueue = DispatchQueue(label: "com.microuter.audio-engine", qos: .userInitiated)
    private let rebuilds = RebuildSequence()

    private let keyboardMonitor = KeyboardMonitor()
    private var recordingState: ShortcutRecordingState?
    private var uiTimer: Timer?
    private var healthTimer: Timer?
    private var lastDeviceSignature: [AudioDeviceInfo]
    private var lastKeyboardStartAttempt = Date.distantPast
    private var lastRebuildFinished: TimeInterval = 0
    private var lastPlanCaptureEnabled = false
    private var started = false
    private var parked = false
    private var recovery = RecoveryState()
    private var retryAttempt = 0
    private var lastDeviceScan: TimeInterval = 0
    private var isSettingsWindowVisible = false
    private var liveConsumerRefreshGeneration: UInt64 = 0
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private static let autoInputMonitoringRequestKey = "com.microuter.app.didAutoRequestInputMonitoring"

    // MARK: - Init

    #if SETTINGS_HOST_TESTS
    // Only the isolated test package defines this fixture. Do not enumerate
    // hardware, read preferences, register observers or start the engine.
    init(settingsScenario scenario: SettingsHost.Scenario) {
        let groups = scenario == .idle ? [] : NativeMigration.defaultGroups
        store = PreferencesStore(temporary: AppSettings(groups: groups))
        engine = AudioEngine(resolver: ShortcutResolver())
        self.groups = groups
        showGroupIcon = false
        routingEnabled = scenario == .normal
        pushToMute = false
        inputDevices = [SettingsDevices.input]
        physicalInputUID = SettingsDevices.input.uid
        virtualDevices = SettingsDevices.outputs
        lastDeviceSignature = []
        micPermission = scenario == .attention ? .denied : .authorized
        inputMonitoringGranted = true
        launchAtLogin = false
        keyboardMonitorRunning = scenario != .idle
        if scenario != .idle {
            keyboardSnapshot = KeyboardSnapshot(modifiers: scenario == .normal ? .leftOption : [],
                                                isCertain: true, isAvailable: true)
        }
        bundledDriverVersion = NativeDriver.bundledVersion()
        nativeDriverState = .installed(version: bundledDriverVersion ?? "Missing", valid: true)
        if scenario == .normal {
            let route = SettingsDevices.liveRoute(groups[0])
            routerStatus = RoutingStatus(phase: .running, inputHealthy: true,
                                         activeGroupID: route.id, routes: [route])
            inputPeakDisplay = route.renderPeak
            outputPeaksDisplay = [route.id: route.renderPeak]
        }
    }
    #endif

    init(store: PreferencesStore = PreferencesStore()) {
        self.store = store
        self.showGroupIcon = store.showGroupIcon
        self.engine = AudioEngine(resolver: ShortcutResolver())

        let all = CoreAudioDevices.routingDevices()
        let loadedVirtuals = CoreAudioDevices.virtualOutputDevices(from: all)
        var settings = store.load()
        previousRoutes = settings.previousRoutes

        let loadedInputs = CoreAudioDevices.physicalInputDevices(from: all)

        if settings.physicalInputUID == nil && settings.groups.contains(where: \.isEnabled) {
            let defaultUID = CoreAudioDevices.defaultInputDevice()?.uid
            if let defaultUID, loadedInputs.contains(where: { $0.uid == defaultUID }) {
                settings.physicalInputUID = defaultUID
            } else {
                settings.physicalInputUID = loadedInputs.first?.uid
            }
        }

        self.groups = settings.groups
        self.physicalInputUID = settings.physicalInputUID
        self.pushToMute = settings.pushToMute == true
        self.routingEnabled = settings.pushToMute != true && settings.routingEnabled
        self.inputDevices = loadedInputs
        self.virtualDevices = loadedVirtuals
        self.lastDeviceSignature = Self.deviceSignature(all)
        self.micPermission = MicrophonePermission(AVCaptureDevice.authorizationStatus(for: .audio))
        self.inputMonitoringGranted = CGPreflightListenEventAccess()
        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        if pushToMute { engine.selectPushToMute(true) }
        applyResolverBindings()
        self.store.save(settings)

        keyboardMonitor.setSnapshotHandler { [weak self] snapshot in
            self?.keyboardEvent(snapshot)
        }
        installObservers()
    }

    deinit {
        uiTimer?.invalidate()
        healthTimer?.invalidate()
        removeObservers()
    }

    // MARK: - Lifecycle

    var isIdle: Bool { !groups.contains(where: \.isEnabled) }
    var groupPlan: GroupPlan { GroupPlan(groups: groups, devices: virtualDevices) }

    var needsAttention: Bool {
        guard !isIdle else { return false }
        return !micPermission.isAuthorized
            || !inputMonitoringGranted
            || !keyboardMonitorRunning
            || groupPlan.issue != nil || inputDeviceMissing
    }

    func start() {
        guard !started else { return }
        started = true

        installCoreAudioListeners()
        refreshPermissions(allowKeyboardRestart: true)
        _ = refreshDeviceLists(force: true)
        applyResolverBindings()
        scheduleRebuild(after: 0)
        startTimers()
        requestInitialPermissionsIfNeeded()
        refreshStatus()
    }

    func shutdown() {
        guard started else { return }
        started = false
        rebuilds.advance()
        uiTimer?.invalidate()
        uiTimer = nil
        healthTimer?.invalidate()
        healthTimer = nil
        removeObservers()
        keyboardMonitor.stop()
        engineQueue.sync {
            self.engine.stop()
        }
    }

    func setSettingsWindowVisible(_ visible: Bool) {
        guard visible != isSettingsWindowVisible else { return }
        isSettingsWindowVisible = visible
        if visible {
            refreshNativeDriver()
            refreshLiveConsumers()
            startUITimer()
            refreshStatus()
        } else {
            uiTimer?.invalidate()
            uiTimer = nil
            refreshStatus()
        }
    }

    // MARK: - Timers and observers

    private func startTimers() {
        let health = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            self?.healthTick()
        }
        health.tolerance = 0.1
        RunLoop.main.add(health, forMode: .common)
        healthTimer = health
    }

    private func startUITimer() {
        uiTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        uiTimer = timer
    }

    private func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateRecovery(.systemSleep, active: true)
        })
        workspaceObservers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateRecovery(.systemSleep, active: false)
        })
        workspaceObservers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateRecovery(.displaySleep, active: true)
        })
        workspaceObservers.append(workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateRecovery(.displaySleep, active: false)
        })

        let distributed = DistributedNotificationCenter.default()
        distributedObservers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.updateRecovery(.locked, active: true)
        })
        distributedObservers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.updateRecovery(.locked, active: false)
        })
    }

    private func removeObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            workspace.removeObserver(token)
        }
        workspaceObservers.removeAll()

        let distributed = DistributedNotificationCenter.default()
        for token in distributedObservers {
            distributed.removeObserver(token)
        }
        distributedObservers.removeAll()

    }

    private func updateRecovery(_ blocker: RecoveryState.Blocker, active: Bool) {
        guard started else { return }
        switch recovery.update(blocker, active: active) {
        case .unchanged:
            return
        case .pause:
            rebuilds.advance()
            isReconfiguring = false
            uiTimer?.invalidate()
            uiTimer = nil
            engine.setSuspended(true)
            keyboardMonitor.stop()
            keyboardMonitorRunning = false
            keyboardSnapshot = .unavailable
            engineQueue.async { [engine] in engine.stop() }
            refreshStatus()
        case .resume:
            if isSettingsWindowVisible { startUITimer() }
            restartKeyboardMonitor()
            refreshPermissions(allowKeyboardRestart: false)
            _ = refreshDeviceLists(force: true)
            scheduleRebuild(after: 0.35)
        }
    }

    // MARK: - Keyboard monitoring and snapshots

    private func restartKeyboardMonitor() {
        keyboardMonitor.markUncertain()
        keyboardMonitor.stop()
        lastKeyboardStartAttempt = .distantPast
        inputMonitoringGranted = CGPreflightListenEventAccess()
        if inputMonitoringGranted {
            startKeyboardMonitor()
        } else {
            keyboardMonitorRunning = false
            keyboardSnapshot = .unavailable
            engine.updateKeyboard(.unavailable)
        }
    }

    private func startKeyboardMonitor() {
        guard !isIdle else { return }
        lastKeyboardStartAttempt = Date()
        let running = keyboardMonitor.start()
        keyboardMonitorRunning = running
        if running {
            keyboardSnapshot = keyboardMonitor.currentSnapshot
            engine.updateKeyboard(keyboardMonitor.currentSnapshot)
        } else {
            keyboardSnapshot = .unavailable
            engine.updateKeyboard(.unavailable)
        }
    }

    private func refreshPermissions(allowKeyboardRestart: Bool) {
        guard !recovery.suspended, !isIdle else { return }
        let newMic = MicrophonePermission(AVCaptureDevice.authorizationStatus(for: .audio))
        if newMic != micPermission {
            micPermission = newMic
            scheduleRebuild(after: 0)
        }

        let preflight = CGPreflightListenEventAccess()
        if preflight != inputMonitoringGranted {
            inputMonitoringGranted = preflight
            if preflight {
                if allowKeyboardRestart, !keyboardMonitor.isRunning {
                    startKeyboardMonitor()
                }
            } else {
                keyboardMonitor.stop()
                keyboardMonitorRunning = false
                keyboardSnapshot = .unavailable
                engine.updateKeyboard(.unavailable)
                refreshStatus()
            }
        }

        let running = keyboardMonitor.isRunning
        if running != keyboardMonitorRunning {
            keyboardMonitorRunning = running
            if !running {
                keyboardSnapshot = .unavailable
                engine.updateKeyboard(.unavailable)
            }
        }

        if preflight {
            if !running, allowKeyboardRestart,
               Date().timeIntervalSince(lastKeyboardStartAttempt) > 2.0 {
                startKeyboardMonitor()
            }
        } else if keyboardMonitor.isRunning {
            keyboardMonitor.stop()
            keyboardMonitorRunning = false
            keyboardSnapshot = .unavailable
            engine.updateKeyboard(.unavailable)
        }
    }

    private func requestInitialPermissionsIfNeeded() {
        guard !isIdle else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.refreshPermissions(allowKeyboardRestart: true)
                    self.scheduleRebuild(after: 0)
                    self.requestInputMonitoringIfNeeded()
                }
            }
        default:
            refreshPermissions(allowKeyboardRestart: true)
            requestInputMonitoringIfNeeded()
        }
    }

    private func requestInputMonitoringIfNeeded() {
        guard !isIdle else { return }
        guard CGPreflightListenEventAccess() == false else { return }
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.autoInputMonitoringRequestKey) == false else { return }
        defaults.set(true, forKey: Self.autoInputMonitoringRequestKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.started, !self.isIdle, CGPreflightListenEventAccess() == false else { return }
            _ = CGRequestListenEventAccess()
            self.refreshPermissions(allowKeyboardRestart: true)
            self.refreshStatus()
        }
    }

    /// Called from the keyboard monitor's event-tap thread for every state
    /// transition. The audio gate is updated synchronously; all UI work is
    /// bounced to the main thread.
    private func keyboardEvent(_ snapshot: KeyboardSnapshot) {
        engine.updateKeyboard(snapshot)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.started else { return }
            self.keyboardSnapshot = snapshot
            self.processRecordingSnapshot(snapshot)
            self.refreshStatus()
        }
    }

    /// Called on the main thread after engine start/stop or shortcut changes
    /// so the gate reflects the latest trusted keyboard snapshot.
    private func applyKeyboardSnapshotToRouter() {
        let snapshot = keyboardMonitor.isRunning ? keyboardMonitor.currentSnapshot : .unavailable
        keyboardSnapshot = snapshot
        engine.updateKeyboard(snapshot)
        refreshStatus()
    }

    // MARK: - Shortcut recording

    func beginRecordingShortcut(for groupID: UUID) {
        guard groups.contains(where: { $0.id == groupID }) else { return }
        guard keyboardMonitorRunning, keyboardMonitor.isRunning else {
            shortcutError = "Input Monitoring is required to record shortcuts. Grant access above, then try again."
            return
        }
        shortcutError = nil
        recordingGroupID = groupID
        recordingState = ShortcutRecordingState()
        applyResolverBindings()
        applyKeyboardSnapshotToRouter()
    }

    func cancelRecordingShortcut() {
        guard recordingGroupID != nil else { return }
        recordingGroupID = nil
        recordingState = nil
        shortcutError = nil
        applyResolverBindings()
        applyKeyboardSnapshotToRouter()
    }

    private func processRecordingSnapshot(_ snapshot: KeyboardSnapshot) {
        guard let groupID = recordingGroupID, var state = recordingState else { return }
        let outcome = state.consume(snapshot)
        recordingState = state

        switch outcome {
        case .recording:
            return
        case let .completed(shortcut):
            recordingGroupID = nil
            recordingState = nil
            shortcutError = nil
            mutateGroup(groupID) { group in
                group.shortcut = shortcut.isValid ? shortcut : nil
            }
            applyResolverBindings()
            persistSettings()
            applyKeyboardSnapshotToRouter()
        case .cancelled:
            recordingGroupID = nil
            recordingState = nil
            shortcutError = nil
            applyResolverBindings()
            applyKeyboardSnapshotToRouter()
        case .invalid:
            recordingGroupID = nil
            recordingState = nil
            shortcutError = "That isn't a valid shortcut. Use modifier keys alone, or one key with optional modifiers."
            applyResolverBindings()
            applyKeyboardSnapshotToRouter()
        }
    }

    func clearShortcut(for groupID: UUID) {
        if recordingGroupID == groupID {
            recordingGroupID = nil
            recordingState = nil
        }
        shortcutError = nil
        mutateGroup(groupID) { $0.shortcut = nil }
        applyResolverBindings()
        persistSettings()
        applyKeyboardSnapshotToRouter()
    }

    // MARK: - RoutingGroup editing

    func group(withID id: UUID) -> RoutingGroup? {
        groups.first { $0.id == id }
    }

    func setGroupName(_ id: UUID, _ name: String) {
        let trimmed = String(name.prefix(40))
        mutateGroup(id) { group in
            if group.name != trimmed { group.name = trimmed }
        }
        persistSettings()
    }

    func setGroupIcon(_ id: UUID, _ icon: String) {
        let cleaned = String(icon.prefix(4))
        mutateGroup(id) { group in
            if group.icon != cleaned { group.icon = cleaned }
        }
        persistSettings()
    }

    func setGroupEnabled(_ id: UUID, _ enabled: Bool) {
        guard let index = groups.firstIndex(where: { $0.id == id }), groups[index].isEnabled != enabled else { return }
        groups[index].isEnabled = enabled
        applyResolverBindings()
        persistSettings()
        scheduleRebuild(after: 0)
    }

    private func invalidateStaleRestore() {
        if !NativeMigration.usesNativePair(groups) {
            previousRoutes = nil
        }
    }

    var proposedRoutes: [RoutingGroup]? {
        NativeMigration.transition(groups, restoring: previousRoutes, available: virtualDevices)
    }

    func confirmRouteChange() {
        guard let proposal = proposedRoutes else { return }
        let before = groups
        let action = previousRoutes == nil ? "Use MicRouter Inputs" : "Restore Previous Inputs"
        let alert = NSAlert()
        alert.messageText = action + "?"
        alert.informativeText = zip(before, proposal).compactMap { old, new -> String? in
            guard old.virtualDeviceUID != new.virtualDeviceUID else { return nil }
            let name = virtualDevices.first { $0.uid == new.virtualDeviceUID }?.displayName ?? "Unassigned"
            return "\(old.displayName) → \(name)"
        }.joined(separator: "\n") + "\n\nSelect the same inputs in your voice apps. System defaults stay unchanged."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: action)
        guard alert.runModal() == .alertSecondButtonReturn, groups == before,
              proposedRoutes == proposal, !changingNativeDriver else { return }
        previousRoutes = previousRoutes == nil ? NativeMigration.snapshot(before) : nil
        groups = proposal
        persistSettings()
        scheduleRebuild(after: 0)
    }

    func liveConsumers(for deviceUID: String) -> [ResolvedConsumer] {
        guard !deviceUID.isEmpty else { return [] }
        return liveConsumersByUID[deviceUID] ?? []
    }

    func refreshLiveConsumers() {
        #if SETTINGS_HOST_TESTS
        guard started else { return }
        #endif
        let uids = Array(Set(groups.compactMap(\.virtualDeviceUID).filter { !$0.isEmpty }))
        liveConsumerRefreshGeneration &+= 1
        let generation = liveConsumerRefreshGeneration
        guard !uids.isEmpty else {
            liveConsumersByUID = [:]
            return
        }
        Task.detached(priority: .utility) { [weak self] in
            let raw = AudioProcesses.consumers(for: uids)
            let resolved = ConsumerResolver.liveAppsByDeviceUID(from: raw)
            await MainActor.run { [weak self] in
                guard let self, self.liveConsumerRefreshGeneration == generation else { return }
                self.liveConsumersByUID = resolved
            }
        }
    }

    func setVirtualDevice(for groupID: UUID, to uid: String?) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        guard groups[index].virtualDeviceUID != uid else { return }

        // A new assignment must never displace another group's selection.
        if let uid, groups.contains(where: { $0.id != groupID && $0.virtualDeviceUID == uid }) { return }
        groups[index].virtualDeviceUID = uid
        invalidateStaleRestore()
        persistSettings()
        if isSettingsWindowVisible { refreshLiveConsumers() }
        guard groups[index].isEnabled else { return }
        scheduleRebuild(after: 0)
    }

    func restoreDefaultGroups() {
        guard groups.isEmpty else { return }
        groups = NativeMigration.defaultGroups
        previousRoutes = nil
        applyResolverBindings()
        persistSettings()
        scheduleRebuild(after: 0)
    }

    func addGroup() {
        guard groups.count < 8 else { return }
        let group = RoutingGroup(
            name: "Group \(groups.count + 1)",
            icon: "🎙️",
            shortcut: nextAvailableShortcut(),
            virtualDeviceUID: nil,
            isEnabled: isIdle
        )
        groups.append(group)
        persistSettings()
        if group.isEnabled {
            applyResolverBindings()
            scheduleRebuild(after: 0)
        }
    }

    func removeGroup(_ id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        if recordingGroupID == id {
            recordingGroupID = nil
            recordingState = nil
            shortcutError = nil
        }
        groups.remove(at: index)
        invalidateStaleRestore()
        applyResolverBindings()
        persistSettings()
        scheduleRebuild(after: 0)
    }

    private func nextAvailableShortcut() -> KeyShortcut? {
        let used = Set(groups.compactMap { $0.shortcut })
        let candidates: [KeyShortcut] = [
            .leftOption, .rightOption,
            KeyShortcut(modifiers: .leftControl),
            KeyShortcut(modifiers: .rightControl),
            KeyShortcut(modifiers: .leftShift),
            KeyShortcut(modifiers: .rightShift),
            KeyShortcut(modifiers: .leftCommand),
            KeyShortcut(modifiers: .rightCommand),
            KeyShortcut(modifiers: .function)
        ]
        return candidates.first { !used.contains($0) }
    }

    private func mutateGroup(_ id: UUID, _ body: (inout RoutingGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        var copy = groups[index]
        body(&copy)
        guard copy != groups[index] else { return }
        groups[index] = copy
    }

    private func applyResolverBindings() {
        if pushToMute && routingEnabled { muteAll() }
        let bindings = groups
            .filter { $0.isEnabled }
            .map { ShortcutResolver.Binding(groupID: $0.id, shortcut: $0.shortcut) }
        engine.resolver.update(bindings: bindings, suppressed: recordingGroupID != nil)
    }

    private func persistSettings() {
        var settings = AppSettings(groups: groups, physicalInputUID: physicalInputUID,
                                   routingEnabled: routingEnabled)
        settings.pushToMute = pushToMute ? true : nil
        settings.previousRoutes = previousRoutes
        store.save(settings)
    }

    // MARK: - Routing and devices

    func muteAll() {
        engine.muteAll()
        routingEnabled = false
        persistSettings()
        refreshStatus()
    }

    func selectPushToMute(_ selected: Bool) {
        guard selected != pushToMute else { return }
        engine.selectPushToMute(selected)
        routingEnabled = false
        pushToMute = selected
        persistSettings()
        applyKeyboardSnapshotToRouter()
    }

    func setRoutingEnabled(_ enabled: Bool) {
        guard !isIdle, enabled != routingEnabled else { return }
        guard enabled else { muteAll(); return }
        if pushToMute {
            let alert = NSAlert()
            alert.messageText = "Go live with Push to Mute?"
            let names = groups.filter(\.isEnabled).map(\.displayName).joined(separator: ", ")
            alert.informativeText = "Your microphone will be live in \(names) whenever no shortcut is held. Any app listening to those inputs can hear you. Hold a group’s shortcut to mute it. Use Mute All in the menu bar to silence every group."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Go Live")
            let generation = rebuilds.current
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            guard pushToMute, !isReconfiguring, generation == rebuilds.current,
                  recordingGroupID == nil, keyboardMonitor.isListening,
                  CGPreflightListenEventAccess(), AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                  KeyboardMonitor.hardwareKeysReleased(), engine.armPushToMute() else {
                let warning = NSAlert()
                warning.messageText = "All groups remain muted"
                warning.informativeText = "Release all keys and check permissions, audio devices and shortcuts. Each enabled group needs a distinct, valid shortcut."
                warning.runModal()
                return
            }
        } else {
            engine.setRoutingEnabled(true)
        }
        routingEnabled = true
        persistSettings()
        if !pushToMute && (isReconfiguring || configurationIssue != nil || !routerStatus.phase.isRunning) {
            scheduleRebuild(after: 0)
        }
        refreshStatus()
    }

    func setPhysicalInput(_ uid: String?) {
        guard physicalInputUID != uid else { return }
        physicalInputUID = uid
        persistSettings()
        scheduleRebuild(after: 0)
    }

    func refreshDevicesManually() {
        refreshNativeDriver()
        _ = refreshDeviceLists(force: true)
        refreshLiveConsumers()
        refreshPermissions(allowKeyboardRestart: true)
        scheduleRebuild(after: 0)
    }

    private func refreshDeviceLists(force: Bool) -> Bool {
        let all = CoreAudioDevices.routingDevices()
        lastDeviceScan = ProcessInfo.processInfo.systemUptime
        let signature = Self.deviceSignature(all)
        let devicesChanged = signature != lastDeviceSignature
        guard force || devicesChanged else { return false }
        if devicesChanged && !keyboardMonitor.currentSnapshot.isClean {
            keyboardMonitor.markUncertain()
        }
        lastDeviceSignature = signature

        let newInputs = CoreAudioDevices.physicalInputDevices(from: all)
        let newVirtuals = CoreAudioDevices.virtualOutputDevices(from: all)
        inputDevices = newInputs
        virtualDevices = newVirtuals

        var changed = false
        if !isIdle && physicalInputUID == nil {
            if let defaultUID = CoreAudioDevices.defaultInputDevice()?.uid,
               newInputs.contains(where: { $0.uid == defaultUID }) {
                physicalInputUID = defaultUID
                changed = true
            } else if let first = newInputs.first {
                physicalInputUID = first.uid
                changed = true
            }
        }

        if changed {
            persistSettings()
        }
        return changed || devicesChanged
    }

    private func handleCoreAudioDevicesChanged() {
        guard started, !recovery.suspended else { return }
        _ = refreshDeviceLists(force: true)
        scheduleRebuild(after: 0)
    }

    private func installCoreAudioListeners() {
        let queue = DispatchQueue.main
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectAddPropertyListenerBlock(CoreAudioDevices.systemObject, &devicesAddress, queue) { [weak self] _, _ in
            self?.handleCoreAudioDevicesChanged()
        }

        var defaultInputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectAddPropertyListenerBlock(CoreAudioDevices.systemObject, &defaultInputAddress, queue) { [weak self] _, _ in
            // Keep the explicit selection fail-closed if it disappears; do not
            // silently follow the default. Only refresh availability listings.
            guard let self, self.started, !self.recovery.suspended else { return }
            if self.refreshDeviceLists(force: false) { self.scheduleRebuild(after: 0) }
        }
    }

    // Include ephemeral object IDs and hidden writers so a restarted driver
    // triggers a rebuild even when the public microphone names have not changed.
    private static func deviceSignature(_ devices: [AudioDeviceInfo]) -> [AudioDeviceInfo] {
        devices.sorted { $0.id < $1.id }
    }

    // MARK: - Engine plan and rebuild

    private func makePlan(generation: UInt64) -> EnginePlan {
        let plan = groupPlan
        let routeGroups: [AudioRoute]
        if case .ready(let routes) = plan { routeGroups = routes } else { routeGroups = [] }

        let micAvailable = physicalInputUID.flatMap { uid in
            inputDevices.first { $0.uid == uid && $0.isAlive }
        } != nil

        let captureEnabled: Bool
        let captureUnavailableReason: String?
        if !micPermission.isAuthorized {
            captureEnabled = false
            captureUnavailableReason = micPermission == .notDetermined
                ? "Microphone permission not granted — sending silence"
                : "Microphone access is off — sending silence"
        } else if !micAvailable {
            captureEnabled = false
            captureUnavailableReason = "Physical microphone unavailable — sending silence"
        } else {
            captureEnabled = true
            captureUnavailableReason = nil
        }

        return EnginePlan(
            generation: generation,
            inputUID: physicalInputUID,
            groups: routeGroups,
            routingEnabled: routingEnabled,
            captureEnabled: captureEnabled,
            captureUnavailableReason: captureUnavailableReason,
            configurationIssue: plan.issue
        )
    }

    /// Rebuild the audio graph on the serial engine queue. Fail-closed happens
    /// on that same queue, so no caller can block the main thread waiting for
    /// CoreAudio, and stale plans can never reopen the audio gate.
    private func scheduleRebuild(after delay: TimeInterval, retry: Bool = false) {
        guard started, !changingNativeDriver, !recovery.suspended else { return }
        if pushToMute && routingEnabled { muteAll() }
        if isIdle {
            guard !parked else { return }
            parked = true
            rebuilds.advance()
            engine.setSuspended(true)
            keyboardMonitor.stop()
            keyboardMonitorRunning = false
            keyboardSnapshot = .unavailable
            configurationIssue = nil
            shortcutError = nil
            recordingGroupID = nil
            recordingState = nil
            isReconfiguring = false
            lastPlanCaptureEnabled = false
            engineQueue.async { [engine] in engine.stop() }
            refreshStatus()
            return
        }
        if parked {
            parked = false
            _ = refreshDeviceLists(force: true)
            lastKeyboardStartAttempt = .distantPast
            requestInitialPermissionsIfNeeded()
        }
        if !retry { retryAttempt = 0 }
        let generation = rebuilds.advance()
        let plan = makePlan(generation: generation)
        isReconfiguring = true
        refreshStatus()

        let work = rebuilds.pending(generation) { [weak self] in
            guard let self else { return }
            let engine = self.engine
            var issue = plan.configurationIssue
            if let configurationIssue = plan.configurationIssue {
                engine.stop()
                engine.setFailClosed(reason: configurationIssue)
                issue = configurationIssue
            } else {
                do {
                    try engine.start(
                        inputUID: plan.inputUID,
                        groups: plan.groups,
                        enabled: plan.routingEnabled,
                        captureEnabled: plan.captureEnabled,
                        captureUnavailableReason: plan.captureUnavailableReason
                    )
                } catch {
                    let message = Self.userFacingMessage(for: error)
                    engine.setFailClosed(reason: message)
                    issue = message
                }
            }

            guard self.rebuilds.current == generation else {
                engine.setFailClosed(reason: "Reconfiguring audio — silence")
                return
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.rebuilds.current == generation else { return }
                self.engine.setSuspended(false)
                self.isReconfiguring = false
                self.lastRebuildFinished = ProcessInfo.processInfo.systemUptime
                self.lastPlanCaptureEnabled = plan.captureEnabled && issue == nil
                self.configurationIssue = issue
                self.applyKeyboardSnapshotToRouter()
            }
        }
        engineQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func healthTick() {
        guard started, !recovery.suspended, !changingNativeDriver else { return }
        if isIdle { return }
        refreshPermissions(allowKeyboardRestart: true)
        if pushToMute && routingEnabled && !keyboardMonitor.isListening { muteAll() }
        let status = engine.status()
        let elapsed = ProcessInfo.processInfo.systemUptime - lastDeviceScan
        let unhealthy = (lastPlanCaptureEnabled && !status.inputHealthy)
            || status.routes.contains { !$0.outputHealthy }
        if RecoveryState.shouldScanDevices(visible: isSettingsWindowVisible,
                                           recovering: unhealthy || !status.phase.isRunning,
                                           elapsed: elapsed),
           refreshDeviceLists(force: false) {
            scheduleRebuild(after: 0)
        } else if !isReconfiguring, routingEnabled {
            let age = ProcessInfo.processInfo.systemUptime - lastRebuildFinished
            let failed: Bool
            if case .failed = status.phase { failed = true } else { failed = false }
            if failed || (status.phase.isRunning && unhealthy) {
                if let delay = RecoveryState.retryDelay(attempt: retryAttempt), age >= delay {
                    retryAttempt += 1
                    if !keyboardMonitor.currentSnapshot.isClean { keyboardMonitor.markUncertain() }
                    scheduleRebuild(after: 0, retry: true)
                }
            } else if status.phase.isRunning && age >= 2 {
                retryAttempt = 0
            }
        }
        refreshStatus(status)
    }

    private func refreshStatus(_ snapshot: RoutingStatus? = nil) {
        let status = isIdle ? RoutingStatus() : (snapshot ?? engine.status())
        if pushToMute && routingEnabled && status.isGloballySuppressed {
            engine.muteAll()
            routingEnabled = false
            persistSettings()
        }
        if routerStatus != status { routerStatus = status }

        guard isSettingsWindowVisible else {
            if inputPeakDisplay != 0 { inputPeakDisplay = 0 }
            if !outputPeaksDisplay.isEmpty { outputPeaksDisplay = [:] }
            return
        }

        let decayedInput = inputPeakDisplay * 0.82
        inputPeakDisplay = status.inputPeak > decayedInput
            ? status.inputPeak
            : (decayedInput < 0.002 ? 0 : decayedInput)

        var peaks: [UUID: Float] = [:]
        for route in status.routes {
            let previous = (outputPeaksDisplay[route.id] ?? 0) * 0.82
            peaks[route.id] = route.renderPeak > previous
                ? route.renderPeak
                : (previous < 0.002 ? 0 : previous)
        }
        outputPeaksDisplay = peaks
    }

    private static func userFacingMessage(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }

    // MARK: - Permissions UI actions

    func performMicrophonePermissionAction() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.refreshPermissions(allowKeyboardRestart: true)
                    self.scheduleRebuild(after: 0)
                    self.refreshStatus()
                }
            }
        default:
            openMicrophoneSettings()
        }
    }

    func openMicrophoneSettings() {
        openSystemSettings(anchor: "Privacy_Microphone")
    }

    func performInputMonitoringAction() {
        if CGPreflightListenEventAccess() {
            if !keyboardMonitor.isRunning {
                startKeyboardMonitor()
            } else {
                openInputMonitoringSettings()
            }
            refreshStatus()
            return
        }

        // macOS may return false immediately without showing a prompt when
        // Input Monitoring was previously denied or the prompt was already
        // answered. In that case, take the user directly to the right System
        // Settings pane instead of leaving the button with no visible effect.
        let requested = CGRequestListenEventAccess()
        if requested || CGPreflightListenEventAccess() {
            lastKeyboardStartAttempt = .distantPast
            refreshPermissions(allowKeyboardRestart: true)
            if CGPreflightListenEventAccess(), !keyboardMonitor.isRunning {
                startKeyboardMonitor()
            }
        } else {
            refreshPermissions(allowKeyboardRestart: true)
            openInputMonitoringSettings()
        }
        refreshStatus()
    }

    func openInputMonitoringSettings() {
        openSystemSettings(anchor: "Privacy_ListenEvent")
    }

    func retryKeyboardMonitor() {
        lastKeyboardStartAttempt = .distantPast
        refreshPermissions(allowKeyboardRestart: true)
        if CGPreflightListenEventAccess(), !keyboardMonitor.isRunning {
            startKeyboardMonitor()
        }
        refreshStatus()
    }

    private func openSystemSettings(anchor: String) {
        // The anchored Privacy & Security URL is the most reliable way to land
        // directly on the requested permission pane across macOS versions.
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        } else if let fallback = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(fallback)
        }
    }

    // MARK: - Launch at login

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            launchAtLoginError = "Could not update Launch at Login: \(error.localizedDescription)"
        }

        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if enabled, status == .requiresApproval {
            launchAtLogin = false
            launchAtLoginError = "Approve MicRouter in System Settings → General → Login Items."
        }
    }

    // MARK: - Native HAL driver

    func refreshNativeDriver() {
        #if SETTINGS_HOST_TESTS
        // Setup appears during the test. Keep its synthetic installation state.
        guard started else { return }
        #endif
        guard !changingNativeDriver else { return }
        driverQueue.async { [weak self] in
            let state = NativeDriver.installedState()
            let bundled = NativeDriver.bundledVersion()
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.changingNativeDriver else { return }
                self.bundledDriverVersion = bundled
                self.nativeDriverState = state
            }
        }
    }

    func manageNativeDriver(_ action: NativeDriver.Action) {
        guard !changingNativeDriver else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(action.rawValue) MicRouter Audio?"
        let effect: String
        switch action {
        case .install:
            effect = "This adds two virtual microphones for all users of this Mac."
        case .repair:
            effect = "This replaces the installed driver with the copy bundled in this app."
        case .uninstall:
            effect = "This removes both MicRouter microphones for all users. Groups keep their selections and stay silent until you choose available devices."
        }
        alert.informativeText = """
        \(effect)

        MicRouter will pause routing and ask macOS for administrator approval to change /Library/Audio/Plug-Ins/HAL/MicRouterAudio.driver.

        Restarting Core Audio will briefly interrupt sound in every app. Finish calls and recordings before continuing.
        """
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "\(action.rawValue) and Restart Audio")
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        changingNativeDriver = true
        isReconfiguring = true
        nativeDriverMessage = "Waiting for administrator approval…"
        rebuilds.advance()
        engineQueue.async { [weak self] in
            guard let self else { return }
            self.engine.stop()
            self.driverQueue.async { [weak self] in
                let result = Result { try NativeDriver.perform(action) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.changingNativeDriver = false
                    switch result {
                    case .success:
                        self.nativeDriverMessage = action == .uninstall
                            ? "Driver removed. If devices remain visible, restart your Mac."
                            : "Driver files installed. Select the matching microphone in each target app."
                    case .failure(let error):
                        self.nativeDriverMessage = error.localizedDescription
                    }
                    self.refreshNativeDriver()
                    guard self.started, !self.recovery.suspended else { return }
                    _ = self.refreshDeviceLists(force: true)
                    self.scheduleRebuild(after: 0)
                }
            }
        }
    }

    // MARK: - Helpers for views

    func routeStatus(for groupID: UUID) -> RouteStatus? {
        routerStatus.routes.first { $0.id == groupID }
    }

    func outputPeak(for groupID: UUID) -> Float {
        outputPeaksDisplay[groupID] ?? 0
    }

    var liveGroups: [RoutingGroup] {
        guard routingEnabled, !routerStatus.isGloballySuppressed else { return [] }
        return groups.filter { routeStatus(for: $0.id)?.isTransmitting == true }
    }

    var activeGroup: RoutingGroup? {
        guard routingEnabled, let id = routerStatus.activeGroupID, !routerStatus.isGloballySuppressed else { return nil }
        return groups.first { $0.id == id }
    }

    var inputDeviceName: String? {
        if let uid = physicalInputUID, let device = inputDevices.first(where: { $0.uid == uid }) {
            return device.displayName
        }
        return nil
    }

    var inputDeviceMissing: Bool {
        guard let uid = physicalInputUID else { return true }
        return !inputDevices.contains { $0.uid == uid && $0.isAlive }
    }

    var virtualDeviceByName: [String: String] {
        Dictionary(uniqueKeysWithValues: virtualDevices.map { ($0.uid, $0.displayName) })
    }

    var virtualDeviceMissingUIDs: Set<String> {
        let alive = Set(virtualDevices.map { $0.uid })
        return Set(groups.compactMap { $0.virtualDeviceUID }).subtracting(alive)
    }
}
