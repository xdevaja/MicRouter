import Foundation

/// Default Push to Talk resolves the held keyboard state to at most one group.
///
/// Safety properties:
/// - Unknown/unavailable keyboard state resolves to `nil` (silence).
/// - Matching is exact: holding extra modifiers (for example both Option keys)
///   does not match a single-modifier shortcut.
/// - If more than one group declares the same active shortcut, the shortcut
///   is treated as ambiguous and resolves to `nil`.
public final class ShortcutResolver: @unchecked Sendable {
    public struct Binding: Equatable, Sendable {
        public var groupID: UUID
        public var shortcut: KeyShortcut?

        public init(groupID: UUID, shortcut: KeyShortcut?) {
            self.groupID = groupID
            self.shortcut = shortcut
        }
    }

    private let lock = NSLock()
    private var bindings: [Binding] = []
    private var suppressed = false

    enum Mode { case pushToTalk, pushToMute }
    public init(bindings: [Binding] = []) {
        self.bindings = bindings
    }

    public func update(bindings: [Binding], suppressed: Bool = false) {
        lock.lock()
        self.bindings = bindings
        self.suppressed = suppressed
        lock.unlock()
    }

    public func setSuppressed(_ suppressed: Bool) {
        lock.lock()
        self.suppressed = suppressed
        lock.unlock()
    }

    /// Control thread only. Bit positions belong to the prepared output graph,
    /// independent of binding order. Never invert an ambiguous PTT result.
    func routeMask(_ snapshot: KeyboardSnapshot, order: [UUID], mode: Mode = .pushToTalk) -> UInt8 {
        guard snapshot.isAvailable, snapshot.isCertain, (1...8).contains(order.count),
              Set(order).count == order.count else { return 0 }
        if mode == .pushToTalk {
            guard let id = resolve(snapshot), let slot = order.firstIndex(of: id) else { return 0 }
            return 1 << slot
        }

        lock.lock()
        defer { lock.unlock() }
        guard !suppressed, bindings.count == order.count else { return 0 }
        var seen = Set<KeyShortcut>()
        var mask: UInt8 = 0
        for (slot, id) in order.enumerated() {
            guard let shortcut = bindings.first(where: { $0.groupID == id })?.shortcut,
                  shortcut.isValid, ModifierSet.allKnown.isSuperset(of: shortcut.modifiers),
                  seen.insert(shortcut).inserted else { return 0 }
            // Modifier key codes arrive as flagsChanged, never as ordinary
            // held keys. A saved shortcut using one could leave a route open.
            if let key = shortcut.keyCode, key >= 128 || (54...63).contains(key) { return 0 }
            // Extra keys must never release a held mute.
            let held = snapshot.modifiers.isSuperset(of: shortcut.modifiers)
                && (shortcut.keyCode.map { snapshot.heldKeyCodes.contains($0) } ?? true)
            if !held { mask |= 1 << slot }
        }
        return mask
    }

    public func resolve(_ snapshot: KeyboardSnapshot) -> UUID? {
        guard snapshot.isAvailable, snapshot.isCertain else { return nil }

        lock.lock()
        let bindings = self.bindings
        let suppressed = self.suppressed
        lock.unlock()

        guard !suppressed else { return nil }

        let heldKeys = snapshot.heldKeyCodes
        let modifiers = snapshot.modifiers
        var matches: [UUID] = []

        for binding in bindings {
            guard let shortcut = binding.shortcut, shortcut.isValid else { continue }

            if let keyCode = shortcut.keyCode {
                if heldKeys == [keyCode] && modifiers == shortcut.modifiers {
                    matches.append(binding.groupID)
                }
            } else {
                // Modifier-only shortcuts require no ordinary key to be held
                // and an exact match of the side-specific modifier set.
                if heldKeys.isEmpty && modifiers == shortcut.modifiers {
                    matches.append(binding.groupID)
                }
            }
        }

        return matches.count == 1 ? matches[0] : nil
    }
}

/// Pure state machine used by the shortcut recorder UI. It observes keyboard
/// snapshots and emits a shortcut only after every key has been released, so
/// the final modifier state cannot be lost when a key is released first.
public struct ShortcutRecordingState: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case recording
        case completed(KeyShortcut)
        case cancelled
        case invalid
    }

    private var candidate: KeyShortcut?
    private var sawActivity = false
    private var keyCandidateLocked = false
    private var invalidMultiKey = false

    public init() {}

    public mutating func consume(_ snapshot: KeyboardSnapshot) -> Outcome {
        guard snapshot.isAvailable, snapshot.isCertain else {
            // Keyboard state is unknown; keep waiting for a trustworthy clean
            // release rather than committing a guess.
            return .recording
        }

        if snapshot.isClean {
            guard sawActivity else { return .recording }

            defer { reset() }

            if invalidMultiKey { return .invalid }
            guard let candidate, candidate.isValid else { return .invalid }

            // A plain Escape press cancels recording.
            if candidate.keyCode == 53 && candidate.modifiers.isEmpty {
                return .cancelled
            }
            return .completed(candidate)
        }

        sawActivity = true

        if snapshot.heldKeyCodes.isEmpty {
            // Modifier-only chord: accumulate the union of modifiers seen
            // during this continuous press. A chord such as Option+Shift is
            // recorded correctly even though the snapshot just before the
            // final release contains only the modifier that was released last.
            // Do not overwrite a key combination once its first non-modifier
            // key went down; modifiers may be released before the key itself.
            if !keyCandidateLocked {
                let accumulated = (candidate?.modifiers ?? [])
                    .union(snapshot.modifiers)
                candidate = KeyShortcut(modifiers: accumulated, keyCode: nil)
            }
        } else if !keyCandidateLocked {
            if snapshot.heldKeyCodes.count == 1, let key = snapshot.heldKeyCodes.first {
                candidate = KeyShortcut(modifiers: snapshot.modifiers, keyCode: key)
                keyCandidateLocked = true
            } else {
                invalidMultiKey = true
            }
        } else if snapshot.heldKeyCodes.count > 1 {
            invalidMultiKey = true
        }

        return .recording
    }

    private mutating func reset() {
        candidate = nil
        sawActivity = false
        keyCandidateLocked = false
        invalidMultiKey = false
    }
}
