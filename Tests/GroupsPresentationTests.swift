import Foundation

/// Offline regression test for the Groups page presentation logic.
///
/// Compiled directly with `Sources/MicRouter/GroupsPresentation.swift` so it
/// exercises the production decisions used by `GroupsSettingsView` and
/// `GroupCard` without launching the app or touching audio, keyboard,
/// preferences or system settings.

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
struct GroupsPresentationTests {
    static func main() {
        testModeAndCopy()
        testIcons()
        testShortcutBadge()
        testMicrophonePresentation()
        testStatusBothModes()
        testShortcutConflicts()
        testMicrophoneConflicts()
        testAddLimitAndLabels()
        testGroupSummary()
        finish()
    }

    // MARK: - Mode and copy

    private static func testModeAndCopy() {
        expectEqual(GroupsPresentation.mode(pushToMute: false), .pushToTalk, "Push to Talk mode")
        expectEqual(GroupsPresentation.mode(pushToMute: true), .pushToMute, "Push to Mute mode")
        expectEqual(
            GroupsPresentation.Mode.pushToTalk.introText,
            "Hold a shortcut to talk. Release to mute.",
            "Push to Talk Groups intro"
        )
        expectEqual(
            GroupsPresentation.Mode.pushToMute.introText,
            "When live, hold a shortcut to mute its group. Release to transmit again.",
            "Push to Mute Groups intro"
        )
        expectEqual(GroupsPresentation.emptyTitle, "No groups yet", "empty title")
        expectEqual(
            GroupsPresentation.emptyMessage,
            "Create a group to route your microphone to one or more apps.",
            "empty message"
        )
        expectEqual(GroupsPresentation.addGroupTitle, "Add Group", "Add Group title")
        expectEqual(GroupsPresentation.restoreDefaultsTitle, "Restore Default Groups", "Restore title")
        expectEqual(GroupsPresentation.liveConsumersTitle, "Using this mic now", "live consumers title")
        expectEqual(
            GroupsPresentation.liveConsumersCountText(0),
            "No apps using it right now",
            "live consumers zero count"
        )
        expectEqual(
            GroupsPresentation.liveConsumersCountText(1),
            "1 app using it now",
            "live consumers singular count"
        )
        expectEqual(
            GroupsPresentation.liveConsumersCountText(3),
            "3 apps using it now",
            "live consumers plural count"
        )
        expectEqual(
            GroupsPresentation.liveConsumersEmptyMessage(micName: "MicRouter 2"),
            "Choose MicRouter 2 in an app’s microphone settings. It will appear here automatically while it uses this mic.",
            "live consumers empty state with mic name"
        )
        expectEqual(
            GroupsPresentation.liveConsumersEmptyMessage(micName: nil),
            "Select an available virtual mic for this group first. Apps using it will appear here automatically.",
            "live consumers empty state without mic name"
        )
        expectEqual(
            GroupsPresentation.microphoneSubtitle(label: "MicRouter 2", liveAppNames: []),
            "MicRouter 2",
            "microphone subtitle without live apps"
        )
        expectEqual(
            GroupsPresentation.microphoneSubtitle(label: "MicRouter 2", liveAppNames: ["Discord", "  ", "OBS"]),
            "MicRouter 2 · Discord, OBS",
            "microphone subtitle appends live app names"
        )
        expect(
            GroupsPresentation.liveConsumersExplanation.contains("never changes where audio goes"),
            "live consumers explanation stays informational"
        )
        expect(
            GroupsPresentation.liveConsumersExplanation.contains("restricts"),
            "live consumers explanation states it does not restrict listeners"
        )
    }

    // MARK: - Icons

