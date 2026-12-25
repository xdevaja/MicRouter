import SwiftUI
import MicRouterCore

// MARK: - Shared card styling

private struct SettingsCardModifier: ViewModifier {
    var border: Color

    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RouterPalette.subtleBackground))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border))
    }
}

extension View {
    /// Shared background, padding and border for Settings cards.
    func settingsCard(border: Color = RouterPalette.hairline) -> some View {
        modifier(SettingsCardModifier(border: border))
    }
}

final class SettingsWindowState: ObservableObject {
    @Published var selection: SettingsSection

    init(selection: SettingsSection) {
        self.selection = selection
    }
}

struct SettingsWindowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var uiState: RouterUIState
    @ObservedObject private var windowState: SettingsWindowState
    @Environment(\.colorScheme) private var colorSchemeName

    init(model: AppModel, verification: Bool = false) {
        self.model = model
        self._uiState = ObservedObject(wrappedValue: RouterUIState())
        let state = SettingsWindowState(selection: SettingsNavigation.initialSection(
            isIdle: model.isIdle,
            needsAttention: model.needsAttention,
            verification: verification
        ))
        self._windowState = ObservedObject(wrappedValue: state)
    }

    func makeWindow() -> NSWindow {
        typealias Metrics = SettingsAccessibility.SettingsWindowMetrics
        let window = NSWindow(contentViewController: NSHostingController(rootView: self))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: Metrics.defaultWidth, height: Metrics.defaultHeight))
        // The SwiftUI minimum is for content; the title bar needs additional height.
        window.contentMinSize = NSSize(width: Metrics.minimumWidth, height: Metrics.minimumHeight)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        return window
    }

    private var selection: SettingsSection {
        get { windowState.selection }
        nonmutating set { windowState.selection = newValue }
    }

    private var sidebarSelection: Binding<SettingsSection?> {
        Binding(
            get: { windowState.selection },
            set: { newValue in
                if let newValue { windowState.selection = newValue }
            }
        )
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: CGFloat(SettingsAccessibility.SettingsWindowMetrics.minimumWidth), minHeight: CGFloat(SettingsAccessibility.SettingsWindowMetrics.minimumHeight))
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var detail: some View {
        VStack(spacing: 0) {
            detailHeader
            Divider()
            ScrollView {
                Group {
                    switch selection {
                    case .general:
                        GeneralSettingsView(model: model, openSetup: { selection = .setup },
                                            openGroups: { selection = .groups })
                    case .groups:
                        GroupsSettingsView(model: model, uiState: uiState)
                    case .setup:
                        SetupSettingsView(model: model)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: sidebarSelection) {
                // Native List selection must use the enum, not its String ID.
                ForEach(SettingsNavigation.sidebarSections, id: \.self) { section in
                    Label(section.title, systemImage: section.icon)
                        .tag(section)
                        .badge(SettingsNavigation.badge(for: section, groupCount: model.groups.count)
                            .map { Text(verbatim: $0) })
                        .accessibilityLabel(section.title)
                        .accessibilityHint("Settings section, \(section.subtitle)")
                }
            }
            .listStyle(.sidebar)
            .padding(.top, 8)
            sidebarFooter
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
    }

    private var sidebarFooter: some View {
        let status = SettingsNavigation.status(
            isIdle: model.isIdle,
            liveGroupNames: model.liveGroups.map(\.displayName),
            routingEnabled: model.routingEnabled,
            running: model.routerStatus.phase.isRunning,
            globallySuppressed: model.routerStatus.isGloballySuppressed,
            pushToMute: model.pushToMute
        )
        let statusLabel = SettingsAccessibility.statusLabel(title: status.text, detail: SettingsNavigation.privacyFooter)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle()
                    .fill(statusToneColor(status.tone))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(status.text)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            Text(SettingsNavigation.privacyFooter)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(statusLabel)
    }

    private func statusToneColor(_ tone: SettingsStatusSummary.Tone) -> Color {
        SettingsAccessibility.semanticSidebarStatusColor(
            for: tone,
            dark: colorSchemeName == .dark
        )
    }

    // MARK: - Detail header

    private var detailHeader: some View {
        Text(selection.title)
            .font(.title2.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .accessibilityValue(selection.subtitle)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - General

private final class GeneralPreferencesUIState: ObservableObject {
    @Published var showMenuBarPreviews = false
}

struct GeneralSettingsView: View {
    @ObservedObject var model: AppModel
    var openSetup: () -> Void
    var openGroups: () -> Void
    @StateObject private var preferencesUIState = GeneralPreferencesUIState()
    @Environment(\.colorScheme) private var colorSchemeName

    private var visibility: GeneralPresentation.Visibility {
        GeneralPresentation.visibility(isIdle: model.isIdle)
    }

    private var status: GeneralPresentation.Status {
        GeneralPresentation.status(
            isIdle: model.isIdle,
            liveGroupNames: model.liveGroups.map(\.displayName),
            routingEnabled: model.routingEnabled,
            running: model.routerStatus.phase.isRunning,
            globallySuppressed: model.routerStatus.isGloballySuppressed,
            pushToMute: model.pushToMute
        )
    }

    private var microphone: GeneralPresentation.MicrophonePresentation {
        GeneralPresentation.microphone(
            savedInputUID: model.physicalInputUID,
            devices: model.inputDevices.map {
                GeneralPresentation.MicrophoneDevice(uid: $0.uid, name: $0.displayName, isAlive: $0.isAlive)
            },
            micPermissionAuthorized: model.micPermission.isAuthorized,
            globallySuppressed: model.routerStatus.isGloballySuppressed
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.isIdle {
                if let issue = model.configurationIssue {
                    NoticeBanner(style: .warning, title: "Routing is silent", message: issue)
                } else if let message = model.routerStatus.lastError, message != "All groups muted",
                          model.routerStatus.phase.isRunning || model.routerStatus.phase != .stopped {
                    NoticeBanner(
                        style: bannerStyle(for: model.routerStatus),
                        title: bannerTitle(for: model.routerStatus),
                        message: message
                    )
                }

                if model.needsAttention && model.configurationIssue == nil {
                    attentionCard
                }
            }

            if visibility.showsStatus {
                statusCard
            }
            if visibility.showsMicrophone {
                microphoneCard
            }
            if visibility.showsRouting {
                routingCard
            }
            if visibility.showsPreferences {
                preferencesCard
            }
        }
    }

    private var attentionCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SettingsAccessibility.semanticSetupColor(for: .warning, dark: colorSchemeName == .dark))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Setup needs attention")
                    .font(.caption.weight(.semibold))
                Text("Grant permissions or resolve device setup so routing can be active.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Open Setup") {
                openSetup()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityHint(SettingsAccessibility.openSetupHint())
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SettingsAccessibility.semanticSetupColor(for: .warning, dark: colorSchemeName == .dark).opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SettingsAccessibility.semanticSetupColor(for: .warning, dark: colorSchemeName == .dark).opacity(0.35)))
        .focusSection()
    }

    private var statusCard: some View {
        let status = self.status
        let stateColor = SettingsAccessibility.semanticStatusColor(
            for: status.tone,
            dark: colorSchemeName == .dark
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(stateColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: stateColor.opacity(0.5), radius: 3)
                    .accessibilityHidden(true)
                Text(status.title)
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if let active = model.activeGroup {
                    Text(active.icon)
                        .font(.system(size: 18))
                        .accessibilityHidden(true)
                } else if status.isLive {
                    Image(systemName: "waveform")
                        .font(.caption)
                        .foregroundStyle(SettingsAccessibility.semanticStatusColor(for: .live, dark: colorSchemeName == .dark))
                        .accessibilityHidden(true)
                }
                if visibility.showsManageGroups {
                    Button(GeneralPresentation.manageGroupsTitle, action: openGroups)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityHint(SettingsAccessibility.manageGroupsHint())
                }
                if visibility.showsRoutingAction {
                    Button(GeneralPresentation.routingActionTitle(
                        routingEnabled: model.routingEnabled,
                        pushToMute: model.pushToMute
                    )) {
                        model.setRoutingEnabled(!model.routingEnabled)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(model.routingEnabled
                          ? SettingsAccessibility.semanticStatusColor(for: .unavailable, dark: colorSchemeName == .dark)
                          : SettingsAccessibility.semanticStatusColor(for: .ready, dark: colorSchemeName == .dark))
                    .accessibilityHint(SettingsAccessibility.routingActionHint(
                        routingEnabled: model.routingEnabled,
                        pushToMute: model.pushToMute
                    ))
                }
            }

            if model.isIdle {
                Text(GeneralPresentation.idleMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if visibility.showsShortcutFeedback, let shortcutReadout {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    Text("Shortcut")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(shortcutReadout)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Shortcut: \(shortcutReadout)")
            }
        }
        .settingsCard()
        .focusSection()
    }

    private var shortcutReadout: String? {
        let snapshot = model.keyboardSnapshot
        let liveIDs = Set(model.liveGroups.map(\.id))
        let muted = model.groups
            .filter { $0.isEnabled && !liveIDs.contains($0.id) }
            .map(\.displayName)
        return GeneralPresentation.visibleShortcutFeedback(.init(
            inputMonitoringGranted: model.inputMonitoringGranted,
            keyboardMonitorRunning: model.keyboardMonitorRunning,
            snapshotAvailable: snapshot.isAvailable,
            snapshotCertain: snapshot.isCertain,
            snapshotIsClean: snapshot.isClean,
            modifierNames: snapshot.modifiers.displayName,
            pushToMute: model.pushToMute,
            routingEnabled: model.routingEnabled,
            mutedGroupNames: muted,
            activeGroupShortcut: model.activeGroup?.shortcut?.displayName,
            activeGroupName: model.activeGroup?.displayName
        ))
    }

    private var microphoneCard: some View {
        let presentation = microphone
        let capturing = status.isLive
        let inputLevel = model.inputPeakDisplay
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Label("Microphone", systemImage: "mic.fill")
                    .font(.headline)
                Spacer(minLength: 8)
                Picker("Microphone", selection: Binding(
                    get: { presentation.pickerSelection },
                    set: { newValue in
                        model.setPhysicalInput(newValue.isEmpty ? nil : newValue)
                    }
                )) {
                    if presentation.showsUnavailableOption, let uid = model.physicalInputUID {
                        Text("Unavailable device").tag(uid)
                    }
                    if presentation.showsNoMicrophonesOption {
                        Text("No microphones").tag("")
                    }
                    ForEach(model.inputDevices) { device in
                        Text(device.displayName).tag(device.uid)
                    }
                }
                .labelsHidden()
                .frame(width: 245)
                .controlSize(.small)
                .accessibilityLabel(SettingsAccessibility.pickerLabel(
                    name: "Microphone",
                    selection: presentation.pickerSelection.isEmpty ? "not selected" : presentation.pickerSelection,
                    isPlaceholder: presentation.pickerSelection.isEmpty
                ))
                .accessibilityHint(SettingsAccessibility.microphonePickerHint())
                .help(presentation.statusText)
            }

            if presentation.isUnavailable || !model.micPermission.isAuthorized {
                Label(presentation.statusText, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(SettingsAccessibility.semanticStatusColor(for: .warning, dark: colorSchemeName == .dark))
            }

            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text("Input level")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LevelMeter(level: inputLevel, isActive: capturing, tint: capturing ? SettingsAccessibility.semanticColor(.live, dark: colorSchemeName == .dark) : .secondary)
                Text(GeneralPresentation.levelText(inputLevel))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
                    .accessibilityLabel(SettingsAccessibility.meterLabel(
                        prefix: "Input",
                        level: inputLevel,
                        isActive: capturing
                    ))
                    .accessibilityHint(SettingsAccessibility.inputMeterHint())
            }
        }
        .settingsCard()
        .focusSection()
    }

    private var routingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Routing", systemImage: "arrow.triangle.branch")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Picker("Mode", selection: Binding(get: { model.pushToMute }, set: model.selectPushToMute)) {
                    Text("Push to Talk").tag(false)
                    Text("Push to Mute").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 245)
                .accessibilityLabel(SettingsAccessibility.pickerLabel(
                    name: "Mode",
                    selection: model.pushToMute ? "Push to Mute" : "Push to Talk",
                    isPlaceholder: false
                ))
                .accessibilityHint(SettingsAccessibility.routingModeHint(pushToMute: model.pushToMute))
            }
            Text(GeneralPresentation.routingExplanation(pushToMute: model.pushToMute))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .settingsCard()
        .focusSection()
    }

    private var preferencesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Preferences", systemImage: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    preferencesUIState.showMenuBarPreviews.toggle()
                } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.borderless)
                .help("Menu bar previews")
                .accessibilityLabel("Menu bar previews")
                .accessibilityHint(SettingsAccessibility.previewsDisclosureHint())
                .popover(isPresented: $preferencesUIState.showMenuBarPreviews) { menuBarPreviews }
            }

            Toggle(isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            )) {
                Text("Launch MicRouter at login")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .accessibilityLabel(SettingsAccessibility.toggleLabel(
                name: "Launch MicRouter at login",
                isOn: model.launchAtLogin
            ))
            .accessibilityHint(SettingsAccessibility.startupToggleHint(isOn: model.launchAtLogin))

            if let error = model.launchAtLoginError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(SettingsAccessibility.semanticColor(.unavailable, dark: colorSchemeName == .dark))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            Toggle(isOn: $model.showGroupIcon) {
                Text("Show group icon in menu bar")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .accessibilityLabel(SettingsAccessibility.toggleLabel(
                name: "Show group icon in menu bar",
                isOn: model.showGroupIcon
            ))
            .accessibilityHint(SettingsAccessibility.menuBarIconToggleHint(isOn: model.showGroupIcon))
        }
        .settingsCard()
        .focusSection()
    }

    private var menuBarPreviews: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Menu bar previews").font(.headline)
            Text(model.showGroupIcon
                 ? "Icons for the first two live groups appear beside the symbol, with a count for additional groups."
                 : "Minimal mode keeps the menu bar width fixed. Hover over the symbol to see all live groups.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
            HStack(spacing: 10) {
                Image(nsImage: SplitSymbol.multiple.image(description: "Multiple groups live"))
                    .accessibilityHidden(true)
                Text("Multiple groups live").foregroundStyle(.secondary)
            }
            ForEach(model.groups) { group in
                let symbol = SplitSymbol(branch: MenuIndicator.branch(for: group))
                HStack(spacing: 10) {
                    Image(nsImage: symbol.image(description: group.displayName))
                        .accessibilityHidden(true)
                    if model.showGroupIcon { Text(group.icon) }
                    Text(group.displayName)
                }
            }
        }
        .padding()
        .frame(width: 290)
    }

    private func bannerStyle(for status: RoutingStatus) -> NoticeBanner.Style {
        if status.phase.isRunning && model.routingEnabled {
            return .info
        }
        return .warning
    }

    private func bannerTitle(for status: RoutingStatus) -> String {
        switch status.phase {
        case .failed: return "Audio failed — all outputs silent"
        case .starting: return "Starting audio…"
        case .stopped: return "Audio stopped — all outputs silent"
        case .running:
            if status.isGloballySuppressed {
                return "Fail-safe silence active"
            }
            return "MicRouter"
        }
    }
}

