import Foundation
@testable import MicRouterCore

struct ShortcutTests {
    private let roblox = UUID()
    private let discord = UUID()

    private func bindings(_ pairs: [(UUID, KeyShortcut?)]) -> [ShortcutResolver.Binding] {
        pairs.map { ShortcutResolver.Binding(groupID: $0.0, shortcut: $0.1) }
    }

    private func snapshot(
        _ modifiers: ModifierSet,
        keys: Set<UInt16> = [],
        certain: Bool = true,
        available: Bool = true
    ) -> KeyboardSnapshot {
        KeyboardSnapshot(modifiers: modifiers, heldKeyCodes: keys, isCertain: certain, isAvailable: available)
    }

    func routeMasks() {
        let routes = [roblox, discord]
        let defaults = bindings([(discord, .rightOption), (roblox, .leftOption)])
        let talk = ShortcutResolver(bindings: defaults)
        let mute = ShortcutResolver(bindings: defaults)
        let cases: [(ModifierSet, UInt8, UInt8)] = [
            ([], 0, 3), (.leftOption, 1, 2), (.rightOption, 2, 1), ([.leftOption, .rightOption], 0, 0)
        ]
        for (keys, talking, unmuted) in cases {
            expectEqual(talk.routeMask(snapshot(keys), order: routes), talking)
            expectEqual(mute.routeMask(snapshot(keys), order: routes, mode: .pushToMute), unmuted)
            expectEqual(mute.routeMask(snapshot(keys.union(.leftShift), keys: [1, 2]), order: routes, mode: .pushToMute), unmuted)
        }
        expectEqual(mute.routeMask(snapshot(.leftOption), order: routes.reversed(), mode: .pushToMute), 1)
        expectEqual(mute.routeMask(.unavailable, order: routes, mode: .pushToMute), 0)
        expectEqual(mute.routeMask(snapshot([], certain: false), order: routes, mode: .pushToMute), 0)
        expectEqual(mute.routeMask(snapshot([]), order: [roblox], mode: .pushToMute), 0)
        expectEqual(mute.routeMask(snapshot([]), order: [discord, discord], mode: .pushToMute), 0)
        mute.setSuppressed(true)
        expectEqual(mute.routeMask(snapshot([]), order: routes, mode: .pushToMute), 0)
        let unsafe: [KeyShortcut?] = [nil, KeyShortcut(modifiers: []), .leftOption,
                                      KeyShortcut(modifiers: ModifierSet(rawValue: 1 << 30)),
                                      KeyShortcut(modifiers: [], keyCode: 58),
                                      KeyShortcut(modifiers: [], keyCode: .max)]
        for invalid in unsafe {
            mute.update(bindings: bindings([(roblox, .leftOption), (discord, invalid)]))
            expectEqual(mute.routeMask(snapshot([]), order: routes, mode: .pushToMute), 0)
        }
        mute.update(bindings: bindings([(roblox, KeyShortcut(modifiers: .leftShift, keyCode: 3)), (discord, .rightOption)]))
        expectEqual(mute.routeMask(snapshot([.leftShift, .leftOption], keys: [3, 5]), order: routes, mode: .pushToMute), 2)
        expectEqual(mute.routeMask(snapshot([.leftShift, .rightOption], keys: [3]), order: routes, mode: .pushToMute), 0)
        let ids = (0..<9).map { _ in UUID() }
        mute.update(bindings: ids.prefix(8).enumerated().map {
            .init(groupID: $0.element, shortcut: KeyShortcut(modifiers: [], keyCode: UInt16($0.offset)))
        })
        expectEqual(mute.routeMask(snapshot([], keys: [7]), order: Array(ids.prefix(8)), mode: .pushToMute), 127)
        expectEqual(mute.routeMask(snapshot([]), order: ids, mode: .pushToMute), 0)
    }