    private static func testIcons() {
        let artwork = GroupsPresentation.icon(
            customIcon: "🎮",
            appBundleIDs: ["com.roblox.roblox", "com.hnc.discord"],
            availableArtworkBundleIDs: ["com.roblox.roblox"]
        )
        expectEqual(artwork.source, .artwork(bundleID: "com.roblox.roblox"), "installed app artwork wins")
        expectEqual(artwork.glyph, "🎮", "custom icon is preserved alongside artwork")
        expectEqual(artwork.artworkBundleID, "com.roblox.roblox", "artwork exposes bundle ID")

        let skipped = GroupsPresentation.icon(
            customIcon: "💬",
            appBundleIDs: ["com.missing.app", "com.hnc.discord"],
            availableArtworkBundleIDs: ["com.hnc.discord"]
        )
        expectEqual(skipped.source, .artwork(bundleID: "com.hnc.discord"), "first available app artwork is chosen")

        let custom = GroupsPresentation.icon(
            customIcon: "  🎙  ",
            appBundleIDs: ["com.roblox.roblox"],
            availableArtworkBundleIDs: []
        )
        expectEqual(custom.source, .customIcon("🎙"), "custom icon falls back when artwork is unavailable")
        expectEqual(custom.glyph, "🎙", "custom glyph is kept")
        expectEqual(custom.artworkBundleID, nil, "custom icon has no artwork bundle")

        let fallback = GroupsPresentation.icon(
            customIcon: "   ",
            appBundleIDs: [],
            availableArtworkBundleIDs: ["com.roblox.roblox"]
        )
        expectEqual(
            fallback.source,
            .fallback(GroupsPresentation.fallbackIcon),
            "blank icon uses the fallback glyph"
        )
        expectEqual(fallback.glyph, GroupsPresentation.fallbackIcon, "fallback glyph text")

        let emptyApps = GroupsPresentation.icon(
            customIcon: "🎮",
            appBundleIDs: [],
            availableArtworkBundleIDs: ["com.roblox.roblox"]
        )
        expectEqual(emptyApps.source, .customIcon("🎮"), "no selected apps keeps custom icon")

        let emptyBundle = GroupsPresentation.icon(
            customIcon: "🎮",
            appBundleIDs: [""],
            availableArtworkBundleIDs: [""]
        )
        expectEqual(emptyBundle.source, .customIcon("🎮"), "empty bundle ID is ignored")
    }

    // MARK: - Shortcut badge

    private static func testShortcutBadge() {
        expectEqual(GroupsPresentation.keycap("Left Option"), "Left Option", "single modifier stays readable")
        expectEqual(GroupsPresentation.keycap("Left Control + Left Option + Left Command + 1"), "L⌃ L⌥ L⌘ 1", "compact numbered shortcut")
        expectEqual(GroupsPresentation.keycap("Right Shift + Left Shift + Space"), "R⇧ L⇧ Space", "mixed sides stay distinct")
        expectEqual(GroupsPresentation.keycap("No shortcut"), "No shortcut", "unassigned shortcut")
        let none = GroupsPresentation.shortcutBadge(nil)
        expectEqual(none.text, "No shortcut", "missing shortcut text")
        expect(!none.isAssigned, "missing shortcut is unassigned")
        expectEqual(none.accessibilityLabel, "No shortcut assigned", "missing shortcut accessibility")

        expect(
            !GroupsPresentation.shortcutBadge("  ").isAssigned,
            "blank shortcut is unassigned"
        )
        expect(
            !GroupsPresentation.shortcutBadge("Not set").isAssigned,
            "invalid recorded shortcut is unassigned"
        )
        expect(
            !GroupsPresentation.shortcutBadge("None").isAssigned,
            "empty modifier shortcut is unassigned"
        )

        let leftOption = GroupsPresentation.shortcutBadge("Left Option")
        expectEqual(leftOption.text, "Left Option", "keycap shortcut text")
        expect(leftOption.isAssigned, "keycap shortcut is assigned")
        expectEqual(leftOption.accessibilityLabel, "Shortcut Left Option", "keycap accessibility label")

        let chord = GroupsPresentation.shortcutBadge("Left Control + Space")
        expectEqual(chord.text, "Left Control + Space", "key combination shortcut badge")
        expect(chord.isAssigned, "key combination shortcut is assigned")
    }

    // MARK: - Virtual microphone

