import AppKit
import SwiftUI
import MicRouterCore

// Replaces the entry point only in the disposable test package. No app delegate.
@main @MainActor
struct SettingsHost {
    enum Scenario: String, CaseIterable { case normal, idle, attention }
    static var errors = [String]()

    static func check(_ condition: Bool, _ description: String) {
        if !condition { errors.append(description) }
    }

    static func settle(_ window: NSWindow) {
        let until = Date(timeIntervalSinceNow: 0.35)
        repeat {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        } while Date() < until
    }

    static func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { views($0) }
    }

    // SwiftUI virtual nodes expose accessibility selectors without formally
    // conforming to NSAccessibilityProtocol. Only query supported getters.
    static func attribute(_ node: NSObject, _ key: String) -> Any? {
        guard node.responds(to: NSSelectorFromString(key)) else { return nil }
        return node.value(forKey: key)
    }

    static func elements(_ object: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 40 else { return [] }
        let children = attribute(object, "accessibilityChildrenInNavigationOrder") as? [NSObject]
            ?? attribute(object, "accessibilityChildren") as? [NSObject] ?? []
        return [object] + children.flatMap { elements($0, depth: depth + 1) }
    }

    // Walk the AppKit loop, not a list of expected controls. A hidden window
    // cannot receive real Tab events. Check responder transitions in-process.
    static func keyLoop(_ window: NSWindow, from sidebar: NSTableView, name: String) -> [String] {
        window.recalculateKeyViewLoop()
        check(window.makeFirstResponder(sidebar), name + ": sidebar focus")
        var order = [String]()
        var seen = Set<ObjectIdentifier>()
        var cursor = sidebar.nextKeyView
        while let view = cursor, view !== sidebar, seen.insert(ObjectIdentifier(view)).inserted {
            if view is NSControl && view.acceptsFirstResponder && !view.isHiddenOrHasHiddenAncestor {
                check(window.makeFirstResponder(view), name + ": cannot focus \(view)")
                let label = view.accessibilityLabel() ?? ""
                order.append(label.isEmpty ? String(describing: type(of: view)) : label)
            }
            cursor = view.nextKeyView
        }
        check(cursor === sidebar && !order.isEmpty, name + ": broken key loop")
        window.makeFirstResponder(sidebar)
        return order
    }

    static func inspectEditor(_ model: AppModel, _ group: RoutingGroup, _ appearance: NSAppearance.Name,
                              _ out: URL, _ key: String) throws -> String {
        let name = key + "-editor-" + group.displayName
        let editor = GroupEditor(model: model, selection: GroupEditorState(id: group.id))
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: NSHostingController(rootView: editor))
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.displayIfNeeded()
        defer { window.close() }
        settle(window)
        check(!window.isVisible, name + ": window must stay offscreen")
        guard let root = window.contentViewController?.view,
              let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
            errors.append(name + ": no bitmap")
            return ""
        }
        root.cacheDisplay(in: root.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            errors.append(name + ": cannot encode bitmap")
            return ""
        }
        try png.write(to: out.appendingPathComponent(name + ".png"))
        let report = elements(window).map { item in
            ["Role", "Label", "Title", "Value", "Frame"].map {
                String(describing: attribute(item, "accessibility" + $0) ?? "")
            }.joined(separator: " | ")
        }.joined(separator: "\n")
        try report.write(to: out.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        for control in ["Edit Group", "AXTextField | Group name", "AXTextField | Group icon", "Record", "Clear", "Examples", "Using this mic now", "Copy Mic Name", "Refresh apps using this mic", "Remove Group", "Done"] {
            check(report.contains(control), name + ": missing " + control)
        }
        return report
    }

    static func inspect(_ scenario: Scenario, _ appearance: NSAppearance.Name, _ out: URL) throws {
        let model = AppModel(settingsScenario: scenario)
        let window = SettingsWindowView(model: model).makeWindow()
        window.appearance = NSAppearance(named: appearance)
        check(window.contentMinSize == NSSize(width: 760, height: 520), "Minimum excludes title bar")
        window.setContentSize(NSSize(width: 760, height: 520))
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.displayIfNeeded()
        defer { window.close() }
        settle(window)
        guard let root = window.contentViewController?.view else { errors.append("No content view"); return }
        check(!window.isVisible, "Test window must stay offscreen")
        let key = scenario.rawValue + (appearance == .aqua ? "-light" : "-dark")
        guard let table = views(root).compactMap({ $0 as? NSTableView }).first else {
            errors.append("\(key): native sidebar missing"); return
        }
        let initial: SettingsSection = scenario == .idle ? .groups : (scenario == .attention ? .setup : .general)
        check(table.numberOfRows == 3 && table.selectedRow == SettingsSection.allCases.firstIndex(of: initial), "\(key): initial selection \(table.selectedRow)")
        for (i, section) in SettingsSection.allCases.enumerated() {
            let name = key + "-" + section.rawValue
            table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
            settle(window)
            check(table.selectedRow == i, name + ": selection")
            check(root.bounds.size == NSSize(width: 760, height: 520), "\(name): size \(root.bounds.size)")
            let ax = elements(window)
            let bounds = window.convertToScreen(root.convert(root.bounds, to: nil))
            for item in ax {
                guard let frame = (attribute(item, "accessibilityFrame") as? NSValue)?.rectValue,
                      !frame.isEmpty, let role = attribute(item, "accessibilityRole") as? String,
                      ["AXButton", "AXCheckBox", "AXStaticText", "AXPopUpButton"].contains(role) else { continue }
                // Vertical overflow scrolls. Horizontal overflow loses content.
                check(frame.minX >= bounds.minX - 1 && frame.maxX <= bounds.maxX + 1,
                      "\(name): horizontal overflow \(frame)")
                if let text = attribute(item, "accessibilityValue") as? String,
                   text.contains(SettingsNavigation.privacyFooter) {
                    check(bounds.contains(frame), name + ": clipped sidebar footer")
                }
            }
            let report = ax.map { item in
                ["Role", "Label", "Title", "Value", "Frame"].map {
                    String(describing: attribute(item, "accessibility" + $0) ?? "")
                }.joined(separator: " | ")
            }.joined(separator: "\n")
            try report.write(to: out.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
            check(report.contains(section.subtitle), name + ": detail header")
            check(report.contains(SettingsNavigation.privacyFooter), name + ": footer")
            if section == .general {
                let startup = report.range(of: "Launch MicRouter at login")?.lowerBound
                let icon = report.range(of: "Show group icon in menu bar")?.lowerBound
                check((startup ?? report.endIndex) < (icon ?? report.startIndex), name + ": menu bar preference AX order")
            }
            if section == .general && scenario == .normal {
                check(report.contains("Shortcut: Left Option → Roblox"), name + ": inconsistent live shortcut")
                var trailingEdges: [CGFloat] = []
                for label in ["Launch MicRouter at login", "Show group icon in menu bar"] {
                    let toggle = views(root).compactMap { $0 as? NSSwitch }.first {
                        $0.accessibilityLabel()?.contains(label) == true
                    }
                    check(toggle.map { $0.visibleRect.contains($0.bounds.insetBy(dx: 1, dy: 1)) } == true,
                          name + ": clipped or missing " + label)
                    if let toggle { trailingEdges.append(toggle.convert(toggle.bounds, to: root).maxX) }
                }
                check(trailingEdges.count == 2 && abs(trailingEdges[0] - trailingEdges[1]) < 1,
                      name + ": preference switches misaligned")
                for node in elements(root) {
                    guard let role = attribute(node, "accessibilityRole") as? String,
                          ["AXButton", "AXCheckBox", "AXStaticText", "AXPopUpButton"].contains(role),
                          let frame = (attribute(node, "accessibilityFrame") as? NSValue)?.rectValue,
                          !frame.isEmpty else { continue }
                    check(frame.minY >= bounds.minY - 1 && frame.maxY <= bounds.maxY + 1,
                          name + ": General requires scrolling at minimum size " + String(describing: frame))
                }
            }
            if section == .groups && scenario == .normal {
                check(!report.contains("Output level:"), name + ": meter belongs in the editor")
                var editors = ""
                for group in model.groups {
                    check(report.contains("Edit " + group.displayName), name + ": missing edit button")
                    check(report.contains("Enable " + group.displayName), name + ": missing switch")
                    editors += try inspectEditor(model, group, appearance, out, key)
                }
                check(editors.contains("Roblox. Output level. Virtual output healthy. |  | Output level: -6 dB, active"), name + ": output level missing")
                check(editors.contains("Discord. Output level. No route. |  | Output level: silent"), name + ": silent output missing")
            }
            guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
                errors.append(name + ": no bitmap"); continue
            }
            root.cacheDisplay(in: root.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                errors.append(name + ": cannot encode bitmap"); continue
            }
            try png.write(to: out.appendingPathComponent(name + ".png"))
            let order = keyLoop(window, from: table, name: name)
            if section == .general {
                let login = order.firstIndex { $0.contains("Launch MicRouter at login") }
                let icon = order.firstIndex { $0.contains("Show group icon in menu bar") }
                check((login ?? .max) < (icon ?? -1), name + ": preference focus order")
            }
            if scenario == .idle && section == .general {
                guard let toggle = views(root).compactMap({ $0 as? NSSwitch }).first(where: {
                    $0.accessibilityLabel()?.contains("Show group icon in menu bar") == true
                }) else { errors.append(name + ": no native menu bar switch"); continue }
                check(!toggle.visibleRect.isEmpty && toggle.isEnabled, name + ": preference hidden or disabled")
                toggle.performClick(nil)
                settle(window)
                check(model.showGroupIcon && model.isIdle, name + ": idle switch failed")
            }
            print(name, ax.count, "accessibility nodes", order)
        }
    }

    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        // Request the SwiftUI AX tree in this process only. No system-wide
        // accessibility changes, real keyboard events or VoiceOver activation.
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        check(NativeDriver.bundledVersion() != nil, "Missing signed driver fixture in test app")
        for scenario in Scenario.allCases {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                try inspect(scenario, appearance, out)
            }
        }
        for error in errors { print("FAIL:", error) }
        if !errors.isEmpty { exit(1) }
        print("PASS: packaged Settings host")
    }
}
