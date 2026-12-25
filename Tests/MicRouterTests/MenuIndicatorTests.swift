import Foundation
@testable import MicRouterCore

func menuIndicatorStates() {
    var groups = NativeMigration.defaultGroups
    var status = RoutingStatus(phase: .running, inputHealthy: true)
    func indicator(enabled: Bool = true, pushToMute: Bool = false) -> MenuIndicator {
        MenuIndicator(status: status, groups: groups, enabled: enabled, pushToMute: pushToMute)
    }

    expectEqual(indicator(), .ready)
    expectEqual(indicator(pushToMute: true), .muted("All groups muted"))
    groups[0].name = "Games"
    groups[0].shortcut = .rightOption
    groups.reverse()
    groups.append(RoutingGroup(name: "Studio", icon: "🎧", shortcut: nil))
    let branches: [MenuIndicator.Branch] = [.right, .left, .custom]
    for (group, branch) in zip(groups, branches) {
        status.activeGroupID = group.id
        let active = indicator()
        expectEqual(active, .live(name: group.name, icon: group.icon, branch: branch))
        expectEqual(active.badge(showGroupIcon: false), "")
        expectEqual(active.badge(showGroupIcon: true), group.icon)
        status.inputPeak = 0.6
        expectEqual(indicator(), active)
        expectEqual(indicator(enabled: false), .off)
    }
    status.lastError = "Locked"
    status.isGloballySuppressed = true
    expectEqual(indicator(), .muted("Locked"))
    status.isGloballySuppressed = false
    status.lastError = nil
    status.inputHealthy = false
    expectEqual(indicator(), .muted("Audio unavailable"))
    status.inputHealthy = true
    groups.removeLast()
    expectEqual(indicator(), .muted("Group unavailable"))
    status.phase = .stopped
    expectEqual(indicator(), .muted("Audio unavailable"))

    let chordStatus = RoutingStatus(phase: .running, inputHealthy: true)
    let chord: ModifierSet = [.leftControl, .leftCommand, .leftOption]
    let chordGroups = [
        RoutingGroup(name: "One", icon: "1", shortcut: KeyShortcut(modifiers: chord, keyCode: 18)),
        RoutingGroup(name: "Two", icon: "2", shortcut: KeyShortcut(modifiers: chord, keyCode: 19))
    ]
    expectEqual(MenuIndicator(status: chordStatus, groups: chordGroups, enabled: true), .ready)

    let commandGroups = [
        RoutingGroup(name: "One", icon: "1", shortcut: KeyShortcut(modifiers: [.leftCommand], keyCode: 18))
    ]
    expectEqual(MenuIndicator(status: chordStatus, groups: commandGroups, enabled: true), .ready)

    let keyOnlyGroups = [
        RoutingGroup(name: "One", icon: "1", shortcut: KeyShortcut(modifiers: [], keyCode: 49))
    ]
    expectEqual(MenuIndicator(status: chordStatus, groups: keyOnlyGroups, enabled: true), .ready)

    let disabledGroups = [
        RoutingGroup(name: "One", icon: "1", shortcut: .leftOption, isEnabled: false),
        RoutingGroup(name: "Two", icon: "2", shortcut: KeyShortcut(modifiers: [.leftCommand], keyCode: 18), isEnabled: true)
    ]
    expectEqual(MenuIndicator(status: chordStatus, groups: disabledGroups, enabled: true), .ready)
}


func menuAppearancePersistence() {
    let suite = "MicRouterTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = PreferencesStore(defaults: defaults)
    expect(!store.showGroupIcon)
    store.save(store.load())
    expect(!PreferencesStore(defaults: defaults).showGroupIcon)
    store.reset()
    store.save(AppSettings())
    let original = defaults.data(forKey: store.key)
    expect(store.showGroupIcon)
    store.showGroupIcon = false
    expect(!PreferencesStore(defaults: defaults).showGroupIcon)
    expectEqual(defaults.data(forKey: store.key), original)
    let temporary = PreferencesStore(temporary: AppSettings(), defaults: defaults)
    temporary.showGroupIcon = true
    expect(temporary.showGroupIcon)
    expect(!store.showGroupIcon)
    expectEqual(MenuIndicator.ready.badge(showGroupIcon: true), "")
}

