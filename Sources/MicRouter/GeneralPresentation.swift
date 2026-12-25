import Foundation

/// Pure presentation decisions shared by `GeneralSettingsView` and the offline
/// presentation test. Keep this file free of SwiftUI and app state so it can be
/// compiled and exercised directly with `swiftc`.
enum GeneralPresentation {
    // MARK: - Status

    enum Tone: Equatable {
        case idle
        case live
        case ready
        case muted
        case warning
        case unavailable
    }

    struct Status: Equatable {
        let title: String
        let tone: Tone
        let isLive: Bool
    }

    static let idleTitle = "Routing is idle"
    static let idleMessage = "Add or enable a group to start routing and shortcut monitoring."
    static let manageGroupsTitle = "Manage Groups"

    static func status(
        isIdle: Bool,
        liveGroupNames: [String],
        routingEnabled: Bool,
        running: Bool,
        globallySuppressed: Bool,
        pushToMute: Bool
    ) -> Status {
        if isIdle {
            return Status(title: idleTitle, tone: .idle, isLive: false)
        }
        if !liveGroupNames.isEmpty {
            return Status(
                title: "Live → " + liveGroupNames.joined(separator: ", "),
                tone: .live,
                isLive: true
            )
        }
        if running && !routingEnabled {
            return Status(title: "All groups muted", tone: .muted, isLive: false)
        }
        if running && !globallySuppressed {
            return Status(
                title: pushToMute
                    ? "All groups muted — release to go live"
                    : "Ready — hold a shortcut to talk",
                tone: .ready,
                isLive: false
            )
        }
        if running {
            return Status(title: "Fail-safe silence active", tone: .warning, isLive: false)
        }
        return Status(title: "Audio unavailable", tone: .unavailable, isLive: false)
    }

    static func enabledCountText(_ enabledCount: Int) -> String {
        if enabledCount <= 0 { return "No groups enabled" }
        if enabledCount == 1 { return "1 group enabled" }
        return "\(enabledCount) groups enabled"
    }

    static func routingActionTitle(routingEnabled: Bool, pushToMute: Bool) -> String {
        if routingEnabled { return "Mute All" }
        return pushToMute ? "Go Live…" : "Enable Push to Talk"
    }

    static func routingExplanation(pushToMute: Bool) -> String {
        pushToMute
            ? "When live, hold a shortcut to mute its group. Release to transmit again."
            : "Hold a shortcut to talk to one group. Release to mute."
    }

    // MARK: - Idle visibility

    /// Which General cards and controls belong in the current routing state.
    /// Idle keeps Manage Groups and Preferences reachable without offering
    /// active routing controls.
    struct Visibility: Equatable {
        let showsStatus: Bool
        let showsMicrophone: Bool
        let showsRouting: Bool
        let showsShortcutFeedback: Bool
        let showsPreferences: Bool
        let showsManageGroups: Bool
        let showsRoutingAction: Bool
    }

    static func visibility(isIdle: Bool) -> Visibility {
        Visibility(
            showsStatus: true,
            showsMicrophone: !isIdle,
            showsRouting: !isIdle,
            showsShortcutFeedback: !isIdle,
            showsPreferences: true,
            showsManageGroups: isIdle,
            showsRoutingAction: !isIdle
        )
    }

    // MARK: - Microphone

    struct MicrophoneDevice: Equatable {
        let uid: String
        let name: String
        let isAlive: Bool

        init(uid: String, name: String, isAlive: Bool = true) {
            self.uid = uid
            self.name = name
            self.isAlive = isAlive
        }
    }

    struct MicrophonePresentation: Equatable {
        let statusText: String
        let isUnavailable: Bool
        let pickerSelection: String
        let showsUnavailableOption: Bool
        let showsNoMicrophonesOption: Bool
    }

    /// A missing saved input stays selected as unavailable and is never
    /// silently replaced by another microphone.
    static func microphone(
        savedInputUID: String?,
        devices: [MicrophoneDevice],
        micPermissionAuthorized: Bool,
        globallySuppressed: Bool
    ) -> MicrophonePresentation {
        let unavailable = "Selected microphone is unavailable"
        let savedDevice = savedInputUID.flatMap { uid in
            devices.first { $0.uid == uid && $0.isAlive }
        }
        let pickerSelection = savedInputUID ?? ""
        let showsUnavailableOption = savedInputUID.map { uid in
            !devices.contains { $0.uid == uid }
        } ?? false
        let showsNoMicrophonesOption = devices.isEmpty

        guard let savedDevice else {
            return MicrophonePresentation(
                statusText: unavailable,
                isUnavailable: true,
                pickerSelection: pickerSelection,
                showsUnavailableOption: showsUnavailableOption,
                showsNoMicrophonesOption: showsNoMicrophonesOption
            )
        }

        let statusText: String
        if !micPermissionAuthorized {
            statusText = "Waiting for permission — silent"
        } else if globallySuppressed {
            statusText = savedDevice.name
        } else {
            statusText = "\(savedDevice.name) · active"
        }

        return MicrophonePresentation(
            statusText: statusText,
            isUnavailable: false,
            pickerSelection: pickerSelection,
            showsUnavailableOption: showsUnavailableOption,
            showsNoMicrophonesOption: showsNoMicrophonesOption
        )
    }

    static func levelText(_ level: Float) -> String {
        if level <= 0.0005 { return "−∞ dB" }
        let db = 20 * log10(level)
        return String(format: "%.0f dB", db)
    }

    // MARK: - Shortcut feedback

    struct ShortcutFeedbackInput: Equatable {
        var inputMonitoringGranted: Bool
        var keyboardMonitorRunning: Bool
        var snapshotAvailable: Bool
        var snapshotCertain: Bool
        var snapshotIsClean: Bool
        var modifierNames: String
        var pushToMute: Bool
        var routingEnabled: Bool
        var mutedGroupNames: [String]
        var activeGroupShortcut: String?
        var activeGroupName: String?
    }

    /// Only show a shortcut row for a live shortcut, held mute or keyboard issue.
    static func visibleShortcutFeedback(_ input: ShortcutFeedbackInput) -> String? {
        if input.inputMonitoringGranted && input.keyboardMonitorRunning &&
            input.snapshotAvailable && input.snapshotCertain {
            guard input.routingEnabled else { return nil }
            if input.pushToMute {
                guard !input.mutedGroupNames.isEmpty else { return nil }
            } else if input.activeGroupName == nil {
                return nil
            }
        }
        return shortcutFeedback(input)
    }

    static func shortcutFeedback(_ input: ShortcutFeedbackInput) -> String {
        if !input.inputMonitoringGranted {
            return "Input Monitoring needed"
        }
        if !input.keyboardMonitorRunning {
            return "Waiting for event tap"
        }
        if !input.snapshotAvailable {
            return "Keyboard monitoring unavailable"
        }
        if !input.snapshotCertain {
            return "Uncertain — release all keys"
        }
        if input.pushToMute && input.routingEnabled {
            return input.mutedGroupNames.isEmpty
                ? "None muted"
                : "Muted → " + input.mutedGroupNames.joined(separator: ", ")
        }
        if let name = input.activeGroupName {
            return "\(input.activeGroupShortcut ?? "—") → \(name)"
        }
        if input.snapshotIsClean {
            return "None pressed"
        }
        return input.modifierNames
    }
}
