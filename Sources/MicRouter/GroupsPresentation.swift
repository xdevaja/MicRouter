import Foundation

/// Pure presentation decisions shared by `GroupsSettingsView`, `GroupCard` and
/// the offline presentation test. Keep this file free of SwiftUI, AppKit and
/// app state so it can be compiled and exercised directly with `swiftc`.
enum GroupsPresentation {
    static let maxGroups = 8

    static let emptyTitle = "No groups yet"
    static let emptyMessage = "Create a group to route your microphone to one or more apps."
    static let addGroupTitle = "Add Group"
    static let restoreDefaultsTitle = "Restore Default Groups"
    static let restoreDefaultsHelp = "Restore Roblox and Discord with their default MicRouter inputs and Option keys"

    static let liveConsumersTitle = "Using this mic now"
    static let liveConsumersExplanation = "Best-effort read-only detection. Shows apps currently using this virtual mic; never changes where audio goes or restricts other apps using the same mic."

    static func liveConsumersCountText(_ count: Int) -> String {
        switch count {
        case 0: return "No apps using it right now"
        case 1: return "1 app using it now"
        default: return "\(count) apps using it now"
        }
    }

    static func liveConsumersEmptyMessage(micName: String?) -> String {
        if let micName, !micName.isEmpty {
            return "Choose \(micName) in an app’s microphone settings. It will appear here automatically while it uses this mic."
        }
        return "Select an available virtual mic for this group first. Apps using it will appear here automatically."
    }

    static func microphoneSubtitle(label: String, liveAppNames: [String]) -> String {
        let names = liveAppNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !names.isEmpty else { return label }
        return "\(label) · \(names.joined(separator: ", "))"
    }

    static let fallbackIcon = "🎙️"

    // MARK: - Mode

    enum Mode: Equatable {
        case pushToTalk
        case pushToMute

        init(pushToMute: Bool) {
            self = pushToMute ? .pushToMute : .pushToTalk
        }

        var introText: String {
            switch self {
            case .pushToTalk:
                return "Hold a shortcut to talk. Release to mute."
            case .pushToMute:
                return "When live, hold a shortcut to mute its group. Release to transmit again."
            }
        }
    }

    static func mode(pushToMute: Bool) -> Mode {
        Mode(pushToMute: pushToMute)
    }

    // MARK: - Card summary

    /// The small, read-only snapshot the Groups cards need. `customIcon` and
    /// `virtualDeviceUID` are passed through unchanged: presentation never
    /// rewrites saved names, icons, shortcuts or device choices.
    struct GroupSummary: Equatable {
        let id: UUID
        let name: String
        let customIcon: String
        let shortcutName: String?
        let virtualDeviceUID: String?
        let isEnabled: Bool
        let appBundleIDs: [String]

        init(
            id: UUID = UUID(),
            name: String,
            customIcon: String = "",
            shortcutName: String? = nil,
            virtualDeviceUID: String? = nil,
            isEnabled: Bool = true,
            appBundleIDs: [String] = []
        ) {
            self.id = id
            self.name = name
            self.customIcon = customIcon
            self.shortcutName = shortcutName
            self.virtualDeviceUID = virtualDeviceUID
            self.isEnabled = isEnabled
            self.appBundleIDs = appBundleIDs
        }

