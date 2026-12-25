/// Ignore meter fluctuations. Only routing changes should redraw the menu bar.
public enum MenuIndicator: Equatable {
    case idle
    case off
    case muted(String)
    case ready
    case multiple(names: [String], icons: [String])
    public enum Branch: Equatable { case left, right, custom }
    case live(name: String, icon: String, branch: Branch)

    /// The assigned virtual microphone selects the menu bar branch:
    /// MicRouter 1 fills the left circle, MicRouter 2 the right;
    /// unassigned groups and other virtual devices use the solid fork.
    public static func branch(for group: RoutingGroup) -> Branch {
        switch group.virtualDeviceUID {
        case "com.microuter.microphone.1": return .left
        case "com.microuter.microphone.2": return .right
        default: return .custom
        }
    }

    public func badge(showGroupIcon: Bool) -> String {
        guard showGroupIcon else { return "" }
        switch self {
        case .live(_, let icon, _): return String(icon.prefix(4))
        case .multiple(_, let icons):
            return icons.prefix(2).joined() + (icons.count > 2 ? "+\(icons.count - 2)" : "")
        default: return ""
        }
    }

    public init(status: RoutingStatus, groups: [RoutingGroup], enabled: Bool, pushToMute: Bool = false) {
        let live = status.routes.filter(\.isTransmitting)
        let active = live.compactMap { route in groups.first { $0.id == route.id && $0.isEnabled } }
        if !groups.contains(where: \.isEnabled) {
            self = .idle
        } else if !enabled {
            self = .off
        } else if !status.phase.isRunning || status.isGloballySuppressed || !status.inputHealthy {
            self = .muted(status.lastError ?? "Audio unavailable")
        } else if active.count != live.count {
            self = .muted("Group unavailable")
        } else if active.count > 1 {
            self = .multiple(names: active.map(\.displayName), icons: active.map(\.icon))
        } else if let id = active.first?.id ?? status.activeGroupID {
            guard let group = groups.first(where: { $0.id == id && $0.isEnabled }) else {
                self = .muted("Group unavailable")
                return
            }
            self = .live(name: group.displayName, icon: group.icon, branch: Self.branch(for: group))
        } else if pushToMute {
            self = .muted("All groups muted")
        } else {
            self = .ready
        }
    }
}
