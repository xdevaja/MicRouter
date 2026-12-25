import Foundation

// Ported from QuietHold's TargetResolver (Sources/QuietHoldCore/Targeting.swift)
// and adapted for MicRouter's multi-device virtual microphone routing.

public struct LiveConsumer: Equatable, Sendable {
    public let bundleID: String
    public let name: String
    public let pid: Int32
    public let deviceUID: String

    public init(bundleID: String, name: String, pid: Int32, deviceUID: String) {
        self.bundleID = bundleID
        self.name = name
        self.pid = pid
        self.deviceUID = deviceUID
    }

    public var displayName: String {
        name.isEmpty ? bundleID : name
    }
}

public struct ResolvedConsumer: Equatable, Sendable, Identifiable {
    public let bundleID: String
    public let name: String

    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }

    public var displayName: String {
        name.isEmpty ? bundleID : name
    }
}

/// Pure grouping and filtering for live Core Audio input consumers.
/// Read-only inspection only; never alters routing or restricts other apps.
public enum ConsumerResolver {
    public static let ownBundleID = "com.microuter.app"
    public static let driverBundleID = "com.microuter.audiodriver"

    /// True when a consumer process belongs to the app or one of its helper
    /// processes (for example `com.hnc.Discord.helper.Renderer` belongs to
    /// `com.hnc.Discord`).
    public static func belongs(_ consumerBundleID: String, to appBundleID: String) -> Bool {
        guard !consumerBundleID.isEmpty, !appBundleID.isEmpty else { return false }
        if consumerBundleID == appBundleID { return true }
        if consumerBundleID.hasPrefix(appBundleID + ".") { return true }
        if appBundleID.hasPrefix(consumerBundleID + ".") { return true }
        return false
    }

    /// Groups live microphone consumers per app. Helper processes are folded
    /// into their parent app via `belongs`; a helper with no parent consumer
    /// stays its own app. MicRouter itself, its driver and consumers without a
    /// bundle ID are ignored. Results are sorted case-insensitively by name,
    /// then bundle ID.
    public static func liveApps(from consumers: [LiveConsumer]) -> [ResolvedConsumer] {
        var seenProcesses = Set<String>()
        var valid: [LiveConsumer] = []
        for consumer in consumers {
            let bundleID = consumer.bundleID
            guard !bundleID.isEmpty,
                  bundleID != ownBundleID,
                  bundleID != driverBundleID else { continue }
            // Keep the first observation of each (bundle ID, pid) pair.
            let processKey = "\(bundleID)#\(consumer.pid)"
            guard seenProcesses.insert(processKey).inserted else { continue }
            valid.append(consumer)
        }

        // Group consumers that belong to the same app (prefix/helper
        // relationship), preserving input order inside each group.
        var parent = Array(valid.indices)
        func root(_ index: Int) -> Int {
            var current = index
            while parent[current] != current { current = parent[current] }
            var walk = index
            while parent[walk] != walk {
                let next = parent[walk]
                parent[walk] = current
                walk = next
            }
            return current
        }
        func union(_ lhs: Int, _ rhs: Int) {
            let lhsRoot = root(lhs)
            let rhsRoot = root(rhs)
            if lhsRoot != rhsRoot {
                parent[max(lhsRoot, rhsRoot)] = min(lhsRoot, rhsRoot)
            }
        }
        for i in valid.indices {
            for j in valid.indices where j > i {
                if belongs(valid[i].bundleID, to: valid[j].bundleID) {
                    union(i, j)
                }
            }
        }
        var grouped: [Int: [LiveConsumer]] = [:]
        for index in valid.indices {
            grouped[root(index), default: []].append(valid[index])
        }
        let groups = grouped.keys.sorted().compactMap { grouped[$0] }

        let apps: [ResolvedConsumer] = groups.map { group in
            let representative = group
                .map(\.bundleID)
                .min { lhs, rhs in
                    if lhs.count != rhs.count { return lhs.count < rhs.count }
                    return lhs < rhs
                } ?? group[0].bundleID
            let representativeConsumers = group.filter { $0.bundleID == representative }
            let name = representativeConsumers.first { !$0.name.isEmpty }?.name
                ?? group.first { !$0.name.isEmpty }?.name
                ?? representative
            return ResolvedConsumer(bundleID: representative, name: name)
        }

        return apps.sorted { lhs, rhs in
            let byName = lhs.name.compare(rhs.name, options: [.caseInsensitive])
            if byName != .orderedSame { return byName == .orderedAscending }
            let byID = lhs.bundleID.compare(rhs.bundleID, options: [.caseInsensitive])
            if byID != .orderedSame { return byID == .orderedAscending }
            return lhs.bundleID < rhs.bundleID
        }
    }

    /// Groups raw consumers by virtual device UID and resolves each device's
    /// active apps independently.
    public static func liveAppsByDeviceUID(from consumers: [LiveConsumer]) -> [String: [ResolvedConsumer]] {
        let grouped = Dictionary(grouping: consumers.filter { !$0.deviceUID.isEmpty }, by: \.deviceUID)
        var result: [String: [ResolvedConsumer]] = [:]
        for (deviceUID, deviceConsumers) in grouped {
            let resolved = liveApps(from: deviceConsumers)
            if !resolved.isEmpty {
                result[deviceUID] = resolved
            }
        }
        return result
    }
}
