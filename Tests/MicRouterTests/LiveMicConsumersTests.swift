import Foundation
import MicRouterCore

struct LiveMicConsumersTests {
    func filteringAndDeduplication() {
        let consumers = [
            LiveConsumer(bundleID: "", name: "Unnamed", pid: 10, deviceUID: "mic-1"),
            LiveConsumer(bundleID: ConsumerResolver.ownBundleID, name: "MicRouter", pid: 20, deviceUID: "mic-1"),
            LiveConsumer(bundleID: ConsumerResolver.driverBundleID, name: "MicRouter Audio", pid: 30, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.hnc.Discord", name: "Discord", pid: 40, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.hnc.Discord", name: "Discord Duplicate", pid: 40, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.hnc.Discord", name: "Discord Second Window", pid: 41, deviceUID: "mic-1")
        ]

        let resolved = ConsumerResolver.liveApps(from: consumers)
        expectEqual(resolved, [ResolvedConsumer(bundleID: "com.hnc.Discord", name: "Discord")],
                    "empty, self, driver and duplicate (bundleID, pid) entries are filtered")
    }

    func helperFoldingAndRepresentativeSelection() {
        let consumers = [
            LiveConsumer(bundleID: "com.hnc.Discord.helper.Renderer", name: "Discord Helper", pid: 100, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.hnc.Discord", name: "Discord", pid: 99, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.hnc.Discord.helper.Plugin", name: "", pid: 101, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.zoom.xos.helper", name: "Zoom Helper", pid: 200, deviceUID: "mic-1")
        ]

        let resolved = ConsumerResolver.liveApps(from: consumers)
        expectEqual(resolved, [
            ResolvedConsumer(bundleID: "com.hnc.Discord", name: "Discord"),
            ResolvedConsumer(bundleID: "com.zoom.xos.helper", name: "Zoom Helper")
        ], "helpers fold into parent while orphan helpers remain standalone")

        expect(ConsumerResolver.belongs("com.hnc.Discord.helper.Renderer", to: "com.hnc.Discord"),
               "helper belongs to parent bundle ID")
        expect(ConsumerResolver.belongs("com.hnc.Discord", to: "com.hnc.Discord.helper"),
               "belongs is symmetric for prefix hierarchy")
        expect(!ConsumerResolver.belongs("com.hnc.Discord2", to: "com.hnc.Discord"),
               "non-dot prefix does not match unrelated bundle ID")
        expect(!ConsumerResolver.belongs("", to: "com.hnc.Discord"),
               "empty bundle ID never matches")
    }

    func representativeNameFallback() {
        let consumers = [
            LiveConsumer(bundleID: "com.example.App", name: "", pid: 10, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.example.App.helper", name: "Example Helper", pid: 11, deviceUID: "mic-1")
        ]
        let resolved = ConsumerResolver.liveApps(from: consumers)
        expectEqual(resolved, [ResolvedConsumer(bundleID: "com.example.App", name: "Example Helper")],
                    "shortest bundle ID wins and borrows non-empty name from group when its own is empty")

        let allEmpty = [
            LiveConsumer(bundleID: "com.example.Silent.helper", name: "", pid: 20, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.example.Silent", name: "", pid: 21, deviceUID: "mic-1")
        ]
        expectEqual(ConsumerResolver.liveApps(from: allEmpty),
                    [ResolvedConsumer(bundleID: "com.example.Silent", name: "com.example.Silent")],
                    "falls back to representative bundle ID when all names are empty")
    }

    func sortingAndMultiDeviceGrouping() {
        let consumers = [
            LiveConsumer(bundleID: "com.zeta.App", name: "zeta", pid: 1, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.alpha.b", name: "Alpha", pid: 2, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.alpha.a", name: "alpha", pid: 3, deviceUID: "mic-1"),
            LiveConsumer(bundleID: "com.roblox.RobloxPlayer", name: "Roblox", pid: 4, deviceUID: "mic-2"),
            LiveConsumer(bundleID: "com.roblox.RobloxPlayer.helper", name: "Roblox Helper", pid: 5, deviceUID: "mic-2"),
            LiveConsumer(bundleID: ConsumerResolver.ownBundleID, name: "MicRouter", pid: 6, deviceUID: "mic-3"),
            LiveConsumer(bundleID: "com.orphan.App", name: "Orphan", pid: 7, deviceUID: "")
        ]

        let byUID = ConsumerResolver.liveAppsByDeviceUID(from: consumers)
        expectEqual(byUID.keys.sorted(), ["mic-1", "mic-2"],
                    "devices with only ignored consumers and empty UIDs are omitted")
        expectEqual(byUID["mic-1"], [
            ResolvedConsumer(bundleID: "com.alpha.a", name: "alpha"),
            ResolvedConsumer(bundleID: "com.alpha.b", name: "Alpha"),
            ResolvedConsumer(bundleID: "com.zeta.App", name: "zeta")
        ], "sorted case-insensitively by name, then bundle ID")
        expectEqual(byUID["mic-2"], [
            ResolvedConsumer(bundleID: "com.roblox.RobloxPlayer", name: "Roblox")
        ], "each device UID groups its own consumers independently")
    }
}
