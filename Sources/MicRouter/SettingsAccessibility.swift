import Foundation
import SwiftUI

/// Accessibility helpers shared by Settings views and offline tests.
/// Keep this file free of app state so it can be compiled and exercised directly with `swiftc`.
/// When compiled standalone for tests, RouterPalette and presentation types are not available;
/// those helpers are only used from the main app target.
struct SettingsAccessibility {
    // MARK: - Labels and hints

    /// Label for a level meter showing input/output level.
    static func meterLabel(prefix: String, level: Float, isActive: Bool) -> String {
        if level <= 0.0005 {
            return "\(prefix) level: silent"
        }
        let db = 20 * log10(level)
        let state = isActive ? "active" : "inactive"
        return "\(prefix) level: \(String(format: "%.0f", db)) dB, \(state)"
    }

    /// Label for a picker with the current selection.
    static func pickerLabel(name: String, selection: String, isPlaceholder: Bool) -> String {
        if isPlaceholder {
            return "\(name): not selected"
        }
        return "\(name): \(selection)"
    }

    /// Hint for a text field.
    static func textFieldHint(placeholder: String) -> String {
        "Enter \(placeholder)"
    }

    /// Label for a toggle switch.
    static func toggleLabel(name: String, isOn: Bool) -> String {
        "\(name), \(isOn ? "on" : "off")"
    }

    /// Hint for a toggle switch.
    static func toggleHint(action: String) -> String {
        "Double-tap to \(action)"
    }

    /// Label for a button.
    static func buttonLabel(title: String, context: String? = nil) -> String {
        if let context { return "\(context): \(title)" }
        return title
    }

    /// Hint for a destructive button.
    static func destructiveButtonHint() -> String {
        "This action cannot be undone"
    }

    // MARK: - Status

    /// Accessible status text combining title and detail.
    static func statusLabel(title: String, detail: String) -> String {
        "\(title). \(detail)"
    }

    // MARK: - Tone descriptions (use string-based tones for standalone compilation)

    /// General presentation tone for accessibility descriptions.
    enum GeneralTone: String, CaseIterable {
        case idle, live, ready, muted, warning, unavailable
    }

    /// Setup presentation tone for accessibility descriptions.
    enum SetupTone: String, CaseIterable {
        case idle, ok, checking, warning, blocked, optional
    }

    /// Groups presentation tone for accessibility descriptions.
    enum GroupsTone: String, CaseIterable {
        case live, muted, disabled, warning
    }

    /// Tone description for VoiceOver.
    static func toneDescription(_ tone: GeneralTone) -> String { tone.rawValue }

    static func setupToneDescription(_ tone: SetupTone) -> String { tone.rawValue }

    static func groupsToneDescription(_ tone: GroupsTone) -> String { tone.rawValue }

    // MARK: - Decorative hiding

    /// Marks an image as decorative (hidden from accessibility).
    static func decorativeImage(_ image: Image) -> some View {
        image.accessibilityHidden(true)
    }

    /// Hides a view from accessibility.
    static func hiddenFromAccessibility<Content: View>(_ content: Content) -> some View {
        content.accessibilityHidden(true)
    }

    // MARK: - Flexible layout

    /// A horizontal stack that wraps to vertical when space is constrained.
    struct FlexibleHStack<Content: View>: View {
        let spacing: CGFloat
        let alignment: VerticalAlignment
        let content: Content

        init(spacing: CGFloat = 8, alignment: VerticalAlignment = .center, @ViewBuilder content: () -> Content) {
            self.spacing = spacing
            self.alignment = alignment
            self.content = content()
        }

