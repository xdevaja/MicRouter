import Foundation
import AudioToolbox
@testable import MicRouterCore

struct RouteGateTests {
    private let ids = [UUID(), UUID()]

    private func graph(_ mode: ShortcutResolver.Mode) -> (AudioEngine, [VirtualOutputUnit]) {
        let resolver = ShortcutResolver(bindings: [
            .init(groupID: ids[0], shortcut: .leftOption),
            .init(groupID: ids[1], shortcut: .rightOption)
        ])
        let engine = AudioEngine(resolver: resolver)
        engine.ring.write([0.9])
        let outputs = engine.prepareOfflineOutputs(ids)
        if mode == .pushToMute {
            engine.selectPushToMute(true)
            engine.updateKeyboard(keys([]))
            expect(engine.armPushToMute())
        }
        return (engine, outputs)
    }

    private func keys(_ modifiers: ModifierSet) -> KeyboardSnapshot {
        KeyboardSnapshot(modifiers: modifiers, isCertain: true, isAvailable: true)
    }

    private func check(_ unit: VirtualOutputUnit, _ expected: Float, frames: Int = 64,
                       capacity: Int = 64, file: StaticString = #fileID, line: UInt = #line) {
        var samples = [Float](repeating: -1, count: max(frames, capacity) + 1)
        samples.withUnsafeMutableBytes { storage in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(capacity * 4), mData: storage.baseAddress))
            var flags = AudioUnitRenderActionFlags()
            _ = unit.render(actionFlags: &flags, frameCount: UInt32(frames), ioData: &list)
        }
        expect(samples.prefix(capacity).allSatisfy { $0.bitPattern == expected.bitPattern },
               "Unexpected samples, expected \(expected)", file: file, line: line)
        expect(samples.dropFirst(capacity).allSatisfy { $0 == -1 }, "Overwrote guard", file: file, line: line)
    }

    func simultaneousReaders() {
        let (engine, units) = graph(.pushToMute)
        let a = units[0], b = units[1]
        engine.updateKeyboard(keys([]))
        expectEqual(engine.activeGroupIDsSnapshot(), ids)
        expectEqual(engine.status().routes.map(\.isTransmitting), [true, true])
        expect(engine.activeGroupIDSnapshot() == nil)
        check(a, 0)
        check(b, 0)
        engine.ring.write(Array(repeating: 0.25, count: 1024))
        check(a, 0.25)
        check(b, 0.25)

        // A never renders during this mute. Only A must discard its history.
        engine.updateKeyboard(keys(.leftOption))
        engine.ring.write(Array(repeating: -0.5, count: 512))
        engine.updateKeyboard(keys([]))
        check(a, 0)
        check(b, 0.25)
        engine.ring.write(Array(repeating: 0.5, count: 1024))
        check(a, 0.5)
        engine.updateKeyboard(keys(.rightOption))
        check(a, 0.5)
        check(b, 0)
        engine.updateKeyboard(keys([.leftOption, .rightOption]))
        check(a, 0)
        check(b, 0)
    }

    func failClosed() {
        let (engine, units) = graph(.pushToMute)
        engine.updateKeyboard(keys([]))
        for unit in units { check(unit, 0) }
        engine.ring.write(Array(repeating: 0.5, count: 768))
        for unit in units { check(unit, 0.5) }
        engine.ring.reportInputError()
        engine.ring.write(Array(repeating: 0.25, count: 768))
        for unit in units { check(unit, 0) }
        engine.updateKeyboard(.unavailable)
        engine.ring.write(Array(repeating: 0.5, count: 768))
        for unit in units { check(unit, 0) }
        engine.updateKeyboard(keys([]))
        engine.setRoutingEnabled(false)
        expect(engine.activeGroupIDsSnapshot().isEmpty)
        engine.setRoutingEnabled(true)
        expect(engine.activeGroupIDsSnapshot().isEmpty)
        expect(engine.armPushToMute())
        for unit in units { check(unit, 0) }
        engine.ring.write(Array(repeating: 0.5, count: 768))
        check(units[1], 0.5)
        check(units[0], 0, capacity: 16)
        expect(engine.status().isGloballySuppressed)
        engine.updateKeyboard(keys([]))
        check(units[1], 0)
        expect(engine.activeGroupIDsSnapshot().isEmpty)
    }

    func confirmationRequired() {
        let (engine, _) = graph(.pushToTalk)
        engine.selectPushToMute(true)
        expect(!engine.armPushToMute())
        engine.updateKeyboard(keys(.leftOption))
        expect(!engine.armPushToMute())
        engine.updateKeyboard(keys([]))
        expect(engine.activeGroupIDsSnapshot().isEmpty)
        expect(engine.armPushToMute())
        expectEqual(engine.activeGroupIDsSnapshot(), ids)
        engine.updateKeyboard(.unavailable)
        engine.updateKeyboard(keys([]))
        expect(engine.activeGroupIDsSnapshot().isEmpty)
        expect(engine.armPushToMute())
        engine.muteAll()
        engine.updateKeyboard(keys(.rightOption))
        expect(engine.activeGroupIDsSnapshot().isEmpty)
        engine.updateKeyboard(keys([]))
        engine.resolver.update(bindings: ids.map { .init(groupID: $0, shortcut: .leftOption) })
        expect(!engine.armPushToMute())
        engine.selectPushToMute(false)
        expect(!engine.armPushToMute())
        expect(engine.activeGroupIDsSnapshot().isEmpty)

        let suite = "MicRouterTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        var settings = store.load()
        expect(settings.pushToMute != true)
        settings.pushToMute = true
        settings.routingEnabled = true
        store.save(settings)
        let loaded = PreferencesStore(defaults: defaults).load()
        expect(loaded.pushToMute == true && !loaded.routingEnabled)
        expectEqual(loaded.groups, settings.groups)
    }

    func rapidTransitions() {
        let (engine, units) = graph(.pushToMute)
        engine.updateKeyboard(keys([]))
        for unit in units { check(unit, 0) }
        // Keep B open while repeatedly muting A within a single render
        // interval, including after the ring wraps. No stale A samples.
        for _ in 0..<64 {
            engine.updateKeyboard(keys(.leftOption))
            engine.ring.write(Array(repeating: -0.5, count: 128))
            engine.updateKeyboard(keys([]))
            check(units[0], 0)
            engine.ring.write(Array(repeating: 0.5, count: 512))
            check(units[0], 0.5)
            expect(units[1].reader.isPrimed)
        }
        check(units[1], 0, frames: 8193, capacity: 8193)
        expect(!units[1].isHealthy)
        check(units[0], 0)
    }

    func pushToTalkRegression() {
        let (engine, units) = graph(.pushToTalk)
        engine.updateKeyboard(keys(.leftOption))
        check(units[0], 0)
        engine.ring.write(Array(repeating: 0.5, count: 768))
        check(units[0], 0.5)
        check(units[1], 0)
        engine.updateKeyboard(keys([]))
        engine.updateKeyboard(keys(.leftOption))
        check(units[0], 0)
        engine.ring.write(Array(repeating: 0.25, count: 768))
        check(units[0], 0.25)
        engine.setSuspended(true)
        engine.updateKeyboard(keys(.rightOption))
        for unit in units { check(unit, 0) }
        expect(engine.activeGroupIDsSnapshot().isEmpty)
    }
}