    func defaultFourKeyboardStates() {
        let resolver = ShortcutResolver(bindings: bindings([
            (roblox, .leftOption),
            (discord, .rightOption)
        ]))

        // Left Option only -> Roblox
        expect(resolver.resolve(snapshot(.leftOption)) == roblox)
        // Right Option only -> Discord
        expect(resolver.resolve(snapshot(.rightOption)) == discord)
        // Neither key -> silence
        expect(resolver.resolve(snapshot([])) == nil)
        // Both keys -> silence (exact match required)
        expect(resolver.resolve(snapshot([.leftOption, .rightOption])) == nil)
    }

    func extraModifierOrKeyPreventsFalseActivation() {
        let resolver = ShortcutResolver(bindings: bindings([
            (roblox, .leftOption),
            (discord, .rightOption)
        ]))

        expect(resolver.resolve(snapshot([.leftOption, .leftShift])) == nil)
        expect(resolver.resolve(snapshot([.leftOption, .leftCommand])) == nil)
        expect(resolver.resolve(snapshot([.rightOption, .function])) == nil)
        expect(resolver.resolve(snapshot(.leftOption, keys: [0])) == nil)
        expect(resolver.resolve(snapshot([], keys: [0])) == nil)
    }

    func unknownOrUnavailableKeyboardStateFailsClosed() {
        let resolver = ShortcutResolver(bindings: bindings([
            (roblox, .leftOption),
            (discord, .rightOption)
        ]))

        expect(resolver.resolve(snapshot(.leftOption, certain: false)) == nil)
        expect(resolver.resolve(snapshot(.leftOption, available: false)) == nil)
        expect(resolver.resolve(KeyboardSnapshot.unavailable) == nil)
    }

    func duplicateOrInvalidShortcutsAreSilent() {
        let duplicateResolver = ShortcutResolver(bindings: bindings([
            (roblox, .leftOption),
            (discord, .leftOption)
        ]))
        expect(duplicateResolver.resolve(snapshot(.leftOption)) == nil)
        expect(duplicateResolver.resolve(snapshot(.rightOption)) == nil)

        let invalidResolver = ShortcutResolver(bindings: bindings([
            (roblox, KeyShortcut(modifiers: [], keyCode: nil)),
            (discord, nil)
        ]))
        expect(invalidResolver.resolve(snapshot([])) == nil)
    }

    func keyCombinationShortcutRequiresExactModifiersAndSingleKey() {
        let shortcut = KeyShortcut(modifiers: [.leftCommand, .leftShift], keyCode: 40) // Cmd+Shift+K
        let resolver = ShortcutResolver(bindings: bindings([(roblox, shortcut), (discord, .rightOption)]))

        expect(resolver.resolve(snapshot([.leftCommand, .leftShift], keys: [40])) == roblox)
        expect(resolver.resolve(snapshot([.leftCommand], keys: [40])) == nil)
        expect(resolver.resolve(snapshot([.leftCommand, .leftShift, .leftOption], keys: [40])) == nil)
        expect(resolver.resolve(snapshot([.leftCommand, .leftShift], keys: [40, 37])) == nil)
        expect(resolver.resolve(snapshot([.leftCommand, .leftShift], keys: [])) == nil)

        // Right Command is not Left Command.
        expect(resolver.resolve(snapshot([.rightCommand, .leftShift], keys: [40])) == nil)
    }

    func suppressionDisablesAllShortcuts() {
        let resolver = ShortcutResolver(bindings: bindings([
            (roblox, .leftOption),
            (discord, .rightOption)
        ]))
        resolver.setSuppressed(true)
        expect(resolver.resolve(snapshot(.leftOption)) == nil)
        resolver.setSuppressed(false)
        expect(resolver.resolve(snapshot(.leftOption)) == roblox)
    }

    func modifierOnlyShortcutRequiresNoOrdinaryKey() {
        let resolver = ShortcutResolver(bindings: bindings([
            (roblox, KeyShortcut(modifiers: .rightControl)),
            (discord, KeyShortcut(modifiers: [], keyCode: 3)) // F
        ]))

        expect(resolver.resolve(snapshot(.rightControl)) == roblox)
        expect(resolver.resolve(snapshot(.rightControl, keys: [3])) == nil)
        expect(resolver.resolve(snapshot([], keys: [3])) == discord)
    }