        var body: some View {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: alignment, spacing: spacing) { content }
                VStack(alignment: .leading, spacing: spacing) { content }
            }
        }
    }

    /// A view that constrains its width for testing minimum sizes.
    struct ConstrainedWidth<Content: View>: View {
        let width: CGFloat
        let content: Content

        init(width: CGFloat, @ViewBuilder content: () -> Content) {
            self.width = width
            self.content = content()
        }

        var body: some View {
            content.frame(maxWidth: width, alignment: .leading)
        }
    }

    // MARK: - Focus order

    /// Assigns a logical focus order index for testing.
    struct FocusOrder: ViewModifier {
        let index: Int
        func body(content: Content) -> some View {
            content
                .accessibilitySortPriority(Double(-index))
        }
    }

    // MARK: - Meaningful tone descriptions

    /// VoiceOver phrase for a General status tone. The enum raw values are
    /// implementation details, not spoken language.
    static func accessibleToneDescription(_ tone: GeneralTone) -> String {
        switch tone {
        case .idle: return "Routing is idle"
        case .live: return "Routing is live"
        case .ready: return "Routing is ready"
        case .muted: return "All groups muted"
        case .warning: return "Attention needed"
        case .unavailable: return "Routing unavailable"
        }
    }

    static func accessibleSetupToneDescription(_ tone: SetupTone) -> String {
        switch tone {
        case .idle: return "Idle"
        case .ok: return "Ready"
        case .checking: return "Checking"
        case .warning: return "Needs attention"
        case .blocked: return "Blocked"
        case .optional: return "Optional"
        }
    }

    static func accessibleGroupsToneDescription(_ tone: GroupsTone) -> String {
        switch tone {
        case .live: return "Live"
        case .muted: return "Muted"
        case .disabled: return "Disabled"
        case .warning: return "Needs attention"
        }
    }

    /// Combined announcement for a status row: title, detail and a spoken tone
    /// description, in that order, so VoiceOver does not stop at an enum value.
    static func statusAnnouncement(title: String, detail: String, tone: GeneralTone) -> String {
        "\(title). \(detail) \(accessibleToneDescription(tone))."
    }

    // MARK: - Dynamic hints

    /// Startup toggle hint follows the current setting. The former static
    /// "Double-tap to enable startup" announced the wrong action when the
    /// toggle was already on and used a touch term on macOS.
    static func startupToggleHint(isOn: Bool) -> String {
        isOn
            ? "Turn off to stop launching MicRouter at login"
            : "Turn on to launch MicRouter at login"
    }

    static func menuBarIconToggleHint(isOn: Bool) -> String {
        isOn
            ? "Turn off to hide group icons in the menu bar"
            : "Turn on to show group icons in the menu bar"
    }

    static func enableGroupHint(isEnabled: Bool) -> String {
        isEnabled
            ? "Turn off to remove this group from routing."
            : "Turn on to include this group when routing is active; transmission follows the current shortcut and mode."
    }

    static func groupEditorHint(isOpen: Bool) -> String {
        isOpen
            ? "Close the group editor. Changes are saved immediately."
            : "Open the group editor to adjust the shortcut, microphone and app checklist."
    }

    static func routingActionHint(routingEnabled: Bool, pushToMute: Bool) -> String {
        if routingEnabled {
            return "Mute All silences every enabled group and stops routing."
        }
        if pushToMute {
            return "Go Live opens a confirmation. If approved, enabled groups may route while no shortcut is held."
        }
        return "Enable Push to Talk starts routing. Hold a shortcut to send to one group."
    }

    static func microphonePickerHint() -> String {
        "Choose the physical microphone to route. The saved microphone is preserved even if it is temporarily unavailable."
    }

    static func routingModeHint(pushToMute: Bool) -> String {
        pushToMute
            ? "Push to Mute may route to every enabled, unmuted group while no shortcut is held. Push to Talk routes one group."
            : "Push to Talk routes one group while a shortcut is held. Push to Mute can route multiple groups."
    }

    static func addGroupHint(groupCount: Int) -> String {
        groupCount < 8
            ? "Add a group and open its editor."
            : "Remove a group before adding another (limit 8)."
    }

    static func appPickerHint(hasSelection: Bool) -> String {
        hasSelection
            ? "Update the app reminders for this group. This checklist never restricts which apps can use the virtual microphone; any app using it can hear the group."
            : "Choose the apps to list as reminders for this group. This checklist never restricts which apps can use the virtual microphone; any app using it can hear the group."
    }

    static func removeGroupHint() -> String {
        "Removes this group, its shortcut and its virtual microphone assignment. This cannot be undone."
    }

    static func restoreDefaultsHint() -> String {
        "Adds the Roblox and Discord defaults to the empty group list. This cannot be undone."
    }

    static func advancedDisclosureHint() -> String {
        "Show driver repair and uninstall actions."
    }

    static func inputMeterHint() -> String {
        "Shows recent microphone input peaks, not what other apps receive."
    }

    static func clearShortcutHint() -> String {
        "Removes this group’s shortcut. Other groups may still transmit audio."
    }

    static func destructiveActionHint(subject: String) -> String {
        "Removes \(subject) and cannot be undone."
    }

    static func manageGroupsHint() -> String {
        "Opens Groups to add, edit or enable a group."
    }

    static func openSetupHint() -> String {
        "Opens Setup to review permissions and MicRouter Audio."
    }

    static func previewsDisclosureHint() -> String {
        "Show or hide previews of the menu bar icon for every group."
    }

    static func shortcutRecordingHint(isRecording: Bool) -> String {
        isRecording
            ? "Cancel recording this group's shortcut."
            : "Record the shortcut for this group. Press the keys and release everything."
    }

    static func shortcutExamplesHint(isShowing: Bool) -> String {
        isShowing
            ? "Hide example shortcuts for this group."
            : "Show example shortcuts for this group."
    }

    static func virtualMicrophonePickerHint() -> String {
        "Choose a distinct, available virtual microphone for this group. Disabled duplicates do not block enabled routes."
    }

    static func groupNameFieldHint() -> String {
        "Press Return to close the group editor."
    }

    static func groupIconFieldHint() -> String {
        "One emoji or 1-4 characters. Used when app artwork is unavailable."
    }

    static func outputHealthAccessibilityLabel(healthy: Bool?) -> String {
        switch healthy {
        case .some(true): return "Output level. Virtual output healthy."
        case .some(false): return "Output level. Virtual output unavailable."
        case nil: return "Output level. No route."
        }
    }

    static func installDriverHint() -> String {
        "Installs the bundled MicRouter Audio driver. Requires administrator approval and briefly interrupts audio."
    }

    static func repairDriverHint() -> String {
        "Repairs MicRouter Audio from the bundled driver. Requires administrator approval and briefly interrupts audio."
    }

    static func routeChangeHint() -> String {
        "Opens a confirmation before changing virtual microphone assignments."
    }

    static func refreshDevicesHint() -> String {
        "Rescans physical and virtual microphones."
    }

    /// Hint for secondary permission actions, which always open System Settings.
    static func permissionActionHint(subject: String) -> String {
        "Opens the system privacy settings to change \(subject) access."
    }

    /// Hint for the primary permission action, chosen from its native title so
    /// a request or a monitor restart is never described as opening Settings.
    /// Production titles: "Allow Microphone", "Allow Global Shortcuts",
    /// "Retry Event Tap", "Open Settings", "Open Microphone Settings".
    static func permissionPrimaryHint(primaryTitle: String) -> String {
        switch primaryTitle {
        case "Allow Microphone":
            return "Requests microphone access. Approve the system prompt to continue."
        case "Allow Global Shortcuts":
            return "Requests input monitoring access. Approve the system prompt; if no prompt appears, open Settings."
        case "Retry Event Tap":
            return "Restarts the keyboard event tap. This does not open Settings."
        default:
            return "Opens the system privacy settings for this permission."
        }
    }

    // MARK: - Focus order plan

    /// A focusable target in a section. Decorative text is excluded so the
    /// plan describes the native keyboard (Tab) order, not the VoiceOver
    /// reading order.
    struct FocusTarget: Equatable {
        let id: String
        let title: String
        let isControl: Bool
    }

    struct FocusSectionPlan: Equatable {
        let id: String
        let title: String
        let targets: [FocusTarget]

        var focusIndices: [String: Int] {
            var indices: [String: Int] = [:]
            for (index, target) in targets.enumerated() {
                indices[target.id] = index + 1
            }
            return indices
        }
    }

    /// Returns human-readable problems with a focus plan: duplicate ids,
    /// empty ids, non-control targets or missing section metadata.
    static func validateFocusPlan(_ plan: FocusSectionPlan) -> [String] {
        var errors: [String] = []
        if plan.id.isEmpty { errors.append("focus section has no id") }
        if plan.title.isEmpty { errors.append("focus section has no title") }
        var seen = Set<String>()
        for (index, target) in plan.targets.enumerated() {
            let position = index + 1
            if target.id.isEmpty {
                errors.append("focus target at position \(position) has an empty id")
            }
            if !target.isControl {
                errors.append("focus target \(target.id) is not a control")
            }
            if seen.contains(target.id) {
                errors.append("duplicate focus id \(target.id)")
            }
            seen.insert(target.id)
        }
        return errors
    }

    /// Window chrome: sidebar sections in order, then the detail content.
    /// The detail header is non-interactive and is not a Tab stop.
    static func windowChromeFocusOrder() -> [String] {
        let plan = FocusSectionPlan(
            id: "window",
            title: "Settings",
            targets: [
                FocusTarget(id: "sidebar.general", title: "General", isControl: true),
                FocusTarget(id: "sidebar.groups", title: "Groups", isControl: true),
                FocusTarget(id: "sidebar.setup", title: "Setup", isControl: true),
                FocusTarget(id: "detail.content", title: "Settings content", isControl: true)
            ]
        )
        assert(validateFocusPlan(plan).isEmpty, "window focus plan must be valid")
        return plan.targets.map(\.id)
    }

    /// The sheet has its own focus loop. During recording Clear is hidden
    /// and the app picker, Remove and Done are disabled.
    static func groupCardFocusOrder(
        cardIndex: Int,
        editorOpen: Bool,
        hasShortcut: Bool,
        isRecording: Bool
    ) -> [String] {
        var keys = ["edit", "enable"]
        if editorOpen {
            keys = ["name", "icon", "shortcut"]
            if hasShortcut && !isRecording { keys.append("clearShortcut") }
            keys += ["examples", "virtualMicrophone"]
            if !isRecording { keys += ["apps", "remove", "done"] }
        }
        return keys.map { "groups.\(cardIndex).\($0)" }
    }

    // MARK: - Window metrics and compact/adaptive layout

    /// Window and layout contracts shared by the Settings window, its tests and
    /// the app delegate. Keeping the numbers in one place prevents the view,
    /// the NSWindow minimum and the test from drifting apart.
    struct SettingsWindowMetrics: Equatable {
        static let minimumWidth = 760.0
        static let minimumHeight = 520.0
        static let sidebarMinimum = 190.0
        static let sidebarMaximum = 260.0
        static let horizontalPadding = 24.0
        static let cardPadding = 14.0
        static let contentFloor = 420.0
        static let headerHeight = 88.0
        static let footerHeight = 48.0
        static let contentFloorHeight = 360.0
        static let defaultWidth = 900.0
        static let defaultHeight = 620.0

        let minWidth: Double
        let minHeight: Double
        let sidebarMin: Double
        let sidebarMax: Double
        let padding: Double
        let minimumContentWidth: Double
        let headerHeight: Double
        let footerHeight: Double
        let minimumContentHeight: Double
        let defaultWidth: Double
        let defaultHeight: Double
        let compactWidth: Double

        init(
            minWidth: Double = SettingsWindowMetrics.minimumWidth,
            minHeight: Double = SettingsWindowMetrics.minimumHeight,
            sidebarMin: Double = SettingsWindowMetrics.sidebarMinimum,
            sidebarMax: Double = SettingsWindowMetrics.sidebarMaximum,
            padding: Double = SettingsWindowMetrics.horizontalPadding,
            minimumContentWidth: Double = SettingsWindowMetrics.contentFloor,
            headerHeight: Double = SettingsWindowMetrics.headerHeight,
            footerHeight: Double = SettingsWindowMetrics.footerHeight,
            minimumContentHeight: Double = SettingsWindowMetrics.contentFloorHeight,
            defaultWidth: Double = SettingsWindowMetrics.defaultWidth,
            defaultHeight: Double = SettingsWindowMetrics.defaultHeight,
            compactWidth: Double = SettingsWindowMetrics.minimumWidth
        ) {
            self.minWidth = minWidth
            self.minHeight = minHeight
            self.sidebarMin = sidebarMin
            self.sidebarMax = sidebarMax
            self.padding = padding
            self.minimumContentWidth = minimumContentWidth
            self.headerHeight = headerHeight
            self.footerHeight = footerHeight
            self.minimumContentHeight = minimumContentHeight
            self.defaultWidth = defaultWidth
            self.defaultHeight = defaultHeight
            self.compactWidth = compactWidth
        }

        /// Content width left for a page at a given sidebar width, including
        /// the outer page padding and the shared card padding.
        func minimumContentWidth(atSidebar sidebar: Double) -> Double {
            minWidth - sidebar - 2 * padding - 2 * SettingsWindowMetrics.cardPadding
        }

        /// False when the window cannot fit the widest sidebar plus the minimum
        /// content column, or when the height cannot fit the fixed header and
        /// footer plus scrolling content.
        var isValid: Bool {
            minWidth >= sidebarMax + 2 * padding + 2 * SettingsWindowMetrics.cardPadding + minimumContentWidth
                && minHeight >= headerHeight + footerHeight + minimumContentHeight
                && minimumContentWidth(atSidebar: sidebarMax) >= minimumContentWidth
                && minimumContentWidth(atSidebar: sidebarMin) > minimumContentWidth
                && minWidth < defaultWidth
                && minHeight < defaultHeight
        }
    }

    // MARK: - Semantic color palettes

    /// A sRGB color in 0...1 for standalone contrast checks. SwiftUI colors are
    /// derived from these values so light/dark semantics are testable without
    /// launching the app.
    struct SemanticRGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double

        init(_ red: Double, _ green: Double, _ blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }
    }

    enum SemanticRole: String, CaseIterable {
        case live
        case ready
        case warning
        case unavailable
        case idle
    }

    enum SettingsSemanticColors {
        static let lightBackground = SemanticRGB(1, 1, 1)
        static let darkBackground = SemanticRGB(0.02, 0.02, 0.02)

        static func palette(_ role: SemanticRole, dark: Bool) -> SemanticRGB {
            switch role {
            case .live:
                return dark ? SemanticRGB(0.45, 0.95, 0.68) : SemanticRGB(0.02, 0.45, 0.22)
            case .ready:
                return dark ? SemanticRGB(0.55, 0.72, 1.0) : SemanticRGB(0.05, 0.25, 0.75)
            case .warning:
                return dark ? SemanticRGB(1.0, 0.72, 0.30) : SemanticRGB(0.65, 0.32, 0.02)
            case .unavailable:
                return dark ? SemanticRGB(1.0, 0.42, 0.40) : SemanticRGB(0.65, 0.06, 0.08)
            case .idle:
                return dark ? SemanticRGB(0.78, 0.78, 0.78) : SemanticRGB(0.25, 0.25, 0.25)
            }
        }

        static func relativeLuminance(_ color: SemanticRGB) -> Double {
            func linearize(_ component: Double) -> Double {
                let value = min(max(component, 0), 1)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linearize(color.red)
                + 0.7152 * linearize(color.green)
                + 0.0722 * linearize(color.blue)
        }

        static func contrast(_ first: SemanticRGB, _ second: SemanticRGB) -> Double {
            let firstLuminance = relativeLuminance(first)
            let secondLuminance = relativeLuminance(second)
            let lighter = max(firstLuminance, secondLuminance)
            let darker = min(firstLuminance, secondLuminance)
            return (lighter + 0.05) / (darker + 0.05)
        }
    }
}

