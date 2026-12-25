import Foundation

/// Only the two built-in groups participate. Their names and order can change.
public struct NativeMigration: Codable, Equatable, Sendable {
    private let roblox: String?
    private let discord: String?
    private static let ids = [AppSettings.robloxGroupID, AppSettings.discordGroupID]
    private static let native = ["com.microuter.microphone.1", "com.microuter.microphone.2"]

    /// Reserve stable UIDs even before installation. Engine validation still
    /// requires complete live pairs before it can open either enabled route.
    public static var defaultGroups: [RoutingGroup] {
        AppSettings.defaultGroups.map { group in
            var copy = group
            if let index = ids.firstIndex(of: group.id) { copy.virtualDeviceUID = native[index] }
            return copy
        }
    }

    private static func indices(_ groups: [RoutingGroup]) -> [Int]? {
        let matches = ids.map { id in groups.indices.filter { groups[$0].id == id } }
        guard matches.allSatisfy({ $0.count == 1 }) else { return nil }
        return matches.map { $0[0] }
    }

    /// Preview a complete transition before changing either assignment.
    public static func transition(_ groups: [RoutingGroup], restoring previous: NativeMigration?,
                                  available: [AudioDeviceInfo]) -> [RoutingGroup]? {
        guard let indices = indices(groups) else { return nil }
        let current = indices.map { groups[$0].virtualDeviceUID }
        let targets: [String?]
        if let previous {
            guard current == native else { return nil }
            targets = [previous.roblox, previous.discord]
        } else {
            targets = native.map { Optional($0) }
        }
        let requested = targets.compactMap { $0 }
        let availableUIDs = Set(available.filter(\.isAlive).map(\.uid))
        let reserved = Set(groups.filter { !ids.contains($0.id) }.compactMap(\.virtualDeviceUID))
        guard current != targets, Set(requested).count == requested.count,
              availableUIDs.isSuperset(of: requested), reserved.isDisjoint(with: requested)
        else { return nil }
        var updated = groups
        for (index, uid) in zip(indices, targets) { updated[index].virtualDeviceUID = uid }
        return updated
    }

    public static func usesNativePair(_ groups: [RoutingGroup]) -> Bool {
        guard let indices = indices(groups) else { return false }
        return indices.map { groups[$0].virtualDeviceUID } == native
    }

    public static func snapshot(_ groups: [RoutingGroup]) -> NativeMigration? {
        guard let indices = indices(groups) else { return nil }
        return NativeMigration(roblox: groups[indices[0]].virtualDeviceUID,
                               discord: groups[indices[1]].virtualDeviceUID)
    }
}
