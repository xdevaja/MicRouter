import Foundation

/// Local setup notes only. A running process or a saved ID does not establish
/// that an app is listening to a particular input.
public struct GroupApplication: Codable, Equatable, Identifiable, Sendable {
    public let bundleID: String
    public let name: String
    public var id: String { bundleID.lowercased() }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.isEmpty ? self.bundleID : name
    }

    fileprivate var selectable: Bool { !id.isEmpty && id != "com.microuter.app" }

    static func unique(_ apps: [Self]) -> [Self] {
        var seen = Set<String>()
        return apps.filter { $0.selectable && seen.insert($0.id).inserted }
    }
}

public struct AppCandidate: Identifiable, Sendable {
    public let app: GroupApplication
    public let url: URL?
    public let running: Bool
    public var id: String { app.id }

    public init(_ app: GroupApplication, url: URL? = nil, running: Bool = false) {
        self.app = app
        self.url = url
        self.running = running
    }

    public func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || app.name.localizedCaseInsensitiveContains(term)
            || app.bundleID.localizedCaseInsensitiveContains(term)
    }

    public static func catalog(running: [Self], installed: [Self], saved: [GroupApplication]) -> [Self] {
        // Prefer the running copy, then installed metadata. Retain missing
        // selections so they can still be reviewed and removed.
        var entries = [String: Self]()
        for entry in running + installed + saved.map({ Self($0) }) {
            guard entry.app.selectable, entries[entry.id] == nil else { continue }
            entries[entry.id] = entry
        }
        return entries.values.sorted {
            if $0.running != $1.running { return $0.running }
            let order = $0.app.name.localizedCaseInsensitiveCompare($1.app.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    public static func application(at url: URL) -> Self? {
        guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              let id = bundle.bundleIdentifier else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        let app = GroupApplication(bundleID: id, name: name)
        return app.selectable ? Self(app, url: url) : nil
    }

    // Search one folder deep without descending into app bundles.
    public static func installed(in roots: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/System/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    ]) -> [Self] {
        var apps = [Self]()
        for root in roots {
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in files.prefix(6000) {
                if files.level >= 2 { files.skipDescendants() }
                if let candidate = application(at: url) { apps.append(candidate) }
            }
        }
        return apps
    }
}
