import Foundation

/// Display wake does not mean the user has unlocked the session.
public struct RecoveryState {
    public enum Blocker: Hashable { case systemSleep, displaySleep, locked }
    public enum Change { case pause, resume, unchanged }
    private var blockers = Set<Blocker>()
    public var suspended: Bool { !blockers.isEmpty }

    public init() {}

    public mutating func update(_ blocker: Blocker, active: Bool) -> Change {
        let before = suspended
        if active { blockers.insert(blocker) } else { blockers.remove(blocker) }
        guard before != suspended else { return .unchanged }
        return suspended ? .pause : .resume
    }

    /// Bound automatic retries after transient AUHAL initialization failures.
    /// A device notification or explicit refresh starts a new retry sequence.
    public static func retryDelay(attempt: Int) -> TimeInterval? {
        switch attempt {
        case 0: return 2
        case 1: return 4
        case 2: return 8
        default: return nil
        }
    }

    public static func shouldScanDevices(visible: Bool, recovering: Bool, elapsed: TimeInterval) -> Bool {
        visible || recovering || elapsed >= 5
    }
}

/// A delayed wake plan can arrive after a newer device plan has finished.
/// Never touch the newer graph for a request that did not start.
public final class RebuildSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0

    public init() {}

    public var current: UInt64 {
        lock.withLock { generation }
    }

    @discardableResult
    public func advance() -> UInt64 {
        lock.withLock {
            generation &+= 1
            return generation
        }
    }

    public func pending(_ token: UInt64, perform work: @escaping () -> Void) -> DispatchWorkItem {
        DispatchWorkItem { [self] in
            guard current == token else { return }
            work()
        }
    }
}