func multiGroupIndicators() {
    let engine = AudioEngine(resolver: ShortcutResolver(bindings: AppSettings.defaultGroups.map {
        .init(groupID: $0.id, shortcut: $0.shortcut)
    }))
    let groups = AppSettings.defaultGroups
    engine.ring.write([0.1])
    _ = engine.prepareOfflineOutputs(groups.map(\.id))
    engine.selectPushToMute(true)
    let clean = KeyboardSnapshot(isCertain: true, isAvailable: true)
    engine.updateKeyboard(clean)
    var status = engine.status()
    expect(status.isGloballySuppressed)
    expect(engine.armPushToMute())
    status = engine.status()
    status.inputHealthy = true // Synthetic graph has no hardware input.
    let both = MenuIndicator(status: status, groups: groups, enabled: true, pushToMute: true)
    expectEqual(both, .multiple(names: ["Roblox", "Discord"], icons: ["🎮", "💬"]))
    expectEqual(both.badge(showGroupIcon: true), "🎮💬")
    expectEqual(both.badge(showGroupIcon: false), "")
    engine.muteAll()
    expectEqual(engine.activeGroupIDsSnapshot(), [])
    expect(engine.status().isGloballySuppressed)
}

func menuShortcutTransitions() {
    var groups = NativeMigration.defaultGroups
    for index in groups.indices { groups[index].id = UUID() }
    let engine = AudioEngine(resolver: ShortcutResolver())
    engine.ring.write([0.1])
    _ = engine.prepareOfflineOutputs(groups.map(\.id))

    func transition(_ modifiers: ModifierSet, keys held: Set<UInt16> = []) -> MenuIndicator {
        let keys = KeyboardSnapshot(modifiers: modifiers, heldKeyCodes: held, isCertain: true, isAvailable: true)
        engine.updateKeyboard(keys, bindings: groups.map { .init(groupID: $0.id, shortcut: $0.shortcut) })
        var status = engine.status()
        status.inputHealthy = true // Synthetic graph has no physical input.
        return MenuIndicator(status: status, groups: groups, enabled: true)
    }

    let left = MenuIndicator.live(name: "Roblox", icon: "🎮", branch: .left)
    let right = MenuIndicator.live(name: "Discord", icon: "💬", branch: .right)
    expectEqual(transition([]), .ready)
    expectEqual(transition(.leftOption), left)
    expectEqual(transition([]), .ready)
    expectEqual(transition(.rightOption), right)
    expectEqual(transition([.leftOption, .rightOption]), .ready)
    expectEqual(transition(.leftOption), left)
    expectEqual(transition([]), .ready)

    let chord: ModifierSet = [.leftControl, .leftCommand, .leftOption]
    groups[0].shortcut = KeyShortcut(modifiers: chord, keyCode: 18)
    groups[1].shortcut = KeyShortcut(modifiers: chord, keyCode: 19)
    groups[1].name = "Chat"
    expectEqual(transition(chord, keys: [18]), left)
    expectEqual(transition(chord), .ready)
    expectEqual(transition(chord, keys: [19]), .live(name: "Chat", icon: "💬", branch: .right))
    expectEqual(transition([]), .ready)
}

func menuDeviceBranches() {
    var groups = AppSettings.defaultGroups
    groups[0].virtualDeviceUID = "com.microuter.microphone.2"
    groups[1].virtualDeviceUID = "com.microuter.microphone.1"

    func check(_ group: RoutingGroup, _ branch: MenuIndicator.Branch) {
        let status = RoutingStatus(phase: .running, inputHealthy: true, activeGroupID: group.id)
        let indicator = MenuIndicator(status: status, groups: groups, enabled: true)
        expectEqual(indicator, .live(name: group.displayName, icon: group.icon, branch: branch))
        expectEqual(MenuIndicator.branch(for: group), branch)
    }

    check(groups[0], .right)
    check(groups[1], .left)
    groups[0].virtualDeviceUID = "legacy-a"
    groups[1].virtualDeviceUID = "legacy-b"
    check(groups[0], .custom)
    check(groups[1], .custom)
    groups[0].virtualDeviceUID = nil
    groups[1].virtualDeviceUID = nil
    check(groups[0], .custom)
    check(groups[1], .custom)

    groups[0].id = UUID()
    groups[1].id = UUID()
    groups[0].virtualDeviceUID = "com.microuter.microphone.1"
    groups[1].virtualDeviceUID = "com.microuter.microphone.2"
    check(groups[0], .left)
    check(groups[1], .right)
    groups[0].virtualDeviceUID = "com.microuter.microphone.2"
    groups[1].virtualDeviceUID = "com.microuter.microphone.1"
    check(groups[0], .right)
    check(groups[1], .left)
}