        var displayName: String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Unnamed Group" : trimmed
        }
    }

    // MARK: - Icon

    enum IconSource: Equatable {
        case artwork(bundleID: String)
        case customIcon(String)
        case fallback(String)
    }

    struct IconPresentation: Equatable {
        let source: IconSource
        /// The custom glyph or fallback, always preserved for the editor and
        /// for use when installed app artwork is not available.
        let glyph: String

        var artworkBundleID: String? {
            if case let .artwork(bundleID) = source { return bundleID }
            return nil
        }
    }

    /// Installed app artwork is display-only and only selected when the caller
    /// reports that its asynchronous lookup completed. The saved custom icon
    /// remains intact and is the fallback.
    static func icon(
        customIcon: String,
        appBundleIDs: [String],
        availableArtworkBundleIDs: Set<String>
    ) -> IconPresentation {
        let custom = normalizedGlyph(customIcon)
        let glyph = custom ?? fallbackIcon
        if let bundleID = appBundleIDs.first(where: {
            !$0.isEmpty && availableArtworkBundleIDs.contains($0)
        }) {
            return IconPresentation(source: .artwork(bundleID: bundleID), glyph: glyph)
        }
        if let custom {
            return IconPresentation(source: .customIcon(custom), glyph: custom)
        }
        return IconPresentation(source: .fallback(fallbackIcon), glyph: fallbackIcon)
    }

    private static func normalizedGlyph(_ icon: String) -> String? {
        let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Shortcut badge

    struct ShortcutBadge: Equatable {
        let text: String
        let isAssigned: Bool
        let accessibilityLabel: String
    }

    static func shortcutBadge(_ shortcutName: String?) -> ShortcutBadge {
        let name = normalizedShortcut(shortcutName)
        guard let name else {
            return ShortcutBadge(
                text: "No shortcut",
                isAssigned: false,
                accessibilityLabel: "No shortcut assigned"
            )
        }
        return ShortcutBadge(
            text: name,
            isAssigned: true,
            accessibilityLabel: "Shortcut \(name)"
        )
    }

    /// Keep side-specific modifiers distinct, including mixed-side chords.
    /// Spoken labels and the editor retain the full names.
    static func keycap(_ shortcut: String) -> String {
        guard shortcut.contains(" + ") else { return shortcut }
        let symbols = ["Left Control": "L⌃", "Right Control": "R⌃",
                       "Left Option": "L⌥", "Right Option": "R⌥",
                       "Left Shift": "L⇧", "Right Shift": "R⇧",
                       "Left Command": "L⌘", "Right Command": "R⌘"]
        return shortcut.components(separatedBy: " + ").map { symbols[$0] ?? $0 }.joined(separator: " ")
    }

    static func normalizedShortcut(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, trimmed != "Not set", trimmed != "None" else { return nil }
        return trimmed
    }

    // MARK: - Virtual microphone

    struct MicrophonePresentation: Equatable {
        /// Compact card label.
        let label: String
        /// Picker selection. Missing saved assignments keep their UID; missing
        /// or unassigned values never substitute another device.
        let pickerSelection: String
        let isUnassigned: Bool
        let isUnavailable: Bool
        let detail: String
    }

    static func microphone(
        virtualDeviceUID: String?,
        deviceName: String?,
        missingUIDs: Set<String>
    ) -> MicrophonePresentation {
        guard let uid = virtualDeviceUID, !uid.isEmpty else {
            return MicrophonePresentation(
                label: "No virtual mic",
                pickerSelection: "",
                isUnassigned: true,
                isUnavailable: false,
                detail: "Select an available virtual mic for this group."
            )
        }
        if missingUIDs.contains(uid) || deviceName == nil {
            return MicrophonePresentation(
                label: "Missing virtual mic",
                pickerSelection: uid,
                isUnassigned: false,
                isUnavailable: true,
                detail: "The selected virtual microphone isn't available. Reconnect it or choose another device; routing stays silent until resolved."
            )
        }
        let name = deviceName ?? uid
        return MicrophonePresentation(
            label: name,
            pickerSelection: uid,
            isUnassigned: false,
            isUnavailable: false,
            detail: "Choose \(name) as the input in every app that should hear this group."
        )
    }

    // MARK: - Status

    enum StatusTone: Equatable {
        case live
        case muted
        case disabled
        case warning
    }

    struct GroupStatus: Equatable {
        let title: String
        let detail: String
        let tone: StatusTone
        let isLive: Bool
    }

    struct StatusInput: Equatable {
        let group: GroupSummary
        let isTransmitting: Bool
        let pushToMute: Bool
        let routingEnabled: Bool
        let globallySuppressed: Bool
        let hasRoute: Bool
        let outputHealthy: Bool?
        let missingUIDs: Set<String>

        init(
            group: GroupSummary,
            isTransmitting: Bool = false,
            pushToMute: Bool = false,
            routingEnabled: Bool = true,
            globallySuppressed: Bool = false,
            hasRoute: Bool = true,
            outputHealthy: Bool? = true,
            missingUIDs: Set<String> = []
        ) {
            self.group = group
            self.isTransmitting = isTransmitting
            self.pushToMute = pushToMute
            self.routingEnabled = routingEnabled
            self.globallySuppressed = globallySuppressed
            self.hasRoute = hasRoute
            self.outputHealthy = outputHealthy
            self.missingUIDs = missingUIDs
        }
    }

    /// Disabled always wins so a disabled group never claims a live route or
    /// blocks enabled groups. Missing assignments produce a muted warning
    /// instead of silently choosing a device.
    static func status(_ input: StatusInput) -> GroupStatus {
        let group = input.group
        if !group.isEnabled {
            return GroupStatus(
                title: "Disabled",
                detail: "Enable this group to route your microphone.",
                tone: .disabled,
                isLive: false
            )
        }
        if input.isTransmitting {
            return GroupStatus(
                title: "Live",
                detail: input.pushToMute
                    ? "Microphone live — hold the shortcut to mute."
                    : "Microphone routed here — release the shortcut to mute.",
                tone: .live,
                isLive: true
            )
        }
        guard let uid = group.virtualDeviceUID, !uid.isEmpty else {
            return GroupStatus(
                title: "Muted",
                detail: "Muted — choose a virtual microphone.",
                tone: .warning,
                isLive: false
            )
        }
        if input.missingUIDs.contains(uid) {
            return GroupStatus(
                title: "Muted",
                detail: "Muted — virtual microphone unavailable.",
                tone: .warning,
                isLive: false
            )
        }
        if let outputHealthy = input.outputHealthy, !outputHealthy {
            return GroupStatus(
                title: "Muted",
                detail: "Muted — virtual output unavailable.",
                tone: .warning,
                isLive: false
            )
        }
        if !input.routingEnabled || input.globallySuppressed {
            return GroupStatus(
                title: "Muted",
                detail: "Muted — routing paused.",
                tone: .muted,
                isLive: false
            )
        }
        if !input.hasRoute {
            return GroupStatus(
                title: "Muted",
                detail: "Muted — virtual stream not started.",
                tone: .muted,
                isLive: false
            )
        }
        return GroupStatus(
            title: "Muted",
            detail: input.pushToMute
                ? "Muted — release the shortcut to transmit."
                : "Muted — hold the shortcut to talk.",
            tone: .muted,
            isLive: false
        )
    }

    // MARK: - Inline conflicts

    struct GroupConflict: Equatable {
        enum Kind: Equatable {
            case shortcutConflict
            case missingMicrophone
            case unavailableMicrophone
            case microphoneConflict
        }

        let kind: Kind
        let message: String
    }

    /// Mirrors `ShortcutResolver`: only enabled groups receive shortcut
    /// bindings, and duplicate active shortcuts are ambiguous and silent.
    static func shortcutConflict(
        for group: GroupSummary,
        in groups: [GroupSummary]
    ) -> GroupConflict? {
        guard group.isEnabled, let shortcut = normalizedShortcut(group.shortcutName) else {
            return nil
        }
        let owners = groups.filter {
            $0.id != group.id && $0.isEnabled && normalizedShortcut($0.shortcutName) == shortcut
        }
        guard !owners.isEmpty else { return nil }
        let names = owners.map(\.displayName).joined(separator: ", ")
        return GroupConflict(
            kind: .shortcutConflict,
            message: "Another enabled group (\(names)) uses this shortcut. Duplicate active shortcuts stay silent until changed."
        )
    }

    /// Mirrors `GroupPlan`: only enabled groups require unique, available
    /// virtual microphones. A disabled duplicate never blocks an enabled route.
    static func microphoneConflict(
        for group: GroupSummary,
        in groups: [GroupSummary],
        missingUIDs: Set<String>
    ) -> GroupConflict? {
        guard group.isEnabled else { return nil }
        guard let uid = group.virtualDeviceUID, !uid.isEmpty else {
            return GroupConflict(
                kind: .missingMicrophone,
                message: "Choose an available virtual microphone; routing stays silent until one is selected."
            )
        }
        if missingUIDs.contains(uid) {
            return GroupConflict(
                kind: .unavailableMicrophone,
                message: "This virtual microphone is unavailable. Reconnect it or choose another device; routing stays silent until resolved."
            )
        }
        let owners = groups.filter {
            $0.id != group.id && $0.isEnabled && $0.virtualDeviceUID == uid
        }
        guard !owners.isEmpty else { return nil }
        let names = owners.map(\.displayName).joined(separator: ", ")
        return GroupConflict(
            kind: .microphoneConflict,
            message: "Another enabled group (\(names)) uses this virtual microphone. Give each enabled group its own device."
        )
    }

    static func conflicts(
        for group: GroupSummary,
        in groups: [GroupSummary],
        missingUIDs: Set<String>
    ) -> [GroupConflict] {
        [
            shortcutConflict(for: group, in: groups),
            microphoneConflict(for: group, in: groups, missingUIDs: missingUIDs)
        ].compactMap { $0 }
    }

    // MARK: - Add Group

    static func canAddGroup(groupCount: Int) -> Bool {
        groupCount < maxGroups
    }

    static func addGroupHelp(groupCount: Int) -> String {
        canAddGroup(groupCount: groupCount)
            ? "Add another shortcut and virtual microphone"
            : "Remove a group before adding another (limit \(maxGroups))."
    }

    static func enableSwitchLabel(for displayName: String) -> String {
        "Enable \(displayName)"
    }

    static func enableSwitchHelp(isEnabled: Bool) -> String {
        isEnabled ? "Disable this group (it will not route)" : "Enable this group"
    }
}
