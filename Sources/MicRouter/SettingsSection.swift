import Foundation

/// The settings destinations shown in the native sidebar, in display order.
///
/// Keep this file free of SwiftUI and app state so the navigation rules can be
/// compiled and exercised by an offline test without launching the app.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case groups
    case setup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .groups: return "Groups"
        case .setup: return "Setup"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Routing status, microphone, menu bar, and startup options."
        case .groups: return "Shortcuts and virtual microphones for each group."
        case .setup: return "Permissions, MicRouter Audio, and virtual microphone setup."
        }
    }

    /// SF Symbol name for the sidebar row.
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .groups: return "square.stack.3d.up"
        case .setup: return "lock.shield"
        }
    }
}

/// A status line plus the tone the sidebar should paint it with.
struct SettingsStatusSummary: Equatable {
    enum Tone: Equatable {
        case idle
        case live
        case disabled
        case ready
        case silent
    }

    let text: String
    let tone: Tone
}

/// Pure navigation decisions shared by `SettingsWindowView` and the offline
/// navigation test.
enum SettingsNavigation {
    /// Section selected when the window opens. Verification and attention win
    /// over idle so setup problems are never hidden behind the Groups list.
    static func initialSection(isIdle: Bool, needsAttention: Bool, verification: Bool) -> SettingsSection {
        if verification || needsAttention { return .setup }
        if isIdle { return .groups }
        return .general
    }

    /// General owns the menu bar icon preference. The sidebar always lists it,
    /// so the preference stays reachable while routing is idle.
    static let menuBarPreferenceSection: SettingsSection = .general

    /// Every section stays selectable in every routing state.
    static var sidebarSections: [SettingsSection] { SettingsSection.allCases }

    /// Trailing sidebar count. Only Groups shows one.
    static func badge(for section: SettingsSection, groupCount: Int) -> String? {
        section == .groups ? String(groupCount) : nil
    }

    static let privacyFooter = "Local only · no audio recorded"

    /// Sidebar status line. Idle is reported before live groups so an idle
    /// configuration never claims to be transmitting.
    static func status(
        isIdle: Bool,
        liveGroupNames: [String],
        routingEnabled: Bool,
        running: Bool,
        globallySuppressed: Bool,
        pushToMute: Bool
    ) -> SettingsStatusSummary {
        if isIdle {
            return SettingsStatusSummary(text: "Idle", tone: .idle)
        }
        if !liveGroupNames.isEmpty {
            return SettingsStatusSummary(
                text: "LIVE → " + liveGroupNames.joined(separator: ", "),
                tone: .live
            )
        }
        if !routingEnabled {
            return SettingsStatusSummary(text: "Routing disabled", tone: .disabled)
        }
        if running && !globallySuppressed {
            return SettingsStatusSummary(text: pushToMute ? "Muted" : "Ready", tone: .ready)
        }
        return SettingsStatusSummary(text: "Silent", tone: .silent)
    }
}
