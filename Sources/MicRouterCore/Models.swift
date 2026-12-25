import Foundation

/// Side-specific modifier state. The raw bits intentionally match the
/// device-dependent modifier bits found in `CGEventFlags` so event-tap state
/// can be mapped without losing left/right information.
public struct ModifierSet: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static let leftControl  = ModifierSet(rawValue: 0x0000_0001)
    public static let leftShift    = ModifierSet(rawValue: 0x0000_0002)
    public static let rightShift   = ModifierSet(rawValue: 0x0000_0004)
    public static let leftCommand  = ModifierSet(rawValue: 0x0000_0008)
    public static let rightCommand = ModifierSet(rawValue: 0x0000_0010)
    public static let leftOption   = ModifierSet(rawValue: 0x0000_0020)
    public static let rightOption  = ModifierSet(rawValue: 0x0000_0040)
    public static let rightControl = ModifierSet(rawValue: 0x0000_2000)
    public static let function     = ModifierSet(rawValue: 0x0080_0000)

    public static let allKnown: ModifierSet = [
        .leftControl, .leftShift, .rightShift, .leftCommand, .rightCommand,
        .leftOption, .rightOption, .rightControl, .function
    ]

    /// Extract only the side-specific modifier bits we understand. Other flag
    /// bits (caps lock, numeric pad, non-coalesced, device-independent option,
    /// etc.) must not affect shortcut matching.
    public init(cgFlagsRawValue: UInt64) {
        self.rawValue = cgFlagsRawValue & ModifierSet.allKnown.rawValue
    }

    public var isEmpty: Bool { rawValue == 0 }

    public var orderedNames: [String] {
        let table: [(ModifierSet, String)] = [
            (.leftControl, "Left Control"),
            (.rightControl, "Right Control"),
            (.leftOption, "Left Option"),
            (.rightOption, "Right Option"),
            (.leftShift, "Left Shift"),
            (.rightShift, "Right Shift"),
            (.leftCommand, "Left Command"),
            (.rightCommand, "Right Command"),
            (.function, "Fn")
        ]
        return table.compactMap { contains($0.0) ? $0.1 : nil }
    }

    public var displayName: String {
        let names = orderedNames
        return names.isEmpty ? "None" : names.joined(separator: " + ")
    }
}

/// A push-to-talk shortcut. `keyCode == nil` means a modifier-only shortcut.
public struct KeyShortcut: Codable, Hashable, Sendable {
    public var modifiers: ModifierSet
    public var keyCode: UInt16?

    public init(modifiers: ModifierSet, keyCode: UInt16? = nil) {
        self.modifiers = modifiers
        self.keyCode = keyCode
    }

    public var isModifierOnly: Bool { keyCode == nil }

    public var isValid: Bool {
        if keyCode != nil { return true }
        return !modifiers.isEmpty
    }

    public var displayName: String {
        guard isValid else { return "Not set" }
        if let keyCode {
            let key = KeyCodeNames.name(for: keyCode)
            let mods = modifiers.orderedNames
            return (mods + [key]).joined(separator: " + ")
        }
        return modifiers.displayName
    }

    public static let leftOption = KeyShortcut(modifiers: .leftOption)
    public static let rightOption = KeyShortcut(modifiers: .rightOption)
}

/// Human-readable names for macOS virtual key codes (US ANSI layout, plus
/// layout-independent names for function and navigation keys).
public enum KeyCodeNames {
    private static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return",
        37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space",
        50: "`", 51: "Delete", 53: "Escape", 54: "Right Command",
        55: "Left Command", 56: "Left Shift", 57: "Caps Lock",
        58: "Left Option", 59: "Left Control", 60: "Right Shift",
        61: "Right Option", 62: "Right Control", 63: "Fn", 64: "F17",
        65: ".", 67: "*", 69: "+", 71: "Clear", 75: "/", 76: "Enter",
        78: "-", 79: "F18", 80: "F19", 81: "=", 82: "0", 83: "1", 84: "2",
        85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10",
        111: "F12", 113: "F15", 114: "Help", 115: "Home", 116: "Page Up",
        117: "Forward Delete", 118: "F4", 119: "End", 120: "F2",
        121: "Page Down", 122: "F1", 123: "Left Arrow", 124: "Right Arrow",
        125: "Down Arrow", 126: "Up Arrow"
    ]

    public static func name(for keyCode: UInt16) -> String {
        names[keyCode] ?? "Key \(keyCode)"
    }
}

