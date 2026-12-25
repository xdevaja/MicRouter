import CoreAudio
import Foundation
@testable import MicRouterCore

struct NativeDeviceTests {
    private let first = "com.microuter.microphone.1"
    private let second = "com.microuter.microphone.2"

    private func endpoint(_ uid: String, id: AudioDeviceID, writer: Bool = false,
                          alive: Bool = true, rate: Double = 48_000, hidden: Bool? = nil,
                          transport: UInt32 = kAudioDeviceTransportTypeVirtual) -> AudioDeviceInfo {
        AudioDeviceInfo(id: id, uid: uid, name: uid, manufacturer: "Test",
                        inputChannels: writer ? 0 : 2, outputChannels: writer ? 2 : 0,
                        nominalSampleRate: rate, isAlive: alive, transportType: transport,
                        isHidden: hidden ?? writer)
    }

    private func group(_ uid: String) -> AudioRoute {
        AudioRoute(id: UUID(), name: "Test", virtualDeviceUID: uid)
    }

    private var nativeChoices: [AudioDeviceInfo] {
        CoreAudioDevices.virtualOutputDevices(from: [
            endpoint(second, id: 20), endpoint(first, id: 10),
            endpoint(first + ".writer", id: 11, writer: true),
            endpoint(second + ".writer", id: 21, writer: true)
        ])
    }

    func idleAndSingleGroup() {
        let suite = "MicRouterTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        var settings = store.load()
        expectEqual(settings.groups, NativeMigration.defaultGroups)
        settings.groups = []
        settings.physicalInputUID = "keep-me"
        store.save(settings)
        expectEqual(PreferencesStore(defaults: defaults).load(), settings)
        expectEqual(GroupPlan(groups: [], devices: []), .idle)
        var groups = NativeMigration.defaultGroups
        groups[0].isEnabled = false
        groups[1].isEnabled = false
        expectEqual(GroupPlan(groups: groups, devices: []), .idle)
        expectEqual(MenuIndicator(status: RoutingStatus(), groups: groups, enabled: true), .idle)
        groups[0].isEnabled = true
        let expected = AudioRoute(id: groups[0].id, name: groups[0].name, virtualDeviceUID: first)
        expectEqual(GroupPlan(groups: groups, devices: [nativeChoices[0]]), .ready([expected]))
        expect(GroupPlan(groups: groups, devices: [nativeChoices[1]]).issue != nil)
        groups[1].isEnabled = true
        groups[1].virtualDeviceUID = first
        expect(GroupPlan(groups: groups, devices: nativeChoices).issue != nil)
        groups[1].virtualDeviceUID = nil
        expect(GroupPlan(groups: groups, devices: nativeChoices).issue != nil)
        let legacy = endpoint("BlackHole2ch_UID", id: 30, writer: true, hidden: false)
        let devices = [legacy, endpoint(first, id: 10), endpoint(first + ".writer", id: 11, writer: true)]
        expectEqual(CoreAudioDevices.virtualOutputDevices(from: devices).map(\.uid), [first, legacy.uid])
    }

    func firstLaunchPolicy() {
        let suite = "MicRouterTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        let fresh = store.load()
        expectEqual(fresh.groups.map(\.virtualDeviceUID), [first, second])
        expectEqual(fresh.groups.map(\.shortcut), [.leftOption, .rightOption])
        expect(fresh.routingEnabled)
        expect(defaults.object(forKey: store.key) == nil)
        let other = endpoint("BlackHole2ch_UID", id: 30, writer: true, hidden: false)
        let partial = [nativeChoices[0], other]
        expect(CoreAudioDevices.hasMissingEnabledRoute(fresh.groups, available: []))
        expect(CoreAudioDevices.hasMissingEnabledRoute(fresh.groups, available: partial))
        expect(!CoreAudioDevices.hasMissingEnabledRoute(fresh.groups, available: nativeChoices))
        var single = fresh.groups
        single[1].isEnabled = false
        expect(!CoreAudioDevices.hasMissingEnabledRoute(single, available: partial))
        store.save(fresh)
        expectEqual(PreferencesStore(defaults: defaults).load(), fresh)

        var legacy = AppSettings()
        legacy.groups[0].virtualDeviceUID = "BlackHole2ch_UID"
        store.save(legacy)
        expectEqual(store.load(), legacy)
        expect(store.load().groups[1].virtualDeviceUID == nil)
        let temporary = PreferencesStore(temporary: AppSettings(), defaults: defaults)
        expectEqual(temporary.load(), AppSettings())
        defaults.set("invalid", forKey: store.key)
        expect(store.load().groups.allSatisfy { $0.virtualDeviceUID == nil })
        store.reset()
        expectEqual(store.load(), fresh)
    }

