import AppKit
import Combine
import SwiftUI
import MicRouterCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    // A local acceptance session must never migrate the user's saved groups.
    private let verification = CommandLine.arguments.contains("--verify-native")
    private lazy var model: AppModel = {
        guard verification else { return AppModel() }
        var settings = AppSettings()
        settings.physicalInputUID = CoreAudioDevices.defaultInputDevice().flatMap {
            $0.isPhysicalInputCandidate ? $0.uid : nil
        }
        guard settings.physicalInputUID != nil else {
            fputs("Select a physical default input before verification.\n", stderr)
            exit(1)
        }
        settings.groups = NativeMigration.defaultGroups
        return AppModel(store: PreferencesStore(temporary: settings))
    }()

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var statusMenuItem: NSMenuItem!
    private var toggleRoutingItem: NSMenuItem!
    private var settingsWindowController: NSWindowController?
    private var statusSubscription: AnyCancellable?

    private static let didAutoOpenSettingsKey = "com.microuter.app.didAutoOpenSettingsWindow"

    func applicationDidFinishLaunching(_ notification: Notification) {
        fputs("MicRouter launched\n", stderr)

        // MicRouter is a menu bar app. The settings window is shown on demand
        // and does not add a Dock icon.
        NSApp.setActivationPolicy(.accessory)

        configureStatusItem()
        configureMenu()

        statusSubscription = model.$routerStatus
            .combineLatest(model.$groups, model.$routingEnabled, model.$pushToMute)
            .map { status, groups, enabled, mute in
                MenuIndicator(status: status, groups: groups, enabled: enabled, pushToMute: mute)
            }
            .removeDuplicates()
            .combineLatest(model.$showGroupIcon)
            .sink { [weak self] indicator, showIcon in
                self?.updateStatusButton(indicator, showGroupIcon: showIcon)
            }
        model.start()
        if verification {
            openSettingsWindow()
        } else {
            autoOpenSettingsWindowIfNeeded()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusSubscription = nil
        settingsWindowController?.close()
        model.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openSettingsWindow()
        }
        return true
    }

    // MARK: - Status bar

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "MicRouter"
        item.button?.setAccessibilityLabel("MicRouter microphone router")
        statusItem = item
    }

    private func updateStatusButton(_ indicator: MenuIndicator, showGroupIcon: Bool) {
        guard let button = statusItem.button else { return }
        let symbol: SplitSymbol
        let text: String
        let badge = indicator.badge(showGroupIcon: showGroupIcon)
        let length = showGroupIcon ? NSStatusItem.variableLength : NSStatusItem.squareLength
        if statusItem.length != length { statusItem.length = length }
        switch indicator {
        case .idle:
            symbol = .off
            text = "Idle — no enabled groups"
        case .off:
            symbol = .off
            text = "All groups muted"
        case .muted(let reason):
            symbol = .muted
            text = "Muted — " + reason
        case .ready:
            symbol = .ready
            text = "Ready — Hold a shortcut to talk"
        case .multiple(let names, _):
            symbol = .multiple
            text = "Live → " + names.joined(separator: ", ")
        case .live(let name, _, let branch):
            symbol = SplitSymbol(branch: branch)
            text = "Live → " + name
        }
        let description = "MicRouter — " + text
        button.image = symbol.image(description: description)
        button.imagePosition = badge.isEmpty ? .imageOnly : .imageLeading
        button.title = badge
        button.toolTip = description
        button.setAccessibilityLabel(description)
        statusMenuItem.title = description
    }

    // MARK: - Menu

    private func configureMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let status = NSMenuItem(title: "MicRouter", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        statusMenuItem = status

        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "Enable Routing", action: #selector(toggleRoutingFromMenu), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        toggleRoutingItem = toggle

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        menu.addItem(settings)

        let refresh = NSMenuItem(title: "Refresh Devices", action: #selector(refreshDevicesFromMenu), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit MicRouter", action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        self.menu = menu
        statusItem.menu = menu
        updateMenuState()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateMenuState()
    }

    private func updateMenuState() {
        guard menu != nil else { return }
        toggleRoutingItem.isHidden = model.isIdle
        toggleRoutingItem.state = .off
        toggleRoutingItem.title = model.routingEnabled ? "Mute All" : (model.pushToMute ? "Go Live…" : "Enable Push to Talk")
    }

    @objc private func toggleRoutingFromMenu() {
        model.setRoutingEnabled(!model.routingEnabled)
    }

    @objc private func openSettingsFromMenu() {
        openSettingsWindow()
    }

    @objc private func refreshDevicesFromMenu() {
        model.refreshDevicesManually()
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    // MARK: - Settings window

    private func autoOpenSettingsWindowIfNeeded() {
        guard !model.isIdle else { return }
        let defaults = UserDefaults.standard
        let didAutoOpen = defaults.bool(forKey: Self.didAutoOpenSettingsKey)
        defaults.set(true, forKey: Self.didAutoOpenSettingsKey)

        guard !didAutoOpen || model.needsAttention else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            if !self.model.isIdle && (!didAutoOpen || self.model.needsAttention) {
                self.openSettingsWindow()
            }
        }
    }

    private func openSettingsWindow() {
        if settingsWindowController == nil {
            settingsWindowController = makeSettingsWindowController()
        }
        guard let controller = settingsWindowController, let window = controller.window else { return }

        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        model.setSettingsWindowVisible(true)
    }

    private func makeSettingsWindowController() -> NSWindowController {
        let window = SettingsWindowView(model: model, verification: verification).makeWindow()
        window.title = verification ? "MicRouter • Temporary native verification" : "MicRouter Settings"
        window.delegate = self
        window.center()

        return NSWindowController(window: window)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindowController?.window else { return }
        model.setSettingsWindowVisible(true)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindowController?.window else { return }
        model.setSettingsWindowVisible(false)
    }
}

@main
struct MicRouterMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