extension View {
    func focusOrder(_ index: Int) -> some View {
        modifier(SettingsAccessibility.FocusOrder(index: index))
    }
}

// MARK: - App-target only extensions (require MicRouterCore and presentation types)

#if canImport(MicRouterCore)
import MicRouterCore

extension SettingsAccessibility {
    // MARK: - Semantic colors (require RouterPalette and presentation types)

    /// Builds a SwiftUI color from the audited light/dark palette. The
        /// palette keeps 4.5:1 contrast against both white and near-black, so
        /// status text and indicators do not rely on a fixed RGB tint.
        static func semanticColor(_ role: SemanticRole, dark: Bool) -> Color {
            let rgb = SettingsSemanticColors.palette(role, dark: dark)
            return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
        }

        static func semanticStatusColor(for tone: GeneralPresentation.Tone, dark: Bool) -> Color {
            let role: SemanticRole
            switch tone {
            case .idle, .muted: role = .idle
            case .live: role = .live
            case .ready: role = .ready
            case .warning: role = .warning
            case .unavailable: role = .unavailable
            }
            return semanticColor(role, dark: dark)
        }

        static func semanticSetupColor(for tone: SetupPresentation.Tone, dark: Bool) -> Color {
            let role: SemanticRole
            switch tone {
            case .idle, .optional: role = .idle
            case .ok: role = .live
            case .checking: role = .ready
            case .warning: role = .warning
            case .blocked: role = .unavailable
            }
            return semanticColor(role, dark: dark)
        }