    func upgradeAndRestore() throws {
        let suite = "MicRouterTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        let old = ["Loopback_Custom", "BlackHole16ch_UID"]
        let devices = nativeChoices + [endpoint(old[0], id: 30, writer: true, hidden: false),
                                       endpoint(old[1], id: 31, writer: true, hidden: false)]
        var original = AppSettings(physicalInputUID: "USB", routingEnabled: false)
        original.groups[0].name = "Game"
        original.groups[0].shortcut = .rightOption
        original.groups[0].virtualDeviceUID = old[0]
        original.groups[1].virtualDeviceUID = old[1]
        original.groups[1].isEnabled = false
        original.groups.reverse()
        original.groups.append(RoutingGroup(name: "Extra", icon: "X", shortcut: nil, virtualDeviceUID: "extra"))
        // Version 1 data has no rollback field.
        let data = try JSONEncoder().encode(original)
        expect(!String(decoding: data, as: UTF8.self).contains("previousRoutes"))
        defaults.set(data, forKey: store.key)
        var settings = store.load()
        expectEqual(settings, original)
        settings.previousRoutes = NativeMigration.snapshot(settings.groups)
        guard let migrated = NativeMigration.transition(settings.groups, restoring: nil, available: devices) else {
            expect(false, "expected migration")
            return
        }
        expectEqual(migrated.map(\.virtualDeviceUID), [second, first, "extra"])
        settings.groups = migrated
        store.save(settings)
        var reopened = PreferencesStore(defaults: defaults).load()
        expectEqual(reopened, settings)
        expect(NativeMigration.usesNativePair(reopened.groups))
        let backup = reopened.previousRoutes
        expect(NativeMigration.transition(migrated, restoring: backup, available: nativeChoices) == nil)
        var conflict = migrated
        conflict[2].virtualDeviceUID = old[0]
        expect(NativeMigration.transition(conflict, restoring: backup, available: devices) == nil)
        guard let restored = NativeMigration.transition(migrated, restoring: backup, available: devices) else {
            expect(false, "expected rollback")
            return
        }
        reopened.groups = restored
        reopened.previousRoutes = nil
        store.save(reopened)
        expectEqual(store.load(), original)
    }

    func blockedMigration() {
        let groups = AppSettings.defaultGroups
        let extra = RoutingGroup(name: "Extra", icon: "X", shortcut: nil, virtualDeviceUID: first)
        for invalid in [[groups[0]], groups + [extra], groups + [groups[1]]] {
            expect(NativeMigration.transition(invalid, restoring: nil, available: nativeChoices) == nil)
        }
        expect(NativeMigration.transition(groups, restoring: nil, available: [nativeChoices[0]]) == nil)
        let backup = NativeMigration.snapshot(groups)
        guard var pair = NativeMigration.transition(groups, restoring: nil, available: nativeChoices) else {
            expect(false, "expected complete pair")
            return
        }
        expectEqual(NativeMigration.transition(pair, restoring: backup, available: []), groups)
        pair[0].virtualDeviceUID = nil
        expect(!NativeMigration.usesNativePair(pair))
        expect(NativeMigration.transition(pair, restoring: backup, available: nativeChoices) == nil)
    }

    func discovery() {
        let mic1 = endpoint(first, id: 10)
        let mic2 = endpoint(second, id: 20)
        let physical = endpoint("USB", id: 1, transport: kAudioDeviceTransportTypeUSB)
        let other = endpoint("com.example.microphone", id: 2)
        let writers = [endpoint(first + ".writer", id: 11, writer: true),
                       endpoint(second + ".writer", id: 21, writer: true)]
        var requested: [String] = []
        let devices = CoreAudioDevices.routingSnapshot(visible: [mic2, physical, other, mic1]) { uid in
            requested.append(uid)
            return writers.first { $0.uid == uid }
        }
        expectEqual(requested.sorted(), writers.map(\.uid))
        expectEqual(CoreAudioDevices.physicalInputDevices(from: devices), [physical])
        expectEqual(CoreAudioDevices.virtualOutputDevices(from: devices), [mic1, mic2])
        expect(!endpoint(first, id: 3, transport: 0).isPhysicalInputCandidate)
        expect(!endpoint("BlackHole2ch_UID", id: 4, transport: 0).isPhysicalInputCandidate)
        expect(CoreAudioDevices.virtualOutputDevices(from: [mic1, writers[1]]).isEmpty)
    }

