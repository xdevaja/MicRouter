import Foundation
import CoreAudio
@testable import MicRouterCore

struct PreferencesAndDeviceTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "MicRouterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func legacyProfilesBecomeGroups() throws {
        let defaults = makeDefaults()
        let store = PreferencesStore(defaults: defaults)
        defer { store.reset() }
        // Frozen v1 settings, independent of the current encoder.
        let data = Data("""
        {"version":1,"routingEnabled":false,"physicalInputUID":"studio",
         "previousRoutes":{"roblox":"old-a","discord":"old-b"},
         "profiles":[
           {"id":"22222222-2222-4222-8222-222222222222","name":"Friends","icon":"💬",
            "virtualDeviceUID":"com.microuter.microphone.2","isEnabled":false},
           {"id":"33333333-3333-4333-8333-333333333333","name":"Custom","icon":"X",
            "virtualDeviceUID":"extra","shortcut":{"modifiers":32,"keyCode":8},"isEnabled":true},
           {"id":"11111111-1111-4111-8111-111111111111","name":"Games","icon":"🎮",
            "virtualDeviceUID":"com.microuter.microphone.1","shortcut":{"modifiers":32},"isEnabled":true}
         ]}
        """.utf8)
        defaults.set(data, forKey: store.key)
        defaults.set(false, forKey: store.key + ".showProfileIcon")
        let settings = store.load()
        expect(!store.showGroupIcon)
        expectEqual(settings.groups.map(\.name), ["Friends", "Custom", "Games"])
        expectEqual(settings.groups.first?.id, AppSettings.discordGroupID)
        expectEqual(settings.groups.last?.id, AppSettings.robloxGroupID)
        expectEqual(settings.groups.map(\.shortcut), [nil, KeyShortcut(modifiers: .leftOption, keyCode: 8), .leftOption])
        expectEqual(settings.groups.map(\.isEnabled), [false, true, true])
        expect(!settings.routingEnabled)
        expectEqual(settings.physicalInputUID, "studio")
        store.save(settings)
        expectEqual(PreferencesStore(defaults: defaults).load(), settings)
        let original = try JSONSerialization.jsonObject(with: data) as? NSDictionary
        let saved = try JSONSerialization.jsonObject(with: defaults.data(forKey: store.key) ?? Data()) as? NSDictionary
        expect(original != nil && original == saved)
    }

    func defaultsMatchRequestedGroups() {
        let settings = AppSettings()
        expect(settings.routingEnabled)
        expect(settings.groups.count == 2)

        let roblox = settings.groups[0]
        expect(roblox.name == "Roblox")
        expect(roblox.icon == "🎮")
        expect(roblox.shortcut == .leftOption)
        expect(roblox.isEnabled)

        let discord = settings.groups[1]
        expect(discord.name == "Discord")
        expect(discord.icon == "💬")
        expect(discord.shortcut == .rightOption)
        expect(discord.isEnabled)
    }

    func temporarySessionPreservesPreferences() {
        let defaults = makeDefaults()
        let saved = PreferencesStore(defaults: defaults)
        var original = AppSettings()
        original.groups[0].name = "Existing"
        saved.save(original)
        let bytes = defaults.data(forKey: saved.key)
        let temporary = PreferencesStore(temporary: AppSettings(), defaults: defaults)
        var changed = temporary.load()
        changed.groups[0].virtualDeviceUID = "com.microuter.microphone.1"
        temporary.save(changed)
        expectEqual(temporary.load(), changed)
        expectEqual(defaults.data(forKey: saved.key), bytes)
        temporary.reset()
        expectEqual(temporary.load(), AppSettings())
        expectEqual(saved.load(), original)
        saved.reset()
        temporary.save(changed)
        expect(defaults.data(forKey: saved.key) == nil)
    }

    func preferencesRoundTrip() {
        let defaults = makeDefaults()
        let store = PreferencesStore(defaults: defaults)
        var settings = AppSettings()
        settings.physicalInputUID = "mic-uid"
        settings.routingEnabled = false
        settings.groups[0].name = "Game Voice"
        settings.groups[0].icon = "🕹️"
        settings.groups[0].shortcut = KeyShortcut(modifiers: [.leftCommand, .leftShift], keyCode: 40)
        settings.groups[0].virtualDeviceUID = "BlackHole2ch_UID"
        settings.groups[1].name = "Team Voice"
        settings.groups[1].virtualDeviceUID = "com.microuter.microphone.2"
        settings.groups[1].isEnabled = false
        settings.groups.append(RoutingGroup(name: "Extra", icon: "➕", shortcut: nil, virtualDeviceUID: "BlackHole64ch_UID"))

        store.save(settings)
        let loaded = store.load()
        expect(loaded == settings)
        expect(loaded.groups[0].shortcut?.keyCode == 40)
        expect(loaded.groups[0].shortcut?.modifiers == [.leftCommand, .leftShift])
        expect(loaded.groups[2].name == "Extra")
    }

    func corruptOrFuturePreferencesFallBackToSafeDefaults() {
        let defaults = makeDefaults()
        let store = PreferencesStore(defaults: defaults)
        defaults.set(Data("not-json".utf8), forKey: store.key)
        expect(store.load() == AppSettings())

        let future = AppSettings(version: 99, groups: [])
        if let data = try? JSONEncoder().encode(future) {
            defaults.set(data, forKey: store.key)
        }
        expect(store.load() == AppSettings())
    }

    func invalidShortcutsAreSanitizedOnLoadAndSave() {
        let defaults = makeDefaults()
        let store = PreferencesStore(defaults: defaults)
        var settings = AppSettings()
        settings.groups[0].shortcut = KeyShortcut(modifiers: [], keyCode: nil)
        settings.groups[0].icon = "   "
        store.save(settings)
        let loaded = store.load()
        expect(loaded.groups[0].shortcut == nil)
        expect(loaded.groups[0].icon == "🎙️")
    }

    private func device(
        uid: String,
        name: String,
        input: Int,
        output: Int,
        alive: Bool = true,
        manufacturer: String = "Test",
        transportType: UInt32 = 0
    ) -> AudioDeviceInfo {
        AudioDeviceInfo(
            id: AudioDeviceID(abs(uid.hashValue) % 100_000 + 1),
            uid: uid,
            name: name,
            manufacturer: manufacturer,
            inputChannels: input,
            outputChannels: output,
            nominalSampleRate: 48_000,
            isAlive: alive,
            transportType: transportType,
            isHidden: false
        )
    }

    func virtualDeviceFilteringAndOrdering() {
        let two = device(uid: "BlackHole2ch_UID", name: "BlackHole 2ch", input: 2, output: 2)
        let sixteen = device(uid: "BlackHole16ch_UID", name: "BlackHole 16ch", input: 16, output: 16)
        let sixtyFour = device(uid: "BlackHole64ch_UID", name: "BlackHole 64ch", input: 64, output: 64)
        let speaker = device(uid: "BuiltInSpeakerDevice", name: "Mac mini Speakers", input: 0, output: 2)
        let mic = device(uid: "BuiltInHeadphoneInputDevice", name: "External Microphone", input: 1, output: 0)
        let usbMic = device(uid: "USB:Noir", name: "Noir Voix", input: 1, output: 0)
        let dead = device(uid: "BlackHole16ch_UID", name: "BlackHole 16ch", input: 16, output: 16, alive: false)
        let all = [sixtyFour, sixteen, speaker, mic, two, usbMic, dead]

        let physical = CoreAudioDevices.physicalInputDevices(from: all)
        expect(physical.map(\.uid) == ["BuiltInHeadphoneInputDevice", "USB:Noir"])

        let virtual = CoreAudioDevices.virtualOutputDevices(from: all)
        expect(virtual.map(\.uid) == ["BlackHole2ch_UID", "BlackHole16ch_UID", "BlackHole64ch_UID"])

        // BlackHole 2ch and 16ch are separately selectable devices.
        expect(two.id != sixteen.id)
        expect(two.uid != sixteen.uid)
        expect(two.isVirtualLoopback)
        expect(sixteen.isVirtualLoopback)
        expect(!speaker.isVirtualLoopback)
        expect(!usbMic.isVirtualLoopback)
    }

    func singleVirtualDeviceDoesNotSatisfyTwoGroups() {
        let two = device(uid: "BlackHole2ch_UID", name: "BlackHole 2ch", input: 2, output: 2)
        var groups = AppSettings.defaultGroups
        CoreAudioDevices.assignDefaultVirtualDevices(to: &groups, available: [two])
        expect(groups[0].virtualDeviceUID == "BlackHole2ch_UID")
        expect(groups[1].virtualDeviceUID == nil)
    }

    func defaultVirtualDeviceAssignment() {
        let two = device(uid: "BlackHole2ch_UID", name: "BlackHole 2ch", input: 2, output: 2)
        let sixteen = device(uid: "BlackHole16ch_UID", name: "BlackHole 16ch", input: 16, output: 16)
        let sixtyFour = device(uid: "BlackHole64ch_UID", name: "BlackHole 64ch", input: 64, output: 64)
        let available = [two, sixteen, sixtyFour]

        var groups = AppSettings.defaultGroups
        CoreAudioDevices.assignDefaultVirtualDevices(to: &groups, available: available)
        expect(groups[0].virtualDeviceUID == "BlackHole2ch_UID")
        expect(groups[1].virtualDeviceUID == "BlackHole16ch_UID")

        // Adding a third group after the first two are assigned picks the next free device.
        groups.append(RoutingGroup(name: "Extra", icon: "➕", shortcut: nil))
        CoreAudioDevices.assignDefaultVirtualDevices(to: &groups, available: available)
        expect(groups[2].virtualDeviceUID == "BlackHole64ch_UID")

        // Explicit user selections are never overwritten.
        groups[0].virtualDeviceUID = "BlackHole64ch_UID"
        groups[1].virtualDeviceUID = "BlackHole2ch_UID"
        groups[2].virtualDeviceUID = nil
        CoreAudioDevices.assignDefaultVirtualDevices(to: &groups, available: available)
        expect(groups[0].virtualDeviceUID == "BlackHole64ch_UID")
        expect(groups[1].virtualDeviceUID == "BlackHole2ch_UID")
        expect(groups[2].virtualDeviceUID == "BlackHole16ch_UID")

        // No virtual devices: nothing is assigned or crashed.
        var unassigned = AppSettings.defaultGroups
        CoreAudioDevices.assignDefaultVirtualDevices(to: &unassigned, available: [])
        expect(unassigned[0].virtualDeviceUID == nil)
        expect(unassigned[1].virtualDeviceUID == nil)
    }

    func loopbackAppDevicesAreRecognizedAndMatchedByGroupName() {
        let blackHole = device(uid: "BlackHole2ch_UID", name: "BlackHole 2ch", input: 2, output: 2, manufacturer: "Existential Audio Inc.")
        let robloxMic = device(
            uid: "com.rogueamoeba.Loopback::75B7D8CB",
            name: "Roblox Mic",
            input: 2,
            output: 2,
            manufacturer: "Rogue Amoeba Software, Inc.",
            transportType: kAudioDeviceTransportTypeVirtual
        )
        let discordMic = device(
            uid: "com.rogueamoeba.Loopback::3D4FB200",
            name: "Discord Mic",
            input: 2,
            output: 2,
            manufacturer: "Rogue Amoeba Software, Inc.",
            transportType: kAudioDeviceTransportTypeVirtual
        )

        expect(robloxMic.isLoopbackAppDevice)
        expect(robloxMic.isVirtualLoopback)
        expect(discordMic.isVirtualLoopback)
        expect(!robloxMic.isPhysicalInputCandidate)
        expect(!blackHole.isLoopbackAppDevice)

        let all = [blackHole, robloxMic, discordMic]
        let virtual = CoreAudioDevices.virtualOutputDevices(from: all)
        expect(Set(virtual.map(\.uid)) == Set([blackHole.uid, robloxMic.uid, discordMic.uid]))

        var groups = AppSettings.defaultGroups
        CoreAudioDevices.assignDefaultVirtualDevices(to: &groups, available: all)
        expect(groups[0].virtualDeviceUID == robloxMic.uid, "Roblox should pick its name-matched Loopback device first")
        expect(groups[1].virtualDeviceUID == discordMic.uid, "Discord should pick its name-matched Loopback device first")
    }
}
