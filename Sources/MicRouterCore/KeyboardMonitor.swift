import Foundation
import CoreGraphics

/// Global, listen-only keyboard monitor.
///
/// A `CGEvent` tap runs on a dedicated run loop and never consumes or rewrites
/// events (`listenOnly`). Left/right side information is read from the
/// device-dependent modifier bits in `event.flags`, and ordinary keys are
/// tracked by virtual key code. Any tap timeout, user-input disable, or
/// permission loss marks the snapshot uncertain/unavailable so routing fails
/// closed until a clean state is observed.
public final class KeyboardMonitor: @unchecked Sendable {
    public typealias SnapshotHandler = (KeyboardSnapshot) -> Void

    private let lock = NSLock()
    private var snapshot = KeyboardSnapshot.unavailable
    private var handler: SnapshotHandler?
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var monitorThread: Thread?
    private var isStarted = false
    private var stopSemaphore: DispatchSemaphore?

    public init() {}

    deinit {
        stop()
    }

    /// A clean event stream alone cannot identify ordinary keys held before
    /// the tap started. Require a physical release before opening microphones.
    public static func hardwareKeysReleased() -> Bool {
        let flags = CGEventSource.flagsState(.hidSystemState).rawValue
        guard ModifierSet(cgFlagsRawValue: flags).isEmpty else { return false }
        return !(0..<128).contains { CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0)) }
    }

    public var currentSnapshot: KeyboardSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    public var isListening: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard isStarted, let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isStarted && tap != nil
    }

    public func setSnapshotHandler(_ handler: SnapshotHandler?) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    /// Start the listen-only event tap. Returns false if Input Monitoring
    /// permission is missing or the tap could not be created.
    @discardableResult
    public func start() -> Bool {
        lock.lock()
        if isStarted {
            let running = tap != nil
            lock.unlock()
            return running
        }
        lock.unlock()

        guard CGPreflightListenEventAccess() else {
            updateSnapshot(.unavailable)
            return false
        }

        let semaphore = DispatchSemaphore(value: 0)
        let stopSemaphore = DispatchSemaphore(value: 0)

        lock.lock()
        isStarted = true
        self.stopSemaphore = stopSemaphore
        let thread = Thread { [weak self] in
            self?.runEventTap(startupSemaphore: semaphore)
        }
        thread.name = "MicRouter.KeyboardMonitor"
        thread.qualityOfService = .userInteractive
        monitorThread = thread
        lock.unlock()

        thread.start()
        _ = semaphore.wait(timeout: .now() + 2.0)

        lock.lock()
        let running = tap != nil
        if !running {
            isStarted = false
            monitorThread = nil
            self.stopSemaphore = nil
        }
        lock.unlock()

        if !running {
            updateSnapshot(.unavailable)
        }
        return running
    }

    public func stop() {
        lock.lock()
        guard isStarted else {
            lock.unlock()
            return
        }
        isStarted = false
        let tapToDisable = tap
        let runLoopToStop = runLoop
        let thread = monitorThread
        let stopSemaphore = self.stopSemaphore
        monitorThread = nil
        self.stopSemaphore = nil
        tap = nil
        runLoop = nil
        snapshot = .unavailable
        lock.unlock()

        if let tapToDisable {
            CGEvent.tapEnable(tap: tapToDisable, enable: false)
        }
        if let runLoopToStop {
            CFRunLoopPerformBlock(runLoopToStop, CFRunLoopMode.commonModes.rawValue as CFString) {
                CFRunLoopStop(runLoopToStop)
            }
            CFRunLoopWakeUp(runLoopToStop)
        }
        if thread != nil, let stopSemaphore {
            _ = stopSemaphore.wait(timeout: .now() + 1.0)
        }
        notifyHandler()
    }

    /// Call after the app wakes from sleep or after a tap timeout. Routing
    /// stays silent until the next clean (no modifiers, no keys) event.
    public func markUncertain(_ reason: String? = nil) {
        lock.lock()
        let wasAvailable = isStarted && tap != nil
        snapshot = KeyboardSnapshot(
            modifiers: [],
            heldKeyCodes: [],
            isCertain: false,
            isAvailable: wasAvailable
        )
        lock.unlock()
        notifyHandler()
    }

    /// Re-evaluate availability, e.g. after the user grants Input Monitoring
    /// in System Settings. Restarts the tap when necessary.
    @discardableResult
    public func restartIfPermitted() -> Bool {
        let running = isRunning
        if CGPreflightListenEventAccess() {
            if running { return true }
            return start()
        } else {
            if running { stop() }
            updateSnapshot(.unavailable)
            return false
        }
    }

    // MARK: - Event-tap thread

    private func runEventTap(startupSemaphore: DispatchSemaphore) {
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
            | (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let createdTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: micRouterKeyboardCallback,
            userInfo: userInfo
        ) else {
            startupSemaphore.signal()
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdTap, 0)
        let currentRunLoop = CFRunLoopGetCurrent()

        // Seed state from the hardware modifier flags. If any modifier is
        // already down, remain uncertain until a clean release is observed.
        let rawFlags = CGEventSource.flagsState(.hidSystemState).rawValue
        let modifiers = ModifierSet(cgFlagsRawValue: rawFlags)
        let initial = KeyboardSnapshot(
            modifiers: modifiers,
            heldKeyCodes: [],
            isCertain: modifiers.isEmpty,
            isAvailable: true
        )

        lock.lock()
        // stop() may have raced with startup.
        guard isStarted else {
            lock.unlock()
            startupSemaphore.signal()
            return
        }
        tap = createdTap
        runLoop = currentRunLoop
        snapshot = initial
        lock.unlock()

        if let source {
            CFRunLoopAddSource(currentRunLoop, source, .commonModes)
        }
        CGEvent.tapEnable(tap: createdTap, enable: true)

        notifyHandler(initial)
        startupSemaphore.signal()

        CFRunLoopRun()

        // Cleanup after the run loop exits (stop() or failed start).
        CGEvent.tapEnable(tap: createdTap, enable: false)
        if let source {
            CFRunLoopRemoveSource(currentRunLoop, source, .commonModes)
        }

        lock.lock()
        if tap === createdTap {
            tap = nil
            runLoop = nil
        }
        let semaphore = stopSemaphore
        stopSemaphore = nil
        lock.unlock()

        semaphore?.signal()
    }

    fileprivate func handleEvent(type: CGEventType, event: CGEvent) {
        lock.lock()

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // Re-enable the tap, but discard all held-key knowledge. The
            // caller stays silent until a clean state is observed.
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            snapshot = KeyboardSnapshot(
                modifiers: [],
                heldKeyCodes: [],
                isCertain: false,
                isAvailable: tap != nil
            )

        case .flagsChanged:
            let modifiers = ModifierSet(cgFlagsRawValue: event.flags.rawValue)
            snapshot.modifiers = modifiers
            refreshCertaintyLocked()

        case .keyDown:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if !isRepeat {
                snapshot.heldKeyCodes.insert(keyCode)
            }
            snapshot.modifiers = ModifierSet(cgFlagsRawValue: event.flags.rawValue)
            refreshCertaintyLocked()

        case .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            snapshot.heldKeyCodes.remove(keyCode)
            snapshot.modifiers = ModifierSet(cgFlagsRawValue: event.flags.rawValue)
            refreshCertaintyLocked()

        default:
            lock.unlock()
            return
        }

        let newSnapshot = snapshot
        lock.unlock()
        notifyHandler(newSnapshot)
    }

    /// A snapshot becomes trustworthy again only once no modifiers and no
    /// ordinary keys are held.
    private func refreshCertaintyLocked() {
        if snapshot.modifiers.isEmpty && snapshot.heldKeyCodes.isEmpty {
            snapshot.isCertain = true
        } else if !snapshot.isCertain {
            // Still uncertain: keep modifiers current, but do not trust held
            // ordinary keys that may have been pressed before a tap reset.
        }
    }

    private func updateSnapshot(_ newSnapshot: KeyboardSnapshot) {
        lock.lock()
        snapshot = newSnapshot
        lock.unlock()
        notifyHandler()
    }

    private func notifyHandler(_ explicitSnapshot: KeyboardSnapshot? = nil) {
        lock.lock()
        let handler = self.handler
        let current = explicitSnapshot ?? snapshot
        lock.unlock()
        handler?(current)
    }
}

private func micRouterKeyboardCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<KeyboardMonitor>.fromOpaque(refcon).takeUnretainedValue()
    monitor.handleEvent(type: type, event: event)
    // listenOnly taps cannot modify or consume the event; pass it through.
    return Unmanaged.passUnretained(event)
}