    func modifierSetIgnoresUnrelatedHighFlagBits() {
        // Real flagsChanged events include non-coalesced/device-independent
        // bits. Only side-specific modifier bits should be retained.
        let raw: UInt64 = 0x2000_0000 | 0x0008_0000 | 0x0000_0020
        expect(ModifierSet(cgFlagsRawValue: raw) == .leftOption)
        expect(ModifierSet(cgFlagsRawValue: 0x2000_0000 | 0x0000_0040) == .rightOption)
        expect(ModifierSet(cgFlagsRawValue: 0x2000_0000) == [])
    }
}

struct ShortcutRecordingTests {
    private func clean() -> KeyboardSnapshot {
        KeyboardSnapshot(modifiers: [], heldKeyCodes: [], isCertain: true, isAvailable: true)
    }

    private func mods(_ set: ModifierSet) -> KeyboardSnapshot {
        KeyboardSnapshot(modifiers: set, heldKeyCodes: [], isCertain: true, isAvailable: true)
    }

    private func keys(_ set: Set<UInt16>, modifiers: ModifierSet = []) -> KeyboardSnapshot {
        KeyboardSnapshot(modifiers: modifiers, heldKeyCodes: set, isCertain: true, isAvailable: true)
    }

    func recordsLeftOptionModifierOnly() {
        var state = ShortcutRecordingState()
        expect(state.consume(clean()) == .recording)
        expect(state.consume(mods(.leftOption)) == .recording)
        expect(state.consume(clean()) == .completed(.leftOption))
    }

    func recordsChordOfBothOptionKeys() {
        var state = ShortcutRecordingState()
        expect(state.consume(clean()) == .recording)
        expect(state.consume(mods(.leftOption)) == .recording)
        expect(state.consume(mods([.leftOption, .rightOption])) == .recording)
        expect(state.consume(mods(.leftOption)) == .recording)
        expect(state.consume(clean()) == .completed(KeyShortcut(modifiers: [.leftOption, .rightOption])))
    }

    func recordsKeyCombinationEvenWhenModifiersReleaseFirst() {
        var state = ShortcutRecordingState()
        expect(state.consume(clean()) == .recording)
        expect(state.consume(mods(.leftCommand)) == .recording)
        expect(state.consume(mods([.leftCommand, .leftShift])) == .recording)
        expect(state.consume(keys([40], modifiers: [.leftCommand, .leftShift])) == .recording)
        // Release Shift, then Command, then K.
        expect(state.consume(keys([40], modifiers: .leftCommand)) == .recording)
        expect(state.consume(keys([40], modifiers: [])) == .recording)
        expect(state.consume(clean()) == .completed(KeyShortcut(modifiers: [.leftCommand, .leftShift], keyCode: 40)))
    }

    func pureEscapeCancels() {
        var state = ShortcutRecordingState()
        expect(state.consume(clean()) == .recording)
        expect(state.consume(keys([53])) == .recording)
        expect(state.consume(clean()) == .cancelled)
    }

    func escapeWithModifierIsAValidShortcut() {
        var state = ShortcutRecordingState()
        expect(state.consume(mods(.leftCommand)) == .recording)
        expect(state.consume(keys([53], modifiers: .leftCommand)) == .recording)
        expect(state.consume(clean()) == .completed(KeyShortcut(modifiers: .leftCommand, keyCode: 53)))
    }

    func multipleNonModifierKeysAreRejected() {
        var state = ShortcutRecordingState()
        expect(state.consume(clean()) == .recording)
        expect(state.consume(keys([0, 1])) == .recording)
        expect(state.consume(clean()) == .invalid)
    }

    func uncertainStateDoesNotCommit() {
        var state = ShortcutRecordingState()
        expect(state.consume(clean()) == .recording)
        expect(state.consume(mods(.leftOption)) == .recording)
        let uncertain = KeyboardSnapshot(modifiers: [], heldKeyCodes: [], isCertain: false, isAvailable: true)
        expect(state.consume(uncertain) == .recording)
        expect(state.consume(clean()) == .completed(.leftOption))
    }
}
