import Foundation

/// Offline regression test for the General page presentation logic.
///
/// Compiled directly with `Sources/MicRouter/GeneralPresentation.swift` so it
/// exercises the production decisions used by `GeneralSettingsView` without
/// launching the app or touching audio, keyboard, preferences or system
/// settings.

private var checks = 0
private var failures = 0

private func expect(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(message)")
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL: \(message) — expected \(expected), got \(actual)")
    }
}

@main
struct GeneralPresentationTests {
    static func main() {
        testStatus()
        testEnabledCounts()
        testRoutingActionTitles()
        testRoutingExplanation()
        testIdleVisibility()
        testMicrophone()
        testShortcutFeedback()
        testLevelText()
        finish()
    }

    // MARK: - Status

    private static func testStatus() {
        let ready = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: [],
            routingEnabled: true,
            running: true,
            globallySuppressed: false,
            pushToMute: false
        )
        expectEqual(ready.title, "Ready — hold a shortcut to talk", "ready Push to Talk status")
        expectEqual(ready.tone, .ready, "ready Push to Talk tone")
        expect(!ready.isLive, "ready is not live")

        let live = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: ["Roblox", "Discord"],
            routingEnabled: true,
            running: true,
            globallySuppressed: false,
            pushToMute: false
        )
        expectEqual(live.title, "Live → Roblox, Discord", "live status lists live names in order")
        expectEqual(live.tone, .live, "live tone")
        expect(live.isLive, "live status marks the microphone active")

        let singleLive = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: ["Renamed Group"],
            routingEnabled: true,
            running: true,
            globallySuppressed: false,
            pushToMute: true
        )
        expectEqual(singleLive.title, "Live → Renamed Group", "live status uses the current group name")
        expect(singleLive.isLive, "single live group marks the microphone active")

        let ptmMuted = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: [],
            routingEnabled: true,
            running: true,
            globallySuppressed: false,
            pushToMute: true
        )
        expectEqual(
            ptmMuted.title,
            "All groups muted — release to go live",
            "Push to Mute ready state waits for a held shortcut"
        )
        expectEqual(ptmMuted.tone, .ready, "Push to Mute ready tone")
        expect(!ptmMuted.isLive, "Push to Mute ready state is not live")

        let disabledPTT = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: [],
            routingEnabled: false,
            running: true,
            globallySuppressed: false,
            pushToMute: false
        )
        expectEqual(disabledPTT.title, "All groups muted", "disabled routing status")
        expectEqual(disabledPTT.tone, .muted, "disabled routing tone")

        let disabledPTM = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: [],
            routingEnabled: false,
            running: true,
            globallySuppressed: false,
            pushToMute: true
        )
        expectEqual(disabledPTM.title, "All groups muted", "Push to Mute disabled status")
        expectEqual(disabledPTM.tone, .muted, "Push to Mute disabled tone")
        expect(
            ptmMuted.title != disabledPTM.title,
            "Push to Mute muted and disabled states are distinguishable"
        )

        let suppressed = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: [],
            routingEnabled: true,
            running: true,
            globallySuppressed: true,
            pushToMute: false
        )
        expectEqual(suppressed.title, "Fail-safe silence active", "suppressed status")
        expectEqual(suppressed.tone, .warning, "suppressed tone")
        expect(!suppressed.isLive, "suppressed state is never live")

        let unavailable = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: [],
            routingEnabled: true,
            running: false,
            globallySuppressed: false,
            pushToMute: false
        )
        expectEqual(unavailable.title, "Audio unavailable", "stopped audio status")
        expectEqual(unavailable.tone, .unavailable, "stopped audio tone")
        expect(!unavailable.isLive, "unavailable state is never live")

        let failed = GeneralPresentation.status(
            isIdle: false,
            liveGroupNames: [],
            routingEnabled: false,
            running: false,
            globallySuppressed: false,
            pushToMute: true
        )
        expectEqual(failed.title, "Audio unavailable", "stopped routing reports unavailable before disabled")

        let idle = GeneralPresentation.status(
            isIdle: true,
            liveGroupNames: ["Roblox"],
            routingEnabled: true,
            running: true,
            globallySuppressed: false,
            pushToMute: true
        )
        expectEqual(idle.title, GeneralPresentation.idleTitle, "idle status")
        expectEqual(idle.tone, .idle, "idle tone")
        expect(!idle.isLive, "idle never claims a live group")
    }

    // MARK: - Counts and actions

    private static func testEnabledCounts() {
        expectEqual(GeneralPresentation.enabledCountText(0), "No groups enabled", "zero enabled groups")
        expectEqual(GeneralPresentation.enabledCountText(1), "1 group enabled", "one enabled group")
        expectEqual(GeneralPresentation.enabledCountText(2), "2 groups enabled", "two enabled groups")
        expectEqual(GeneralPresentation.enabledCountText(8), "8 groups enabled", "maximum enabled groups")
    }

    private static func testRoutingActionTitles() {
        expectEqual(
            GeneralPresentation.routingActionTitle(routingEnabled: true, pushToMute: false),
            "Mute All",
            "Push to Talk enabled action"
        )
        expectEqual(
            GeneralPresentation.routingActionTitle(routingEnabled: true, pushToMute: true),
            "Mute All",
            "Push to Mute enabled action"
        )
        expectEqual(
            GeneralPresentation.routingActionTitle(routingEnabled: false, pushToMute: false),
            "Enable Push to Talk",
            "Push to Talk disabled action"
        )
        expectEqual(
            GeneralPresentation.routingActionTitle(routingEnabled: false, pushToMute: true),
            "Go Live…",
            "Push to Mute disabled action confirms Go Live"
        )
        expectEqual(GeneralPresentation.manageGroupsTitle, "Manage Groups", "Manage Groups action title")
    }

    private static func testRoutingExplanation() {
        expectEqual(
            GeneralPresentation.routingExplanation(pushToMute: false),
            "Hold a shortcut to talk to one group. Release to mute.",
            "Push to Talk explanation"
        )
        expectEqual(
            GeneralPresentation.routingExplanation(pushToMute: true),
            "When live, hold a shortcut to mute its group. Release to transmit again.",
            "Push to Mute explanation"
        )
    }

    // MARK: - Idle

    private static func testIdleVisibility() {
        let idle = GeneralPresentation.visibility(isIdle: true)
        expect(idle.showsStatus, "idle shows status")
        expect(idle.showsManageGroups, "idle offers Manage Groups")
        expect(idle.showsPreferences, "idle offers Preferences")
        expect(!idle.showsMicrophone, "idle hides the microphone controls")
        expect(!idle.showsRouting, "idle hides the routing mode controls")
        expect(!idle.showsShortcutFeedback, "idle hides shortcut feedback")
        expect(!idle.showsRoutingAction, "idle hides the active routing action")

        let active = GeneralPresentation.visibility(isIdle: false)
        expect(active.showsStatus, "active shows status")
        expect(!active.showsManageGroups, "active navigation uses Groups in the sidebar")
        expect(active.showsPreferences, "active shows Preferences")
        expect(active.showsMicrophone, "active shows the microphone card")
        expect(active.showsRouting, "active shows the routing card")
        expect(active.showsShortcutFeedback, "active shows shortcut feedback")
        expect(active.showsRoutingAction, "active shows the routing action")
    }

    // MARK: - Microphone

    private static func testMicrophone() {
        let builtIn = GeneralPresentation.MicrophoneDevice(uid: "builtin", name: "MacBook Microphone")
        let usb = GeneralPresentation.MicrophoneDevice(uid: "usb", name: "USB Microphone")

        let available = GeneralPresentation.microphone(
            savedInputUID: "builtin",
            devices: [builtIn, usb],
            micPermissionAuthorized: true,
            globallySuppressed: false
        )
        expectEqual(available.statusText, "MacBook Microphone · active", "available microphone status")
        expect(!available.isUnavailable, "available microphone is not unavailable")
        expectEqual(available.pickerSelection, "builtin", "saved microphone stays selected")
        expect(!available.showsUnavailableOption, "available microphone has no unavailable option")
        expect(!available.showsNoMicrophonesOption, "devices exist")

        let noSaved = GeneralPresentation.microphone(
            savedInputUID: nil,
            devices: [builtIn, usb],
            micPermissionAuthorized: true,
            globallySuppressed: false
        )
        expect(noSaved.isUnavailable, "missing saved input is unavailable")
        expectEqual(noSaved.statusText, "Selected microphone is unavailable", "missing saved input status")
        expectEqual(noSaved.pickerSelection, "", "missing saved input stays unselected instead of substituting")
        expect(noSaved.pickerSelection != "builtin", "missing saved input never picks the first device")
        expect(!noSaved.showsUnavailableOption, "no saved uid means no unavailable tag")

        let missingSaved = GeneralPresentation.microphone(
            savedInputUID: "disconnected",
            devices: [builtIn, usb],
            micPermissionAuthorized: true,
            globallySuppressed: false
        )
        expect(missingSaved.isUnavailable, "missing saved device is unavailable")
        expectEqual(missingSaved.statusText, "Selected microphone is unavailable", "missing saved device status")
        expectEqual(missingSaved.pickerSelection, "disconnected", "missing saved device remains selected")
        expect(missingSaved.pickerSelection != "builtin", "missing saved device never substitutes another")
        expect(missingSaved.showsUnavailableOption, "missing saved device shows an unavailable option")

        let noDevices = GeneralPresentation.microphone(
            savedInputUID: nil,
            devices: [],
            micPermissionAuthorized: true,
            globallySuppressed: false
        )
        expect(noDevices.isUnavailable, "no devices means unavailable")
        expect(noDevices.showsNoMicrophonesOption, "empty device list shows No microphones")
        expectEqual(noDevices.pickerSelection, "", "empty device list has no selection")

        let permission = GeneralPresentation.microphone(
            savedInputUID: "builtin",
            devices: [builtIn],
            micPermissionAuthorized: false,
            globallySuppressed: false
        )
        expect(!permission.isUnavailable, "saved available microphone is not missing")
        expectEqual(permission.statusText, "Waiting for permission — silent", "permission status")

        let suppressed = GeneralPresentation.microphone(
            savedInputUID: "usb",
            devices: [builtIn, usb],
            micPermissionAuthorized: true,
            globallySuppressed: true
        )
        expect(!suppressed.isUnavailable, "suppressed microphone is still available")
        expectEqual(suppressed.statusText, "USB Microphone", "suppressed microphone names the saved device")

        let dead = GeneralPresentation.MicrophoneDevice(uid: "dead", name: "Unplugged", isAlive: false)
        let deadSaved = GeneralPresentation.microphone(
            savedInputUID: "dead",
            devices: [dead, builtIn],
            micPermissionAuthorized: true,
            globallySuppressed: false
        )
        expect(deadSaved.isUnavailable, "dead saved device is unavailable")
        expectEqual(deadSaved.pickerSelection, "dead", "dead saved device remains selected")
        expectEqual(deadSaved.statusText, "Selected microphone is unavailable", "dead saved device status")
    }

    // MARK: - Shortcut feedback

    private static func testShortcutFeedback() {
        let base = GeneralPresentation.ShortcutFeedbackInput(
            inputMonitoringGranted: true,
            keyboardMonitorRunning: true,
            snapshotAvailable: true,
            snapshotCertain: true,
            snapshotIsClean: true,
            modifierNames: "None",
            pushToMute: false,
            routingEnabled: true,
            mutedGroupNames: [],
            activeGroupShortcut: nil,
            activeGroupName: nil
        )

        var input = base
        expect(GeneralPresentation.visibleShortcutFeedback(base) == nil, "clean keyboard hides shortcut row")
        input.snapshotIsClean = false
        input.modifierNames = "Left Option"
        expect(GeneralPresentation.visibleShortcutFeedback(input) == nil, "partial shortcut stays hidden")
        input = base
        input.inputMonitoringGranted = false
        expectEqual(GeneralPresentation.visibleShortcutFeedback(input), "Input Monitoring needed", "permission issue stays visible")
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "Input Monitoring needed",
            "missing Input Monitoring feedback"
        )

        input = base
        input.keyboardMonitorRunning = false
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "Waiting for event tap",
            "event tap feedback"
        )

        input = base
        input.snapshotAvailable = false
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "Keyboard monitoring unavailable",
            "unavailable keyboard snapshot feedback"
        )

        input = base
        input.snapshotCertain = false
        expectEqual(GeneralPresentation.visibleShortcutFeedback(input), "Uncertain — release all keys", "conditional shortcut feedback")
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "Uncertain — release all keys",
            "uncertain keyboard snapshot feedback"
        )

        input = base
        input.pushToMute = true
        input.mutedGroupNames = ["Roblox"]
        expectEqual(GeneralPresentation.visibleShortcutFeedback(input), "Muted → Roblox", "conditional shortcut feedback")
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "Muted → Roblox",
            "Push to Mute muted names"
        )

        input = base
        input.pushToMute = true
        input.mutedGroupNames = []
        expectEqual(GeneralPresentation.visibleShortcutFeedback(input), nil, "conditional shortcut feedback")
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "None muted",
            "Push to Mute without muted groups"
        )

        input = base
        input.routingEnabled = false
        input.pushToMute = true
        input.mutedGroupNames = ["Roblox"]
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "None pressed",
            "disabled Push to Mute falls back to key state"
        )

        input = base
        input.activeGroupShortcut = "Left Option"
        input.activeGroupName = "Roblox"
        expectEqual(GeneralPresentation.visibleShortcutFeedback(input), "Left Option → Roblox", "conditional shortcut feedback")
        input.snapshotIsClean = false
        input.modifierNames = "Left Option"
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "Left Option → Roblox",
            "active group shortcut feedback"
        )

        input = base
        input.activeGroupShortcut = nil
        input.activeGroupName = "Roblox"
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "— → Roblox",
            "active group without shortcut feedback"
        )

        input = base
        input.snapshotIsClean = false
        input.modifierNames = "Left Option"
        expectEqual(
            GeneralPresentation.shortcutFeedback(input),
            "Left Option",
            "held modifier feedback"
        )

        expectEqual(
            GeneralPresentation.shortcutFeedback(base),
            "None pressed",
            "clean snapshot feedback"
        )
    }

    private static func testLevelText() {
        expectEqual(GeneralPresentation.levelText(0), "−∞ dB", "silent level text")
        expectEqual(GeneralPresentation.levelText(0.0005), "−∞ dB", "quiet threshold level text")
        expect(
            GeneralPresentation.levelText(0.5) != "−∞ dB",
            "audible level reports a dB value"
        )
    }

    // MARK: - Result

    private static func finish() {
        if failures > 0 {
            print("GeneralPresentation: \(failures) failure(s) in \(checks) checks")
            exit(1)
        }
        print("GeneralPresentation: \(checks) checks passed")
    }
}
