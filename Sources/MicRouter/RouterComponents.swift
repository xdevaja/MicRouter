import AppKit
import CoreAudio
import CoreGraphics
import SwiftUI
import MicRouterCore

enum RouterPalette {
    static let accent = Color(red: 0.22, green: 0.49, blue: 0.95)
    static let activeGreen = Color(red: 0.16, green: 0.67, blue: 0.42)
    static let warningAmber = Color(red: 0.91, green: 0.57, blue: 0.10)
    static let dangerRed = Color(red: 0.85, green: 0.27, blue: 0.24)
    static let subtleBackground = Color.primary.opacity(0.045)
    static let strongBackground = Color.primary.opacity(0.085)
    static let hairline = Color.primary.opacity(0.09)
}

final class RouterUIState: ObservableObject {
    @Published var editor: GroupEditorState?
}

final class GroupEditorState: Identifiable, ObservableObject {
    let id: UUID
    @Published var showShortcutHelp = false
    @Published var confirmRemoval = false

    init(id: UUID) { self.id = id }
}

struct PermissionPresentation {
    enum State: Equatable { case granted, needsAction, blocked }
    let state: State
    let label: String
}

struct PermissionRow: View {
    let icon: String
    let title: String
    let explanation: String
    let state: PermissionPresentation
    let primaryTitle: String
    let primaryAction: () -> Void
    let secondaryTitle: String?
    let secondaryAction: () -> Void
    let primaryHint: String?
    let secondaryHint: String?
    @Environment(\.colorScheme) private var colorSchemeName

    private var tint: Color {
        switch state.state {
        case .granted:
            return SettingsAccessibility.semanticColor(.live, dark: colorSchemeName == .dark)
        case .needsAction:
            return SettingsAccessibility.semanticColor(.warning, dark: colorSchemeName == .dark)
        case .blocked:
            return SettingsAccessibility.semanticColor(.unavailable, dark: colorSchemeName == .dark)
        }
    }

    private var symbol: String {
        switch state.state {
        case .granted: return "checkmark.circle.fill"
        case .needsAction: return "exclamationmark.circle.fill"
        case .blocked: return "xmark.circle.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Label(state.label, systemImage: symbol)
                    .font(.caption)
                    .foregroundStyle(tint)
            }

            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 25)

            HStack(spacing: 8) {
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityHint(primaryHint ?? "")
                if let secondaryTitle, secondaryTitle != primaryTitle {
                    Button(secondaryTitle, action: secondaryAction)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityHint(secondaryHint ?? "")
                }
            }
            .padding(.leading, 25)
        }
    }
}

extension RoutingGroup {
    var groupsPresentationSummary: GroupsPresentation.GroupSummary {
        GroupsPresentation.GroupSummary(
            id: id,
            name: name,
            customIcon: icon,
            shortcutName: shortcut?.displayName,
            virtualDeviceUID: virtualDeviceUID,
            isEnabled: isEnabled,
            appBundleIDs: apps.map(\.bundleID)
        )
    }
}

/// Asynchronous, cached installed-app artwork for group cards. Lookups never
/// run synchronously from `body`; unavailable artwork falls back to the saved
/// custom icon or the default glyph.
final class GroupArtworkStore: ObservableObject {
    static let shared = GroupArtworkStore()

    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var availableBundleIDs: Set<String> = []

    private var requested: Set<String> = []
    private var installedURLs: [String: URL]?
    private var loadingCatalog = false

    private init() {}

    func request(_ bundleIDs: [String]) {
        let new = bundleIDs.filter { !$0.isEmpty && !requested.contains($0) }
        guard !new.isEmpty else { return }
        requested.formUnion(new)
        if let installedURLs {
            resolve(new, using: installedURLs)
        } else if !loadingCatalog {
            loadingCatalog = true
            Task.detached(priority: .utility) {
                let catalog = AppCandidate.installed()
                let urls = Dictionary(catalog.compactMap { entry -> (String, URL)? in
                    guard let url = entry.url else { return nil }
                    return (entry.id, url)
                }, uniquingKeysWith: { first, _ in first })
                DispatchQueue.main.async {
                    GroupArtworkStore.shared.finishLoadingCatalog(urls)
                }
            }
        }
    }

    private func finishLoadingCatalog(_ urls: [String: URL]) {
        loadingCatalog = false
        installedURLs = urls
        resolve(Array(requested), using: urls)
    }