    private static func testMicrophonePresentation() {
        let unassigned = GroupsPresentation.microphone(
            virtualDeviceUID: nil,
            deviceName: nil,
            missingUIDs: []
        )
        expectEqual(unassigned.label, "No virtual mic", "unassigned mic label")
        expectEqual(unassigned.pickerSelection, "", "unassigned mic has no picker selection")
        expect(unassigned.isUnassigned, "unassigned mic is marked unassigned")
        expect(!unassigned.isUnavailable, "unassigned mic is not marked unavailable")
        expect(
            unassigned.detail.contains("Select an available virtual mic"),
            "unassigned mic detail asks for a device"
        )

        let emptyUID = GroupsPresentation.microphone(
            virtualDeviceUID: "",
            deviceName: "MicRouter 1",
            missingUIDs: []
        )
        expect(emptyUID.isUnassigned, "empty saved UID is unassigned")
        expectEqual(emptyUID.pickerSelection, "", "empty saved UID keeps an empty selection")

        let available = GroupsPresentation.microphone(
            virtualDeviceUID: "uid-1",
            deviceName: "MicRouter 1",
            missingUIDs: []
        )
        expectEqual(available.label, "MicRouter 1", "available mic label")
        expectEqual(available.pickerSelection, "uid-1", "available mic stays selected")
        expect(!available.isUnassigned, "available mic is assigned")
        expect(!available.isUnavailable, "available mic is available")
        expect(
            available.detail.contains("MicRouter 1"),
            "available mic detail names the input"
        )

        let missing = GroupsPresentation.microphone(
            virtualDeviceUID: "uid-gone",
            deviceName: nil,
            missingUIDs: ["uid-gone"]
        )
        expectEqual(missing.label, "Missing virtual mic", "missing mic label")
        expectEqual(missing.pickerSelection, "uid-gone", "missing mic keeps its saved UID")
        expect(!missing.isUnassigned, "missing mic is not unassigned")
        expect(missing.isUnavailable, "missing mic is unavailable")
        expect(
            missing.pickerSelection == "uid-gone" && missing.pickerSelection != "uid-1",
            "missing mic never silently substitutes another device"
        )
        expect(
            missing.detail.contains("isn't available"),
            "missing mic detail explains the warning"
        )

        let staleName = GroupsPresentation.microphone(
            virtualDeviceUID: "uid-gone",
            deviceName: nil,
            missingUIDs: []
        )
        expect(staleName.isUnavailable, "assigned UID without a live device is unavailable")
        expectEqual(staleName.pickerSelection, "uid-gone", "missing name keeps saved UID")

        let missingListed = GroupsPresentation.microphone(
            virtualDeviceUID: "uid-gone",
            deviceName: "MicRouter 2",
            missingUIDs: ["uid-gone"]
        )
        expect(missingListed.isUnavailable, "missing UID wins over a stale name")
        expectEqual(missingListed.label, "Missing virtual mic", "missing UID label")
    }

    // MARK: - Status in both modes