        static func semanticGroupsColor(for tone: GroupsPresentation.StatusTone, dark: Bool) -> Color {
            let role: SemanticRole
            switch tone {
            case .live: role = .live
            case .warning: role = .warning
            case .muted, .disabled: role = .idle
            }
            return semanticColor(role, dark: dark)
        }

        /// Sidebar status summary uses its own idle/live/ready/silent tones.
        static func semanticSidebarStatusColor(for tone: SettingsStatusSummary.Tone, dark: Bool) -> Color {
            let role: SemanticRole
            switch tone {
            case .idle, .disabled: role = .idle
            case .live: role = .live
            case .ready: role = .ready
            case .silent: role = .warning
            }
            return semanticColor(role, dark: dark)
        }

    // MARK: - Tone descriptions using production enums

    /// Tone description for VoiceOver using production GeneralPresentation.Tone.
    static func toneDescription(_ tone: GeneralPresentation.Tone) -> String {
        switch tone {
        case .idle: return "idle"
        case .live: return "live"
        case .ready: return "ready"
        case .muted: return "muted"
        case .warning: return "warning"
        case .unavailable: return "unavailable"
        }
    }

    static func setupToneDescription(_ tone: SetupPresentation.Tone) -> String {
        switch tone {
        case .idle: return "idle"
        case .ok: return "ok"
        case .checking: return "checking"
        case .warning: return "warning"
        case .blocked: return "blocked"
        case .optional: return "optional"
        }
    }

    static func groupsToneDescription(_ tone: GroupsPresentation.StatusTone) -> String {
        switch tone {
        case .live: return "live"
        case .muted: return "muted"
        case .disabled: return "disabled"
        case .warning: return "warning"
        }
    }
}
#endif