    private func resolve(_ bundleIDs: [String], using urls: [String: URL]) {
        for bundleID in bundleIDs {
            guard images[bundleID] == nil, let url = urls[bundleID] else { continue }
            images[bundleID] = NSWorkspace.shared.icon(forFile: url.path)
            availableBundleIDs.insert(bundleID)
        }
    }
}

struct GroupCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var artworkStore = GroupArtworkStore.shared
    let group: RoutingGroup
    let edit: () -> Void
    @Environment(\.colorScheme) private var colorSchemeName

    private var isTransmitting: Bool {
        model.liveGroups.contains(group)
    }

    private var route: RouteStatus? {
        model.routeStatus(for: group.id)
    }

    private var accent: Color {
        isTransmitting
            ? SettingsAccessibility.semanticGroupsColor(for: .live, dark: colorSchemeName == .dark)
            : SettingsAccessibility.semanticGroupsColor(for: .muted, dark: colorSchemeName == .dark)
    }

    private var summary: GroupsPresentation.GroupSummary {
        group.groupsPresentationSummary
    }

    private var missingUIDs: Set<String> {
        model.virtualDeviceMissingUIDs
    }

    private var badge: GroupsPresentation.ShortcutBadge {
        GroupsPresentation.shortcutBadge(group.shortcut?.displayName)
    }

    private var microphone: GroupsPresentation.MicrophonePresentation {
        GroupsPresentation.microphone(
            virtualDeviceUID: group.virtualDeviceUID,
            deviceName: group.virtualDeviceUID.flatMap { model.virtualDeviceByName[$0] },
            missingUIDs: missingUIDs
        )
    }

    private var status: GroupsPresentation.GroupStatus {
        GroupsPresentation.status(.init(
            group: summary,
            isTransmitting: isTransmitting,
            pushToMute: model.pushToMute,
            routingEnabled: model.routingEnabled,
            globallySuppressed: model.routerStatus.isGloballySuppressed,
            hasRoute: route != nil,
            outputHealthy: route?.outputHealthy,
            missingUIDs: missingUIDs
        ))
    }

    private var liveConsumers: [ResolvedConsumer] {
        guard let uid = group.virtualDeviceUID else { return [] }
        return model.liveConsumers(for: uid)
    }

    private var artworkBundleIDs: [String] {
        liveConsumers.map(\.bundleID) + group.apps.map(\.bundleID)
    }

    private var microphoneSubtitle: String {
        GroupsPresentation.microphoneSubtitle(
            label: microphone.label,
            liveAppNames: liveConsumers.map(\.displayName)
        )
    }

    private var icon: GroupsPresentation.IconPresentation {
        GroupsPresentation.icon(
            customIcon: group.icon,
            appBundleIDs: artworkBundleIDs,
            availableArtworkBundleIDs: artworkStore.availableBundleIDs
        )
    }

    private var statusColor: Color {
        SettingsAccessibility.semanticGroupsColor(
            for: status.tone,
            dark: colorSchemeName == .dark
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Button(action: edit) {
                    HStack(spacing: 10) {
                        iconView
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.displayName)
                                .font(.headline)
                                .lineLimit(2)
                            Text(microphoneSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        shortcutKeycap
                        Text(status.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(statusColor)
                            .frame(width: 54, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit \(group.displayName)")
                .accessibilityValue("Virtual microphone: \(microphoneSubtitle). \(badge.accessibilityLabel). \(status.title). \(status.detail)")
                .accessibilityHint(SettingsAccessibility.groupEditorHint(isOpen: false))
                .help("Edit \(group.displayName) • \(badge.accessibilityLabel)")

                Toggle("", isOn: Binding(
                    get: { group.isEnabled },
                    set: { model.setGroupEnabled(group.id, $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)
                .accessibilityLabel(GroupsPresentation.enableSwitchLabel(for: group.displayName))
                .accessibilityHint(SettingsAccessibility.enableGroupHint(isEnabled: group.isEnabled))
                .help(GroupsPresentation.enableSwitchHelp(isEnabled: group.isEnabled))

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: edit)
                    .accessibilityHidden(true)
            }

            let issues = GroupsPresentation.conflicts(
                for: summary, in: model.groups.map(\.groupsPresentationSummary), missingUIDs: missingUIDs
            )
            if let message = issues.first?.message ?? (status.tone == .warning ? status.detail : nil) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(SettingsAccessibility.semanticGroupsColor(for: .warning, dark: colorSchemeName == .dark))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: artworkBundleIDs) {
            artworkStore.request(artworkBundleIDs)
        }
        .focusSection()
    }

    @ViewBuilder
    private var iconView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isTransmitting ? RouterPalette.activeGreen.opacity(0.20) : RouterPalette.strongBackground)
            if let bundleID = icon.artworkBundleID, let image = artworkStore.images[bundleID] {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 26, height: 26)
            } else {
                Text(icon.glyph)
                    .font(.system(size: 19))
            }
        }
        .frame(width: 38, height: 38)
        .accessibilityHidden(true)
    }

    private var shortcutKeycap: some View {
        HStack(spacing: 5) {
            Image(systemName: "keyboard")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(GroupsPresentation.keycap(badge.text))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(badge.isAssigned ? .primary : .secondary)
                .lineLimit(2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(badge.isAssigned ? RouterPalette.strongBackground : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(RouterPalette.hairline)
                )
        }
        .frame(maxWidth: 125, alignment: .trailing)
    }

}

/// Resolve by ID on every update so that the sheet never edits a stale copy.
struct GroupEditor: View {
    @ObservedObject var model: AppModel
    let selection: GroupEditorState

    var body: some View {
        Group {
            if let group = model.groups.first(where: { $0.id == selection.id }) {
                GroupEditorFields(model: model, group: group, editor: selection)
            }
        }
        .onDisappear {
            if model.recordingGroupID == selection.id { model.cancelRecordingShortcut() }
        }
    }
}

private struct GroupEditorFields: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var artworkStore = GroupArtworkStore.shared
    let group: RoutingGroup
    @Environment(\.colorScheme) private var colorSchemeName
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: GroupEditorState

    private var isRecording: Bool {
        model.recordingGroupID == group.id
    }

    private var isTransmitting: Bool {
        model.liveGroups.contains(group)
    }

    private var route: RouteStatus? {
        model.routeStatus(for: group.id)
    }

    private var summary: GroupsPresentation.GroupSummary {
        group.groupsPresentationSummary
    }

    private var allSummaries: [GroupsPresentation.GroupSummary] {
        model.groups.map(\.groupsPresentationSummary)
    }

    private var missingUIDs: Set<String> {
        model.virtualDeviceMissingUIDs
    }

    private var microphone: GroupsPresentation.MicrophonePresentation {
        GroupsPresentation.microphone(
            virtualDeviceUID: group.virtualDeviceUID,
            deviceName: group.virtualDeviceUID.flatMap { model.virtualDeviceByName[$0] },
            missingUIDs: missingUIDs
        )
    }

    private var shortcutConflict: GroupsPresentation.GroupConflict? {
        GroupsPresentation.shortcutConflict(for: summary, in: allSummaries)
    }

    private var microphoneConflict: GroupsPresentation.GroupConflict? {
        GroupsPresentation.microphoneConflict(for: summary, in: allSummaries, missingUIDs: missingUIDs)
    }

    private var deviceMissing: Bool {
        guard let uid = group.virtualDeviceUID else { return false }
        return missingUIDs.contains(uid)
    }

    private var availableMicName: String? {
        guard !microphone.isUnassigned, !microphone.isUnavailable else { return nil }
        return microphone.label
    }

    private var liveConsumers: [ResolvedConsumer] {
        guard let uid = group.virtualDeviceUID else { return [] }
        return model.liveConsumers(for: uid)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit Group")
                .font(.title2.weight(.semibold))
            outputMeter
            Divider()
            ScrollView {
                fields.padding(.horizontal, 2)
            }
            Divider()
            HStack {
                Button("Remove Group…", role: .destructive) { editor.confirmRemoval = true }
                    .disabled(isRecording)
                    .accessibilityHint(SettingsAccessibility.removeGroupHint())
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRecording)
                    .accessibilityHint(SettingsAccessibility.groupEditorHint(isOpen: true))
            }
        }
        .padding(20)
        .frame(width: 540, height: 460)
        .onExitCommand {
            if isRecording { model.cancelRecordingShortcut() } else { dismiss() }
        }
        .onAppear {
            model.refreshLiveConsumers()
        }
        .task(id: liveConsumers.map(\.bundleID)) {
            artworkStore.request(liveConsumers.map(\.bundleID))
        }
        .alert("Remove \(group.displayName)?", isPresented: $editor.confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                dismiss()
                model.removeGroup(group.id)
            }
        } message: {
            Text("This removes the group, shortcut and microphone assignment. This cannot be undone.")
        }
    }

    private var outputMeter: some View {
        let outputLevel = isTransmitting ? model.outputPeak(for: group.id) : 0
        return HStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text("Output")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            LevelMeter(
                level: outputLevel,
                isActive: isTransmitting,
                tint: SettingsAccessibility.semanticGroupsColor(for: .live, dark: colorSchemeName == .dark)
            )
            Text(routeHealthText)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(route?.outputHealthy == false ? SettingsAccessibility.semanticGroupsColor(for: .warning, dark: colorSchemeName == .dark) : Color.secondary.opacity(0.65))
                .frame(width: 40, alignment: .trailing)
        }
        .help(route?.outputHealthy == false ? "Virtual output unavailable" : "Virtual output level and health")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.displayName). \(SettingsAccessibility.outputHealthAccessibilityLabel(healthy: route?.outputHealthy))")
        .accessibilityValue(SettingsAccessibility.meterLabel(prefix: "Output", level: outputLevel, isActive: isTransmitting))

    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Text("Name")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 92, alignment: .leading)
                TextField("Group name", text: Binding(
                    get: { group.name },
                    set: { model.setGroupName(group.id, $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit { if !isRecording { dismiss() } }
                .accessibilityLabel("Group name")
                .accessibilityHint(SettingsAccessibility.groupNameFieldHint())
            }

            HStack(spacing: 10) {
                Text("Icon")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 92, alignment: .leading)
                TextField("Emoji", text: Binding(
                    get: { group.icon },
                    set: { model.setGroupIcon(group.id, $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(width: 64)
                .accessibilityLabel("Group icon")
                .accessibilityHint(SettingsAccessibility.groupIconFieldHint())
                Text("One emoji or 1–4 characters. Used when app artwork is unavailable.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text("Shortcut")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 92, alignment: .leading)
                    Text(group.shortcut?.displayName ?? "No shortcut set")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(group.shortcut == nil ? .secondary : .primary)
                    Spacer()
                    Button(isRecording ? "Cancel" : "Record") {
                        if isRecording {
                            model.cancelRecordingShortcut()
                        } else {
                            model.beginRecordingShortcut(for: group.id)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityHint(SettingsAccessibility.shortcutRecordingHint(isRecording: isRecording))

                    if group.shortcut != nil && !isRecording {
                        Button("Clear") {
                            model.clearShortcut(for: group.id)
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(SettingsAccessibility.semanticGroupsColor(for: .warning, dark: colorSchemeName == .dark))
                        .accessibilityHint(SettingsAccessibility.clearShortcutHint())
                    }
                }

                if let error = model.shortcutError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(SettingsAccessibility.semanticColor(.unavailable, dark: colorSchemeName == .dark))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let conflict = shortcutConflict {
                    conflictRow(conflict)
                }

                if isRecording {
                    HStack(spacing: 7) {
                        ProgressView()
                            .controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Recording shortcut…")
                                .font(.caption.weight(.semibold))
                            Text("Press the keys you want and release everything. Modifiers alone work (for example Left Option). Escape cancels.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(RouterPalette.accent.opacity(0.10)))
                }

                HStack(spacing: 8) {
                    Text("Uses global, listen-only detection. The shortcut still reaches the app in front of MicRouter.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("Examples") { editor.showShortcutHelp.toggle() }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .padding(.trailing, 2)
                        .accessibilityHint(SettingsAccessibility.shortcutExamplesHint(isShowing: editor.showShortcutHelp))
                }

                if editor.showShortcutHelp {
                    VStack(alignment: .leading, spacing: 4) {
                        ShortcutExampleRow(keys: "Left Option", meaning: model.pushToMute ? "Mute Roblox by default" : "Roblox on by default")
                        ShortcutExampleRow(keys: "Right Option", meaning: model.pushToMute ? "Mute Discord by default" : "Discord on by default")
                        ShortcutExampleRow(keys: "Left Control + Space", meaning: "Key combination shortcut")
                        ShortcutExampleRow(keys: "Left Option + Left Shift", meaning: "Modifier chord")
                        ShortcutExampleRow(keys: "Both Options", meaning: "No route — both silent")
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(RouterPalette.subtleBackground))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text("Virtual mic")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 92, alignment: .leading)
                    Picker("Virtual microphone", selection: Binding(
                        get: { microphone.pickerSelection },
                        set: { model.setVirtualDevice(for: group.id, to: $0.isEmpty ? nil : $0) }
                    )) {
                        Text("Not selected").tag("")
                        if let uid = group.virtualDeviceUID, deviceMissing {
                            Text("Unavailable device").tag(uid)
                        }
                        ForEach(model.virtualDevices) { device in
                            if let owner = model.groups.first(where: { $0.id != group.id && $0.virtualDeviceUID == device.uid }) {
                                Text("\(device.displayName) · \(owner.displayName)").tag(device.uid).disabled(true)
                            } else {
                                Text(device.displayName).tag(device.uid)
                            }
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityHint(SettingsAccessibility.virtualMicrophonePickerHint())
                }

                if let conflict = microphoneConflict {
                    conflictRow(conflict)
                }
            }

            Divider()

            liveConsumersCard

            Text(microphone.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Modeled on QuietHold's AppsListCard (Sources/QuietHoldApp/SettingsView.swift).
    private var liveConsumersCard: some View {
        let consumers = liveConsumers
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(RouterPalette.accent)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(RouterPalette.accent.opacity(0.14))
                        )
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(GroupsPresentation.liveConsumersTitle)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        Text(GroupsPresentation.liveConsumersCountText(consumers.count))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let micName = availableMicName {
                        Button("Copy Mic Name") {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            pasteboard.setString(micName, forType: .string)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityHint(SettingsAccessibility.copyMicNameHint(micName: micName))
                    }
                    Button {
                        model.refreshLiveConsumers()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRecording)
                    .help("Refresh apps using this mic")
                    .accessibilityLabel("Refresh apps using this mic")
                    .accessibilityHint(SettingsAccessibility.liveConsumersRefreshHint())
                }

                Divider()

                if consumers.isEmpty {
                    Text(GroupsPresentation.liveConsumersEmptyMessage(micName: availableMicName))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 6) {
                        ForEach(consumers) { consumer in
                            HStack(alignment: .center, spacing: 8) {
                                if let image = artworkStore.images[consumer.bundleID] {
                                    Image(nsImage: image)
                                        .resizable()
                                        .interpolation(.high)
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 24, height: 24)
                                        .accessibilityHidden(true)
                                } else {
                                    Image(systemName: "app.dashed")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24)
                                        .accessibilityHidden(true)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(consumer.displayName)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    Text(consumer.bundleID)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                            }
                            .help(consumer.bundleID)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(consumer.displayName) (\(consumer.bundleID))")
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(RouterPalette.subtleBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(RouterPalette.hairline)
            )

            Text(GroupsPresentation.liveConsumersExplanation)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func conflictRow(_ conflict: GroupsPresentation.GroupConflict) -> some View {
        Label(conflict.message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(SettingsAccessibility.semanticGroupsColor(for: .warning, dark: colorSchemeName == .dark))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 102)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(conflict.message)
    }

    private var routeHealthText: String {
        guard let route else { return "" }
        if !route.outputHealthy { return "ERR" }
        if route.overflows > 0 || route.underruns > 0 { return "ok" }
        return "ok"
    }
}

struct ShortcutExampleRow: View {
    let keys: String
    let meaning: String

    var body: some View {
        HStack(spacing: 8) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(RouterPalette.strongBackground))
            Text(meaning)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

struct LevelMeter: View {
    let level: Float
    let isActive: Bool
    let tint: Color
    @Environment(\.colorScheme) private var colorSchemeName

    private let segmentCount = 14

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<segmentCount, id: \.self) { index in
                let threshold = Float(index + 1) / Float(segmentCount)
                let lit = isActive && level >= threshold * 0.92 && level > 0.002
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(lit ? segmentColor(index: index) : Color.primary.opacity(0.10))
                    .frame(height: 7)
            }
        }
        .frame(maxWidth: .infinity)
        .opacity(isActive ? 1 : 0.6)
    }

    private func segmentColor(index: Int) -> Color {
        let fraction = Float(index) / Float(segmentCount)
        let dark = colorSchemeName == .dark
        if fraction > 0.83 { return SettingsAccessibility.semanticColor(.unavailable, dark: dark) }
        if fraction > 0.62 { return SettingsAccessibility.semanticColor(.warning, dark: dark) }
        return tint
    }
}

struct NoticeBanner: View {
    enum Style { case info, warning }

    let style: Style
    let title: String
    let message: String
    @Environment(\.colorScheme) private var colorSchemeName

    private var tint: Color {
        switch style {
        case .info:
            return SettingsAccessibility.semanticColor(.ready, dark: colorSchemeName == .dark)
        case .warning:
            return SettingsAccessibility.semanticColor(.warning, dark: colorSchemeName == .dark)
        }
    }

    private var icon: String {
        style == .info ? "info.circle.fill" : "exclamationmark.triangle.fill"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.25)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(message)")
    }
}