public struct RoutingGroup: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// A short emoji or text glyph shown in the menu bar UI.
    public var icon: String
    public var shortcut: KeyShortcut?
    public var virtualDeviceUID: String?
    public var isEnabled: Bool

    // Missing on v1 profiles. Omit empty lists to preserve the original JSON.
    private var applications: [GroupApplication]?
    public var apps: [GroupApplication] {
        get { applications ?? [] }
        set {
            let unique = GroupApplication.unique(newValue)
            applications = unique.isEmpty ? nil : unique
        }
    }

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String,
        shortcut: KeyShortcut?,
        virtualDeviceUID: String? = nil,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.shortcut = shortcut
        self.virtualDeviceUID = virtualDeviceUID
        self.isEnabled = isEnabled
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unnamed Group" : trimmed
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let robloxGroupID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    public static let discordGroupID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    public var version: Int
    // Keep the v1 wire format so saved profiles load in place and older
    // releases can still read the same routes after a rollback.
    private enum CodingKeys: String, CodingKey {
        case version, groups = "profiles", physicalInputUID, routingEnabled, previousRoutes, pushToMute
    }

    public var groups: [RoutingGroup]
    /// Core Audio UID of the selected physical microphone. `nil` means the
    /// current system default input.
    public var physicalInputUID: String?
    // Persist the mode, never consent to open microphones.
    public var pushToMute: Bool?
    public var routingEnabled: Bool
    public var previousRoutes: NativeMigration?

    public init(
        version: Int = AppSettings.currentVersion,
        groups: [RoutingGroup] = AppSettings.defaultGroups,
        physicalInputUID: String? = nil,
        routingEnabled: Bool = true
    ) {
        self.version = version
        self.groups = groups
        self.physicalInputUID = physicalInputUID
        self.routingEnabled = routingEnabled
    }

    public static var defaultGroups: [RoutingGroup] {
        [
            RoutingGroup(
                id: robloxGroupID,
                name: "Roblox",
                icon: "🎮",
                shortcut: .leftOption,
                virtualDeviceUID: nil,
                isEnabled: true
            ),
            RoutingGroup(
                id: discordGroupID,
                name: "Discord",
                icon: "💬",
                shortcut: .rightOption,
                virtualDeviceUID: nil,
                isEnabled: true
            )
        ]
    }
}

/// Thread-safe routing description for the audio engine. Only enabled
/// groups with a shortcut and an assigned virtual device are routed.
public struct AudioRoute: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var virtualDeviceUID: String

    public init(id: UUID, name: String, virtualDeviceUID: String) {
        self.id = id
        self.name = name
        self.virtualDeviceUID = virtualDeviceUID
    }
}

/// One keyboard state observation. `isCertain == false` means the monitor
/// lost track of the keyboard (tap timeout, wake, permission loss) and routing
/// must remain silent until a clean state is observed again.
public struct KeyboardSnapshot: Equatable, Sendable {
    public var modifiers: ModifierSet
    public var heldKeyCodes: Set<UInt16>
    public var isCertain: Bool
    public var isAvailable: Bool

    public init(
        modifiers: ModifierSet = [],
        heldKeyCodes: Set<UInt16> = [],
        isCertain: Bool = false,
        isAvailable: Bool = false
    ) {
        self.modifiers = modifiers
        self.heldKeyCodes = heldKeyCodes
        self.isCertain = isCertain
        self.isAvailable = isAvailable
    }

    public static let unavailable = KeyboardSnapshot()

    public var isClean: Bool {
        modifiers.isEmpty && heldKeyCodes.isEmpty
    }
}

/// Only enabled groups require outputs. Unrelated devices cannot satisfy a
/// missing assignment, even if the number of available devices looks right.
public enum GroupPlan: Equatable, Sendable {
    case idle
    case needsSetup(String)
    case ready([AudioRoute])

    public init(groups: [RoutingGroup], devices: [AudioDeviceInfo]) {
        let available = Set(devices.filter(\.isAlive).map(\.uid))
        var used = Set<String>()
        var routes = [AudioRoute]()
        for group in groups where group.isEnabled {
            guard let uid = group.virtualDeviceUID else {
                self = .needsSetup("Choose a virtual microphone for \(group.displayName) in Groups.")
                return
            }
            guard available.contains(uid) else {
                self = .needsSetup("\(group.displayName)’s virtual microphone is unavailable. Reconnect it or choose another device.")
                return
            }
            guard used.insert(uid).inserted else {
                self = .needsSetup("Two enabled groups use the same virtual microphone. Give each group its own device.")
                return
            }
            routes.append(AudioRoute(id: group.id, name: group.displayName, virtualDeviceUID: uid))
        }
        self = routes.isEmpty ? .idle : .ready(routes)
    }

    public var issue: String? {
        if case .needsSetup(let message) = self { return message }
        return nil
    }
}