    func missingAndInvalidPairs() {
        let mic = endpoint(first, id: 10)
        let uid = first + ".writer"
        let legacy = endpoint("BlackHole2ch_UID", id: 30, writer: true, hidden: false)
        for invalid in [
            endpoint(uid, id: 11, writer: true, alive: false),
            endpoint(uid, id: 11, writer: true, rate: 44_100),
            endpoint(uid, id: 11, writer: true, hidden: false),
            endpoint(uid, id: 11, writer: true, transport: kAudioDeviceTransportTypeUSB),
            endpoint(uid, id: 11), endpoint(uid, id: 10, writer: true),
            endpoint(second + ".writer", id: 21, writer: true)
        ] {
            let devices = [mic, invalid, legacy]
            expectEqual(CoreAudioDevices.virtualOutputDevices(from: devices), [legacy])
            expect((try? CoreAudioDevices.resolveOutputs([group(first)], devices: devices)) == nil)
        }
        let writer = endpoint(uid, id: 11, writer: true)
        for devices in [[mic, legacy], [writer, legacy], [endpoint(first, id: 10, alive: false), writer]] {
            expect((try? CoreAudioDevices.resolveOutputs([group(first)], devices: devices)) == nil)
        }
        expect((try? CoreAudioDevices.resolveOutputs([group(uid)], devices: [mic, writer])) == nil)
    }

    func engineDestinations() throws {
        let a = group(first), b = group(second)
        let devices = [endpoint(first, id: 10), endpoint(second, id: 20),
                       endpoint(first + ".writer", id: 11, writer: true),
                       endpoint(second + ".writer", id: 21, writer: true)]
        let outputs = try CoreAudioDevices.resolveOutputs([b, a], devices: devices)
        expectEqual(outputs.map { $0.writer.id }, [21, 11])
        expectEqual(outputs.map { $0.microphone.uid }, [second, first])
        expect((try? CoreAudioDevices.resolveOutputs([a, group(first)], devices: devices)) == nil)
        expect((try? CoreAudioDevices.resolveOutputs([a, b], devices: Array(devices.dropLast()))) == nil)
        let legacy = endpoint("BlackHole2ch_UID", id: 30, writer: true, hidden: false)
        let mixed = try CoreAudioDevices.resolveOutputs([a, group(legacy.uid)], devices: devices + [legacy])
        expectEqual(mixed.map { $0.writer.id }, [11, 30])
    }

    func invalidGraphsStaySilent() {
        // Each case fails validation before creating any Core Audio units.
        let mic = endpoint(first, id: 10)
        let writer = endpoint(first + ".writer", id: 11, writer: true)
        let other = endpoint(second, id: 20)
        let engine = AudioEngine(deviceSnapshot: { [mic, writer, other] })
        let cases: [(String?, [String], CoreAudioError)] = [
            (first, [first], .noInputChannels(device: first)),
            (nil, [first, second], .deviceNotFound(uid: second)),
            (nil, [first, first], .invalidStreamFormat(
                device: "Virtual outputs", detail: "two groups are assigned the same virtual device"
            ))
        ]
        for (input, routes, expectedError) in cases {
            do {
                try engine.start(inputUID: input, groups: routes.map(group), enabled: true,
                                 captureEnabled: input != nil)
                expect(false, "Invalid graph should have failed before opening audio units")
            } catch {
                expectEqual(error as? CoreAudioError, expectedError)
            }
            let status = engine.status()
            expect(status.isGloballySuppressed)
            expect(status.routes.isEmpty && status.activeGroupID == nil)
            expect(status.phase != .running)
        }
    }

    func preferencesSurviveDisconnect() throws {
        let store = PreferencesStore(defaults: UserDefaults(suiteName: "MicRouterTests.\(UUID())")!)
        var settings = AppSettings()
        settings.groups[0].virtualDeviceUID = first
        settings.groups[1].virtualDeviceUID = "BlackHole2ch_UID"
        store.save(settings)
        var loaded = store.load()
        let backup = endpoint("BlackHole16ch_UID", id: 31, writer: true, hidden: false)
        CoreAudioDevices.assignDefaultVirtualDevices(to: &loaded.groups, available: [backup])
        expectEqual(loaded, settings)
        let mic = endpoint(first, id: 100)
        let writer = endpoint(first + ".writer", id: 101, writer: true)
        let outputs = try CoreAudioDevices.resolveOutputs([group(first)], devices: [mic, writer])
        expectEqual(outputs.first?.writer.id, 101)
        var fresh = AppSettings.defaultGroups
        CoreAudioDevices.assignDefaultVirtualDevices(to: &fresh, available: [mic])
        expect(fresh.allSatisfy { $0.virtualDeviceUID == nil })
    }
}
