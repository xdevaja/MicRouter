import AppKit
import SwiftUI
import MicRouterCore
import UniformTypeIdentifiers

final class AppPickerDraft: ObservableObject, Identifiable {
    let group: RoutingGroup
    let input: String?
    @Published var query = ""
    @Published var selectedOnly = false
    @Published var selected: [GroupApplication]
    @Published var candidates: [AppCandidate]
    @Published var refreshing = true
    @Published var revision = 0
    @Published var invalidApp = false

    init(group: RoutingGroup, input: String?) {
        self.group = group
        self.input = input
        selected = group.apps
        candidates = group.apps.map { AppCandidate($0) }
    }
}

struct GroupAppPicker: View {
    @ObservedObject var draft: AppPickerDraft
    let save: ([GroupApplication]) -> Void
    @Environment(\.dismiss) private var dismiss

    private var filtered: [AppCandidate] {
        let ids = Set(draft.selected.map(\.id))
        return draft.candidates.filter { (!draft.selectedOnly || ids.contains($0.id)) && $0.matches(draft.query) }
    }

    var body: some View {
        let rows = filtered
        VStack(alignment: .leading, spacing: 14) {
            Label("Apps for \(draft.group.displayName)", systemImage: "square.stack.3d.up")
                .font(.headline).lineLimit(1)
            Text(draft.input.map { "Choose \($0) as the microphone in each app." }
                 ?? "Select an available virtual mic in this group, then choose it in each app.")
            Text("This checklist doesn’t change app settings or restrict access. Any app using the same mic can hear the group.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Search by name or bundle ID", text: $draft.query)
                    .textFieldStyle(.roundedBorder)
                Toggle("Selected (\(draft.selected.count))", isOn: $draft.selectedOnly)
                    .toggleStyle(.button)
                Button { draft.revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh installed and running apps").disabled(draft.refreshing)
            }
            List(rows) { candidate in
                Toggle(isOn: Binding(
                    get: { draft.selected.contains { $0.id == candidate.id } },
                    set: { enabled in
                        draft.selected.removeAll { $0.id == candidate.id }
                        if enabled { draft.selected.append(candidate.app) }
                    }
                )) {
                    HStack(spacing: 10) {
                        if let url = candidate.url {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().frame(width: 28, height: 28)
                        } else {
                            Image(systemName: "app.dashed").frame(width: 28, height: 28)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.app.name).fontWeight(.medium)
                            Text(candidate.app.bundleID).font(.caption).foregroundStyle(.secondary)
                        }.lineLimit(1)
                        Spacer()
                        if candidate.running {
                            Text("Running").help("Running at last refresh. Microphone use is unknown.")
                        } else if candidate.url == nil && !draft.refreshing {
                            Text("Outside scan")
                        }
                    }
                    .font(.callout).padding(.vertical, 3).contentShape(Rectangle())
                }
                .toggleStyle(.checkbox)
            }
            .listStyle(.inset)
            .overlay {
                if rows.isEmpty {
                    if draft.refreshing { ProgressView("Finding apps…") }
                    else { Text(draft.selectedOnly && draft.selected.isEmpty ? "No apps selected" : "No matching apps").foregroundStyle(.secondary) }
                }
            }
            HStack {
                Button("Other App…", action: chooseApp).disabled(draft.refreshing)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(draft.selected); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 510, height: 520)
        .alert("Choose an app with a bundle ID other than MicRouter.", isPresented: $draft.invalidApp) {}
        .task(id: draft.revision) {
            draft.refreshing = true
            let installed = await Task.detached(priority: .utility) { AppCandidate.installed() }.value
            guard !Task.isCancelled else { return }
            let running = NSWorkspace.shared.runningApplications.compactMap { process -> AppCandidate? in
                guard process.activationPolicy == .regular, let id = process.bundleIdentifier else { return nil }
                return AppCandidate(GroupApplication(bundleID: id, name: process.localizedName ?? id),
                                    url: process.bundleURL, running: true)
            }
            draft.candidates = AppCandidate.catalog(running: running, installed: installed, saved: draft.group.apps + draft.selected)
            draft.refreshing = false
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Add"
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let entry = AppCandidate.application(at: url) else { draft.invalidApp = true; return }
        draft.candidates.removeAll { $0.id == entry.id && !$0.running }
        if !draft.candidates.contains(where: { $0.id == entry.id }) { draft.candidates.insert(entry, at: 0) }
        if !draft.selected.contains(where: { $0.id == entry.id }) { draft.selected.append(entry.app) }
        draft.query = ""
        draft.selectedOnly = true
    }
}