    private static func testStatusBothModes() {
        let roblox = GroupsPresentation.GroupSummary(
            name: "Roblox",
            customIcon: "🎮",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-1",
            isEnabled: true
        )

        let disabled = GroupsPresentation.status(.init(
            group: GroupsPresentation.GroupSummary(
                name: "Disabled Group",
                shortcutName: "Right Option",
                virtualDeviceUID: "uid-2",
                isEnabled: false
            ),
            isTransmitting: true,
            pushToMute: false
        ))
        expectEqual(disabled.title, "Disabled", "disabled status title")
        expectEqual(disabled.tone, .disabled, "disabled status tone")
        expect(!disabled.isLive, "disabled group never claims live even with a stale transmitting flag")
        expect(
            disabled.detail.contains("Enable this group"),
            "disabled detail explains how to enable"
        )

        let livePTT = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: true,
            pushToMute: false
        ))
        expectEqual(livePTT.title, "Live", "Push to Talk live title")
        expectEqual(livePTT.tone, .live, "Push to Talk live tone")
        expect(livePTT.isLive, "Push to Talk live flag")
        expectEqual(
            livePTT.detail,
            "Microphone routed here — release the shortcut to mute.",
            "Push to Talk live detail"
        )

        let livePTM = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: true,
            pushToMute: true
        ))
        expectEqual(livePTM.title, "Live", "Push to Mute live title")
        expectEqual(livePTM.tone, .live, "Push to Mute live tone")
        expect(livePTM.isLive, "Push to Mute live flag")
        expectEqual(
            livePTM.detail,
            "Microphone live — hold the shortcut to mute.",
            "Push to Mute live detail"
        )

        let mutedPTT = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: false,
            pushToMute: false
        ))
        expectEqual(mutedPTT.title, "Muted", "Push to Talk muted title")
        expectEqual(mutedPTT.tone, .muted, "Push to Talk muted tone")
        expect(!mutedPTT.isLive, "Push to Talk muted is not live")
        expectEqual(
            mutedPTT.detail,
            "Muted — hold the shortcut to talk.",
            "Push to Talk muted detail"
        )

        let mutedPTM = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: false,
            pushToMute: true
        ))
        expectEqual(mutedPTM.title, "Muted", "Push to Mute muted title")
        expectEqual(mutedPTM.tone, .muted, "Push to Mute muted tone")
        expect(!mutedPTM.isLive, "Push to Mute muted is not live")
        expectEqual(
            mutedPTM.detail,
            "Muted — release the shortcut to transmit.",
            "Push to Mute muted detail"
        )
        expect(mutedPTT.detail != mutedPTM.detail, "both modes have distinct muted guidance")

        let missingAssignment = GroupsPresentation.status(.init(
            group: GroupsPresentation.GroupSummary(
                name: "Roblox",
                virtualDeviceUID: nil,
                isEnabled: true
            ),
            pushToMute: false
        ))
        expectEqual(missingAssignment.title, "Muted", "missing assignment stays muted")
        expectEqual(missingAssignment.tone, .warning, "missing assignment warns")
        expect(
            missingAssignment.detail.contains("choose a virtual microphone"),
            "missing assignment detail asks for a mic instead of substituting"
        )
        expect(!missingAssignment.isLive, "missing assignment is never live")

        let unavailable = GroupsPresentation.status(.init(
            group: GroupsPresentation.GroupSummary(
                name: "Roblox",
                virtualDeviceUID: "uid-gone",
                isEnabled: true
            ),
            pushToMute: true,
            missingUIDs: ["uid-gone"]
        ))
        expectEqual(unavailable.title, "Muted", "unavailable mic stays muted")
        expectEqual(unavailable.tone, .warning, "unavailable mic warns")
        expect(
            unavailable.detail.contains("virtual microphone unavailable"),
            "unavailable mic detail"
        )

        let unhealthy = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: false,
            pushToMute: false,
            outputHealthy: false
        ))
        expectEqual(unhealthy.title, "Muted", "unhealthy output stays muted")
        expectEqual(unhealthy.tone, .warning, "unhealthy output warns")
        expect(
            unhealthy.detail.contains("virtual output unavailable"),
            "unhealthy output detail"
        )

        let paused = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: false,
            pushToMute: true,
            routingEnabled: false
        ))
        expectEqual(paused.title, "Muted", "routing-disabled group is muted")
        expectEqual(paused.tone, .muted, "routing-disabled tone")
        expect(paused.detail.contains("routing paused"), "routing-disabled detail")

        let suppressed = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: false,
            pushToMute: false,
            globallySuppressed: true
        ))
        expectEqual(suppressed.title, "Muted", "globally suppressed group is muted")
        expect(suppressed.detail.contains("routing paused"), "globally suppressed detail")

        let notStarted = GroupsPresentation.status(.init(
            group: roblox,
            isTransmitting: false,
            pushToMute: false,
            hasRoute: false,
            outputHealthy: nil
        ))
        expectEqual(notStarted.title, "Muted", "not started group is muted")
        expectEqual(notStarted.tone, .muted, "not started tone")
        expect(notStarted.detail.contains("not started"), "not started detail")

        let disabledMissing = GroupsPresentation.status(.init(
            group: GroupsPresentation.GroupSummary(
                name: "Disabled",
                virtualDeviceUID: nil,
                isEnabled: false
            ),
            pushToMute: true,
            missingUIDs: ["uid-gone"]
        ))
        expectEqual(disabledMissing.title, "Disabled", "disabled wins over missing assignment")
        expectEqual(disabledMissing.tone, .disabled, "disabled missing assignment tone")
    }

    // MARK: - Shortcut conflicts

    private static func testShortcutConflicts() {
        let enabledID = UUID()
        let otherID = UUID()
        let enabled = GroupsPresentation.GroupSummary(
            id: enabledID,
            name: "Roblox",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-1",
            isEnabled: true
        )
        let duplicate = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Discord",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-2",
            isEnabled: true
        )
        let disabledDuplicate = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Discord",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-2",
            isEnabled: false
        )
        let different = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Discord",
            shortcutName: "Right Option",
            virtualDeviceUID: "uid-2",
            isEnabled: true
        )
        let noShortcut = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Discord",
            shortcutName: nil,
            virtualDeviceUID: "uid-2",
            isEnabled: true
        )

        let enabledConflict = GroupsPresentation.shortcutConflict(for: enabled, in: [enabled, duplicate])
        expectEqual(enabledConflict?.kind, .shortcutConflict, "enabled duplicate shortcut conflicts")
        expect(
            enabledConflict?.message.contains("Discord") == true,
            "shortcut conflict names the other enabled group"
        )
        let reverse = GroupsPresentation.shortcutConflict(for: duplicate, in: [enabled, duplicate])
        expectEqual(reverse?.kind, .shortcutConflict, "duplicate shortcut conflicts for both enabled groups")

        let disabledDoesNotBlock = GroupsPresentation.shortcutConflict(
            for: enabled,
            in: [enabled, disabledDuplicate]
        )
        expectEqual(disabledDoesNotBlock, nil, "disabled duplicate shortcut never blocks enabled route")
        let disabledSide = GroupsPresentation.shortcutConflict(
            for: disabledDuplicate,
            in: [enabled, disabledDuplicate]
        )
        expectEqual(disabledSide, nil, "disabled group has no active inline shortcut conflict")
        let bothDisabled = GroupsPresentation.shortcutConflict(
            for: disabledDuplicate,
            in: [disabledDuplicate, GroupsPresentation.GroupSummary(
                id: UUID(),
                name: "Other",
                shortcutName: "Left Option",
                isEnabled: false
            )]
        )
        expectEqual(bothDisabled, nil, "two disabled duplicate shortcuts do not conflict")

        expectEqual(
            GroupsPresentation.shortcutConflict(for: enabled, in: [enabled, different]),
            nil,
            "distinct enabled shortcuts do not conflict"
        )
        expectEqual(
            GroupsPresentation.shortcutConflict(for: enabled, in: [enabled, noShortcut]),
            nil,
            "missing shortcut does not conflict with an assigned shortcut"
        )
        let twoNil = GroupsPresentation.shortcutConflict(
            for: noShortcut,
            in: [noShortcut, GroupsPresentation.GroupSummary(name: "Other", shortcutName: nil)]
        )
        expectEqual(twoNil, nil, "two missing shortcuts do not conflict")

        let invalidDuplicate = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Legacy",
            shortcutName: "Not set",
            virtualDeviceUID: "uid-2",
            isEnabled: true
        )
        expectEqual(
            GroupsPresentation.shortcutConflict(for: enabled, in: [enabled, invalidDuplicate]),
            nil,
            "invalid stored shortcut does not conflict"
        )

        let third = GroupsPresentation.GroupSummary(
            id: UUID(),
            name: "OBS",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-3",
            isEnabled: true
        )
        let many = GroupsPresentation.shortcutConflict(for: enabled, in: [enabled, duplicate, third])
        expect(many?.message.contains("Discord") == true, "shortcut conflict includes first other owner")
        expect(many?.message.contains("OBS") == true, "shortcut conflict includes all enabled owners")
    }

    // MARK: - Microphone conflicts

    private static func testMicrophoneConflicts() {
        let enabledID = UUID()
        let otherID = UUID()
        let enabled = GroupsPresentation.GroupSummary(
            id: enabledID,
            name: "Roblox",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-1",
            isEnabled: true
        )
        let duplicate = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Discord",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-1",
            isEnabled: true
        )
        let disabledDuplicate = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Discord",
            shortcutName: "Right Option",
            virtualDeviceUID: "uid-1",
            isEnabled: false
        )
        let unique = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Discord",
            shortcutName: "Right Option",
            virtualDeviceUID: "uid-2",
            isEnabled: true
        )
        let unassigned = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "New Group",
            shortcutName: nil,
            virtualDeviceUID: nil,
            isEnabled: true
        )
        let missing = GroupsPresentation.GroupSummary(
            id: otherID,
            name: "Missing",
            shortcutName: nil,
            virtualDeviceUID: "uid-gone",
            isEnabled: true
        )

        let missingEnabled = GroupsPresentation.microphoneConflict(
            for: unassigned,
            in: [unassigned],
            missingUIDs: []
        )
        expectEqual(missingEnabled?.kind, .missingMicrophone, "enabled group needs an assignment")
        expect(
            missingEnabled?.message.contains("routing stays silent") == true,
            "missing assignment warning explains silence"
        )

        let missingDisabled = GroupsPresentation.microphoneConflict(
            for: GroupsPresentation.GroupSummary(
                id: UUID(),
                name: "Disabled",
                virtualDeviceUID: nil,
                isEnabled: false
            ),
            in: [],
            missingUIDs: []
        )
        expectEqual(missingDisabled, nil, "disabled group with no assignment is not a routing conflict")

        let unavailableEnabled = GroupsPresentation.microphoneConflict(
            for: missing,
            in: [missing],
            missingUIDs: ["uid-gone"]
        )
        expectEqual(unavailableEnabled?.kind, .unavailableMicrophone, "enabled missing device is unavailable")
        expect(
            unavailableEnabled?.message.contains("is unavailable") == true,
            "unavailable warning explains the problem"
        )
        let unavailableDisabled = GroupsPresentation.microphoneConflict(
            for: GroupsPresentation.GroupSummary(
                id: UUID(),
                name: "Disabled",
                virtualDeviceUID: "uid-gone",
                isEnabled: false
            ),
            in: [],
            missingUIDs: ["uid-gone"]
        )
        expectEqual(unavailableDisabled, nil, "disabled group with a missing device is not a routing conflict")

        let duplicateConflict = GroupsPresentation.microphoneConflict(
            for: enabled,
            in: [enabled, duplicate],
            missingUIDs: []
        )
        expectEqual(duplicateConflict?.kind, .microphoneConflict, "enabled duplicate mic conflicts")
        expect(
            duplicateConflict?.message.contains("Discord") == true,
            "mic conflict names the other enabled group"
        )
        let reverse = GroupsPresentation.microphoneConflict(
            for: duplicate,
            in: [enabled, duplicate],
            missingUIDs: []
        )
        expectEqual(reverse?.kind, .microphoneConflict, "mic conflict reported for both enabled groups")

        let disabledDoesNotBlock = GroupsPresentation.microphoneConflict(
            for: enabled,
            in: [enabled, disabledDuplicate],
            missingUIDs: []
        )
        expectEqual(disabledDoesNotBlock, nil, "disabled duplicate mic must not block an enabled route")
        let disabledSide = GroupsPresentation.microphoneConflict(
            for: disabledDuplicate,
            in: [enabled, disabledDuplicate],
            missingUIDs: []
        )
        expectEqual(disabledSide, nil, "disabled duplicate group has no active mic conflict")
        let bothDisabled = GroupsPresentation.microphoneConflict(
            for: disabledDuplicate,
            in: [disabledDuplicate, GroupsPresentation.GroupSummary(
                id: UUID(),
                name: "Other Disabled",
                virtualDeviceUID: "uid-1",
                isEnabled: false
            )],
            missingUIDs: []
        )
        expectEqual(bothDisabled, nil, "two disabled groups may keep duplicate savings without conflict")

        let uniqueOK = GroupsPresentation.microphoneConflict(
            for: enabled,
            in: [enabled, unique],
            missingUIDs: []
        )
        expectEqual(uniqueOK, nil, "unique available assignments do not conflict")

        let missingBeatsDuplicate = GroupsPresentation.microphoneConflict(
            for: GroupsPresentation.GroupSummary(
                id: enabledID,
                name: "Roblox",
                virtualDeviceUID: "uid-gone",
                isEnabled: true
            ),
            in: [
                GroupsPresentation.GroupSummary(
                    id: enabledID,
                    name: "Roblox",
                    virtualDeviceUID: "uid-gone",
                    isEnabled: true
                ),
                GroupsPresentation.GroupSummary(
                    id: otherID,
                    name: "Discord",
                    virtualDeviceUID: "uid-gone",
                    isEnabled: true
                )
            ],
            missingUIDs: ["uid-gone"]
        )
        expectEqual(
            missingBeatsDuplicate?.kind,
            .unavailableMicrophone,
            "unavailable device is reported before duplicate ownership like GroupPlan"
        )

        let bothForEnabled = GroupsPresentation.conflicts(
            for: enabled,
            in: [enabled, duplicate],
            missingUIDs: []
        )
        expectEqual(bothForEnabled.map(\.kind), [.shortcutConflict, .microphoneConflict], "conflicts combines inline warnings")

        let noneForDisabled = GroupsPresentation.conflicts(
            for: disabledDuplicate,
            in: [enabled, disabledDuplicate],
            missingUIDs: ["uid-1"]
        )
        expectEqual(noneForDisabled, [], "disabled group has no blocking conflicts")
    }

    // MARK: - Limits and labels

    private static func testAddLimitAndLabels() {
        expect(GroupsPresentation.canAddGroup(groupCount: 0), "can add from empty")
        expect(GroupsPresentation.canAddGroup(groupCount: 7), "can add the eighth group")
        expect(!GroupsPresentation.canAddGroup(groupCount: 8), "eight groups is the limit")
        expect(!GroupsPresentation.canAddGroup(groupCount: 9), "above eight is also blocked")
        expectEqual(
            GroupsPresentation.addGroupHelp(groupCount: 7),
            "Add another shortcut and virtual microphone",
            "add help below the limit"
        )
        expect(
            GroupsPresentation.addGroupHelp(groupCount: 8).contains("limit 8"),
            "add help explains the eight-group limit"
        )
        expectEqual(
            GroupsPresentation.enableSwitchLabel(for: "Roblox"),
            "Enable Roblox",
            "enable switch accessibility label"
        )
        expectEqual(
            GroupsPresentation.enableSwitchHelp(isEnabled: true),
            "Disable this group (it will not route)",
            "enabled switch help"
        )
        expectEqual(
            GroupsPresentation.enableSwitchHelp(isEnabled: false),
            "Enable this group",
            "disabled switch help"
        )
    }

    // MARK: - Summary

    private static func testGroupSummary() {
        expectEqual(
            GroupsPresentation.GroupSummary(name: "  ").displayName,
            "Unnamed Group",
            "blank group name uses the fallback display name"
        )
        expectEqual(
            GroupsPresentation.GroupSummary(name: "  Roblox  ").displayName,
            "Roblox",
            "group display name is trimmed"
        )
        let summary = GroupsPresentation.GroupSummary(
            name: "Roblox",
            customIcon: "🎮",
            shortcutName: "Left Option",
            virtualDeviceUID: "uid-1",
            isEnabled: false,
            appBundleIDs: ["com.roblox.roblox"]
        )
        expectEqual(summary.customIcon, "🎮", "custom icon stays unchanged")
        expectEqual(summary.virtualDeviceUID, "uid-1", "saved device choice stays unchanged")
        expectEqual(summary.appBundleIDs, ["com.roblox.roblox"], "app order stays unchanged")
    }

    // MARK: - Result

    private static func finish() {
        if failures > 0 {
            print("GroupsPresentation: \(failures) failure(s) in \(checks) checks")
            exit(1)
        }
        print("GroupsPresentation: \(checks) checks passed")
    }
}
