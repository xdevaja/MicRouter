import Foundation

/// Local-only preferences stored in UserDefaults as JSON. No audio, key
/// history, or analytics ever enter this store.
public final class PreferencesStore {
    public let defaults: UserDefaults
    public let key: String
    private var temporarySettings: AppSettings?

    public convenience init(temporary settings: AppSettings, defaults: UserDefaults = .standard) {
        self.init(defaults: defaults)
        temporarySettings = settings
    }

    public init(defaults: UserDefaults = .standard, key: String = "com.microuter.app.settings.v1") {
        self.defaults = defaults
        self.key = key
    }

    // Read before the first settings save. Existing installations keep their
    // previous badge behavior. Persist the choice separately from audio routes.
    private var temporaryBadge = false
    private var badgeKey: String { key + ".showProfileIcon" }

    public var showGroupIcon: Bool {
        get {
            if temporarySettings != nil { return temporaryBadge }
            if defaults.object(forKey: badgeKey) == nil {
                defaults.set(defaults.data(forKey: key) != nil, forKey: badgeKey)
            }
            return defaults.bool(forKey: badgeKey)
        }
        set {
            if temporarySettings != nil { temporaryBadge = newValue }
            else { defaults.set(newValue, forKey: badgeKey) }
        }
    }

    public func load() -> AppSettings {
        if let temporarySettings { return temporarySettings }
        // Only a genuinely new setup gets native routes. An unreadable value
        // must not activate a different input on behalf of an existing user.
        guard let stored = defaults.object(forKey: key) else {
            return AppSettings(groups: NativeMigration.defaultGroups)
        }
        guard let data = stored as? Data else { return AppSettings() }
        do {
            var settings = try JSONDecoder().decode(AppSettings.self, from: data)
            if settings.version > AppSettings.currentVersion {
                // Unknown future schema: fall back to safe defaults rather than
                // guessing at fields that may mean something else.
                return AppSettings()
            }
            if settings.pushToMute == true { settings.routingEnabled = false }
            settings.version = AppSettings.currentVersion
            settings.groups = settings.groups.map(sanitize)
            return settings
        } catch {
            return AppSettings()
        }
    }

    public func save(_ settings: AppSettings) {
        var copy = settings
        if copy.pushToMute == true { copy.routingEnabled = false }
        copy.version = AppSettings.currentVersion
        copy.groups = copy.groups.map(sanitize)
        if temporarySettings != nil {
            temporarySettings = copy
            return
        }
        if let data = try? JSONEncoder().encode(copy) {
            defaults.set(data, forKey: key)
        }
    }

    public func reset() {
        if temporarySettings != nil {
            temporarySettings = AppSettings()
            temporaryBadge = false
            return
        }
        defaults.removeObject(forKey: badgeKey)
        defaults.removeObject(forKey: key)
    }

    private func sanitize(_ group: RoutingGroup) -> RoutingGroup {
        var copy = group
        copy.apps = group.apps
        let trimmedIcon = copy.icon.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.icon = trimmedIcon.isEmpty ? "🎙️" : String(trimmedIcon.prefix(4))
        if let shortcut = copy.shortcut, !shortcut.isValid {
            copy.shortcut = nil
        }
        return copy
    }
}