// MARK: - Groups

struct GroupsSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var uiState: RouterUIState

    private func addGroup() {
        let count = model.groups.count
        model.addGroup()
        if model.groups.count > count, let group = model.groups.last {
            uiState.editor = GroupEditorState(id: group.id)
        }
    }

    var body: some View {
        content
            .sheet(item: $uiState.editor) { selection in
                GroupEditor(model: model, selection: selection)
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.groups.isEmpty {
            ContentUnavailableView {
                Label(GroupsPresentation.emptyTitle, systemImage: "mic")
            } description: {
                Text(GroupsPresentation.emptyMessage)
            } actions: {
                VStack(spacing: 12) {
                    Button(action: addGroup) { Label(GroupsPresentation.addGroupTitle, systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                        .accessibilityHint(SettingsAccessibility.addGroupHint(groupCount: model.groups.count))
                    Button(GroupsPresentation.restoreDefaultsTitle, action: model.restoreDefaultGroups)
                        .buttonStyle(.link)
                        .help(GroupsPresentation.restoreDefaultsHelp)
                        .accessibilityHint(SettingsAccessibility.restoreDefaultsHint())
                }
            }
            .frame(minHeight: 300)
        } else {
            groupList
        }
    }

    private var groupList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                Text(GroupsPresentation.mode(pushToMute: model.pushToMute).introText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button {
                    addGroup()
                } label: {
                    Label(GroupsPresentation.addGroupTitle, systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!GroupsPresentation.canAddGroup(groupCount: model.groups.count))
                .help(GroupsPresentation.addGroupHelp(groupCount: model.groups.count))
                .accessibilityHint(SettingsAccessibility.addGroupHint(groupCount: model.groups.count))
            }

            VStack(spacing: 0) {
                ForEach(model.groups) { group in
                    if group.id != model.groups.first?.id { Divider() }
                    GroupCard(model: model, group: group) {
                        uiState.editor = GroupEditorState(id: group.id)
                    }
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 12).fill(RouterPalette.subtleBackground))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(RouterPalette.hairline))

            if model.isIdle {
                Text("All groups are off. Use a group’s switch to enable it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Permissions & driver

final class SetupDisclosureState: ObservableObject {
    @Published var showAdvancedDriver = false
}

struct SetupSettingsView: View {
    @ObservedObject var model: AppModel
    @StateObject private var disclosureState = SetupDisclosureState()
    @Environment(\.colorScheme) private var colorSchemeName

    private var presentation: SetupPresentation.Presentation {
        SetupPresentation.make(SetupPresentation.Input(
            isIdle: model.isIdle,
            micPermission: micPermissionPresentation,
            inputMonitoringGranted: model.inputMonitoringGranted,
            keyboardMonitorRunning: model.keyboardMonitorRunning,
            physicalInput: physicalInputPresentation,
            groups: model.groups.map {
                SetupPresentation.GroupAssignment(
                    name: $0.displayName,
                    virtualDeviceUID: $0.virtualDeviceUID,
                    isEnabled: $0.isEnabled
                )
            },
            assignmentIssue: model.groupPlan.issue,
            availableVirtualUIDs: Set(model.virtualDevices.map(\.uid)),
            driverState: driverStatePresentation,
            bundledDriverVersion: model.bundledDriverVersion,
            isChangingDriver: model.changingNativeDriver
        ))
    }

    private var micPermissionPresentation: SetupPresentation.MicrophonePermission {
        switch model.micPermission {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        }
    }

    private var driverStatePresentation: SetupPresentation.DriverState {
        switch model.nativeDriverState {
        case nil: return .checking
        case .absent: return .absent
        case .conflict: return .conflict
        case .installed(let version, let valid): return .installed(version: version, valid: valid)
        }
    }

    private var physicalInputPresentation: SetupPresentation.PhysicalInput {
        if !model.inputDeviceMissing, let name = model.inputDeviceName {
            return .available(name: name)
        }
        if model.physicalInputUID != nil {
            return .missingSelected
        }
        return .none
    }

    var body: some View {
        let presentation = self.presentation
        return VStack(alignment: .leading, spacing: 16) {
            if presentation.health.showsCard {
                attentionCard(presentation.health)
            }
            if let permissions = presentation.permissions {
                permissionsCard(permissions)
            }
            nativeDriverCard(presentation.driver)
        }
    }

    // MARK: - Setup attention

    private func toneColor(_ tone: SetupPresentation.Tone) -> Color {
        SettingsAccessibility.semanticSetupColor(
            for: tone,
            dark: colorSchemeName == .dark
        )
    }

    private func attentionCard(_ health: SetupPresentation.HealthSummary) -> some View {
        let border = (health.tone == .warning || health.tone == .blocked)
            ? toneColor(health.tone).opacity(0.35)
            : RouterPalette.hairline
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: health.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(toneColor(health.tone))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(health.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(health.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
            }

            if !health.issues.isEmpty {
                Divider()
                Text("Current issues")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(health.issues, id: \.id) { issue in
                    issueRow(issue)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .settingsCard(border: border)
        .focusSection()
    }

    private func issueRow(_ issue: SetupPresentation.Issue) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: issue.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(toneColor(issue.tone))
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title)
                    .font(.caption.weight(.semibold))
                if let detail = issue.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(issue.fix)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Permissions

    private func permissionsCard(_ permissions: SetupPresentation.PermissionsPresentation) -> some View {
        let needsAttention = permissions.needsAttention
        let border = needsAttention
            ? toneColor(permissions.summaryRow.tone).opacity(0.35)
            : RouterPalette.hairline
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(toneColor(permissions.summaryRow.tone))
                    .accessibilityHidden(true)
                Text("Permissions & privacy")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !needsAttention {
                    Label("Ready", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsAccessibility.semanticColor(.live, dark: colorSchemeName == .dark))
                }
            }

            PermissionRow(
                icon: "mic",
                title: permissions.microphone.title,
                explanation: "Captures your selected physical microphone only. Audio stays in memory and is never recorded, saved, or uploaded.",
                state: permissionPresentation(permissions.microphone),
                primaryTitle: permissions.microphone.primaryTitle,
                primaryAction: model.performMicrophonePermissionAction,
                secondaryTitle: permissions.microphone.secondaryTitle,
                secondaryAction: { model.openMicrophoneSettings() },
                primaryHint: SettingsAccessibility.permissionPrimaryHint(primaryTitle: permissions.microphone.primaryTitle),
                secondaryHint: SettingsAccessibility.permissionActionHint(subject: "microphone")
            )
            .focusSection()

            Divider()

            PermissionRow(
                icon: "keyboard",
                title: permissions.inputMonitoring.title,
                explanation: "Listen-only global shortcut detection, so Left/Right Option works in any app or fullscreen game. MicRouter never consumes or alters keystrokes.",
                state: permissionPresentation(permissions.inputMonitoring),
                primaryTitle: permissions.inputMonitoring.primaryTitle,
                primaryAction: model.performInputMonitoringAction,
                secondaryTitle: permissions.inputMonitoring.secondaryTitle,
                secondaryAction: { model.openInputMonitoringSettings() },
                primaryHint: SettingsAccessibility.permissionPrimaryHint(primaryTitle: permissions.inputMonitoring.primaryTitle),
                secondaryHint: SettingsAccessibility.permissionActionHint(subject: "input monitoring")
            )
            .focusSection()
        }
        .settingsCard(border: border)
        .focusSection()
    }

    private func permissionPresentation(
        _ row: SetupPresentation.PermissionRowPresentation
    ) -> PermissionPresentation {
        let state: PermissionPresentation.State
        switch row.state {
        case .granted: state = .granted
        case .needsAction: state = .needsAction
        case .blocked: state = .blocked
        }
        return PermissionPresentation(state: state, label: row.label)
    }

    // MARK: - MicRouter Audio

    private func nativeAction(_ kind: SetupPresentation.DriverActionKind) -> NativeDriver.Action {
        switch kind {
        case .install: return .install
        case .repair: return .repair
        case .uninstall: return .uninstall
        }
    }

    private func driverActionHint(_ action: SetupPresentation.DriverAction) -> String {
        switch action.kind {
        case .install: return SettingsAccessibility.installDriverHint()
        case .repair: return SettingsAccessibility.repairDriverHint()
        case .uninstall:
            return SettingsAccessibility.destructiveActionHint(subject: "MicRouter Audio")
        }
    }

    private func nativeDriverCard(_ driver: SetupPresentation.DriverPresentation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("MicRouter Audio", systemImage: "waveform.circle")
                    .font(.system(size: 13, weight: .semibold))
                Text("Built in")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.refreshDevicesManually()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint(SettingsAccessibility.refreshDevicesHint())
                if driver.showsProgress {
                    ProgressView().controlSize(.small)
                }
                Label(driver.statusText, systemImage: driver.statusSymbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(toneColor(driver.statusTone))
            }
            if let versionText = driver.versionText {
                Text(versionText)
            }
            if let bundleWarning = driver.bundleWarning {
                Text(bundleWarning)
                    .foregroundStyle(SettingsAccessibility.semanticColor(.warning, dark: colorSchemeName == .dark))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail = driver.detailText {
                if let symbol = driver.detailSymbol {
                    Label(detail, systemImage: symbol)
                        .foregroundStyle(toneColor(driver.detailTone))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(detail)
                        .foregroundStyle(toneColor(driver.detailTone))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let primary = driver.primaryAction {
                if primary.isProminent {
                    Button(primary.title) { model.manageNativeDriver(nativeAction(primary.kind)) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!primary.isEnabled)
                        .accessibilityHint(driverActionHint(primary))
                } else {
                    Button(primary.title) { model.manageNativeDriver(nativeAction(primary.kind)) }
                        .buttonStyle(.bordered)
                        .disabled(!primary.isEnabled)
                        .accessibilityHint(driverActionHint(primary))
                }
            }
            if driver.showsAdvanced {
                DisclosureGroup(isExpanded: $disclosureState.showAdvancedDriver) {
                    HStack(spacing: 8) {
                        ForEach(driver.advancedActions, id: \.kind) { action in
                            if action.isDestructive {
                                Button(action.title, role: .destructive) {
                                    model.manageNativeDriver(nativeAction(action.kind))
                                }
                                .buttonStyle(.bordered)
                                .disabled(!action.isEnabled)
                                .accessibilityHint(driverActionHint(action))
                            } else {
                                Button(action.title) {
                                    model.manageNativeDriver(nativeAction(action.kind))
                                }
                                .buttonStyle(.bordered)
                                .disabled(!action.isEnabled)
                                .accessibilityHint(driverActionHint(action))
                            }
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Advanced")
                        .font(.caption.weight(.medium))
                        .accessibilityHint(SettingsAccessibility.advancedDisclosureHint())
                }
            }
            if model.proposedRoutes != nil {
                Button(model.previousRoutes == nil ? "Use MicRouter Inputs…" : "Restore Previous Inputs…") {
                    model.confirmRouteChange()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.changingNativeDriver)
                .accessibilityHint(SettingsAccessibility.routeChangeHint())
            } else if model.previousRoutes != nil {
                Text("To restore previous inputs, reconnect them and free them from any other groups.")
                    .foregroundStyle(SettingsAccessibility.semanticColor(.warning, dark: colorSchemeName == .dark))
            }
            if let message = model.nativeDriverMessage {
                Text(message).textSelection(.enabled)
            }
            Text("Driver installation, repair and removal require administrator approval and briefly interrupt audio in all apps.")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .controlSize(.small)
        .fixedSize(horizontal: false, vertical: true)
        .settingsCard()
        .focusSection()
        .onAppear { model.refreshNativeDriver() }
    }
}
