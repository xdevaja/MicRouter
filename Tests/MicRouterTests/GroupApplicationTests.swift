import Foundation
@testable import MicRouterCore

struct GroupApplicationTests {
    private let game = GroupApplication(bundleID: "org.example.Game", name: "Game")
    private let chat = GroupApplication(bundleID: "org.example.Chat", name: "Voice")
    private let duplicate = GroupApplication(bundleID: "org.example.game", name: "Older Game")
    private let own = GroupApplication(bundleID: "com.microuter.app", name: "MicRouter")

    func discovery() {
        let result = AppCandidate.catalog(
            running: [AppCandidate(game, running: true), AppCandidate(own, running: true)],
            installed: [AppCandidate(duplicate), AppCandidate(chat), AppCandidate(chat)],
            saved: [GroupApplication(bundleID: "org.old", name: "Absent"), chat])
        expectEqual(result.map(\.app.name), ["Game", "Absent", "Voice"])
        expectEqual(result.map(\.running), [true, false, false])
        expect(result.last?.matches("  VOicE ") == true)
        expect(result.last?.matches("example.chat") == true)
        expect(result.last?.matches("game") == false)
        expect(result.first?.matches(" ") == true)
    }

    func installedBundles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["Top.app", "Folder/Nested.app", "Too/Deep/Skip.app", ".Hidden.app", "Top.app/Helper.app"] {
            let directory = root.appendingPathComponent(path).appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = directory.deletingLastPathComponent().deletingPathExtension().lastPathComponent
            let plist = ["CFBundleIdentifier": "org.example." + name, "CFBundleDisplayName": name + " App",
                         "CFBundlePackageType": "APPL"]
            try PropertyListEncoder().encode(plist).write(to: directory.appendingPathComponent("Info.plist"))
        }
        let found = AppCandidate.installed(in: [root])
        expectEqual(found.map(\.app.name).sorted(), ["Nested App", "Top App"])
        expectEqual(found.map(\.id).sorted(), ["org.example.nested", "org.example.top"])
        expect(AppCandidate.application(at: root) == nil)
    }

    func persistence() {
        let suite = "MicRouterTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        let baseline = store.load()
        expect(baseline.groups.allSatisfy { $0.apps.isEmpty })
        var settings = baseline
        settings.groups[0].apps = [game, chat, duplicate, own]
        settings.groups[1].apps = [chat]
        store.save(settings)
        var restored = PreferencesStore(defaults: defaults).load()
        expectEqual(restored.groups[0].apps, [game, chat])
        expectEqual(restored.groups[1].apps, [chat])
        expectEqual(restored.groups.map(\.virtualDeviceUID), baseline.groups.map(\.virtualDeviceUID))
        restored.groups[0].apps = []
        restored.groups[1].apps = []
        store.save(restored)
        expectEqual(store.load(), baseline)
    }
}
