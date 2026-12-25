import AppKit
import Foundation

/// Offline regression test for the Settings sidebar navigation.
///
/// Compiled directly with `Sources/MicRouter/SettingsSection.swift` so it
/// exercises the production navigation definitions without launching the app
/// or touching audio, keyboard, preferences or system settings.

private var checks = 0
private var failures = 0

private func expect(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(message)")
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL: \(message) — expected \(expected), got \(actual)")
    }
}

@main
struct SettingsNavigationTests {
    static func main() {
        testSectionList()
        testInitialSelection()
        testMenuBarPreferenceReachability()
        testSidebarExtras()
        testStatusFooter()
        finish()
    }

    // MARK: - Sidebar contents

    private static func testSectionList() {
        expectEqual(
            SettingsSection.allCases,
            [.general, .groups, .setup],
            "sidebar lists exactly General, Groups, Setup in order"
        )
        expectEqual(
            SettingsSection.allCases.map(\.title),
            ["General", "Groups", "Setup"],
            "section titles are General, Groups, Setup"
        )
        expectEqual(
            Set(SettingsSection.allCases.map(\.rawValue)).count,
            SettingsSection.allCases.count,
            "section identifiers are unique"
        )
        expectEqual(
            Set(SettingsSection.allCases.map(\.title)).count,
            SettingsSection.allCases.count,
            "section titles are unique"
        )
        expectEqual(
            Set(SettingsSection.allCases.map(\.icon)).count,
            SettingsSection.allCases.count,
            "each section has a distinct SF Symbol"
        )
        for section in SettingsSection.allCases {
            expect(!section.title.isEmpty, "\(section.rawValue) has a title")
            expect(!section.subtitle.isEmpty, "\(section.rawValue) has a subtitle")
            expect(!section.icon.isEmpty, "\(section.rawValue) has an icon name")
            expect(
                NSImage(systemSymbolName: section.icon, accessibilityDescription: nil) != nil,
                "\(section.rawValue) icon \(section.icon) is an available SF Symbol"
            )
        }
    }

    // MARK: - Initial selection

    private static func testInitialSelection() {
        expectEqual(
            SettingsNavigation.initialSection(isIdle: false, needsAttention: false, verification: false),
            .general,
            "normal launch opens General"
        )
        expectEqual(
            SettingsNavigation.initialSection(isIdle: true, needsAttention: false, verification: false),
            .groups,
            "idle opens Groups"
        )
        expectEqual(
            SettingsNavigation.initialSection(isIdle: true, needsAttention: true, verification: false),
            .setup,
            "attention wins over idle and opens Setup"
        )
        expectEqual(
            SettingsNavigation.initialSection(isIdle: false, needsAttention: true, verification: false),
            .setup,
            "attention opens Setup"
        )
        expectEqual(
            SettingsNavigation.initialSection(isIdle: true, needsAttention: false, verification: true),
            .setup,
            "verification wins over idle and opens Setup"
        )
        expectEqual(
            SettingsNavigation.initialSection(isIdle: false, needsAttention: false, verification: true),
            .setup,
            "verification opens Setup"
        )
        expectEqual(
            SettingsNavigation.initialSection(isIdle: true, needsAttention: true, verification: true),
            .setup,
            "verification and attention both open Setup"
        )

        // Only a clean, non-idle launch may open General; only a clean idle
        // launch may open Groups.
        for idle in [false, true] {
            for attention in [false, true] {
                for verification in [false, true] {
                    let section = SettingsNavigation.initialSection(
                        isIdle: idle,
                        needsAttention: attention,
                        verification: verification
                    )
                    expect(
                        SettingsSection.allCases.contains(section),
                        "selection is a real section for idle=\(idle) attention=\(attention) verification=\(verification)"
                    )
                    if attention || verification {
                        expectEqual(
                            section,
                            .setup,
                            "setup problem opens Setup for idle=\(idle) attention=\(attention) verification=\(verification)"
                        )
                    } else if idle {
                        expectEqual(section, .groups, "clean idle opens Groups")
                    } else {
                        expectEqual(section, .general, "clean launch opens General")
                    }
                }
            }
        }
    }

    // MARK: - Menu bar preference reachability

    private static func testMenuBarPreferenceReachability() {
        expectEqual(
            SettingsNavigation.menuBarPreferenceSection,
            .general,
            "menu bar icon preference lives in General"
        )
        expect(
            SettingsNavigation.sidebarSections.contains(SettingsNavigation.menuBarPreferenceSection),
            "General is always in the sidebar"
        )
        expectEqual(
            SettingsNavigation.sidebarSections,
            SettingsSection.allCases,
            "idle changes only the initial selection, not the sidebar contents"
        )
        // Idle opens Groups, but the menu bar preference must stay one click
        // away through General rather than disappearing with an idle state.
        expectEqual(
            SettingsNavigation.initialSection(isIdle: true, needsAttention: false, verification: false),
            .groups,
            "idle opens Groups"
        )
        expect(
            SettingsNavigation.sidebarSections.contains(.general),
            "General remains reachable while idle"
        )
    }

    // MARK: - Sidebar extras

    private static func testSidebarExtras() {
        expectEqual(SettingsNavigation.badge(for: .groups, groupCount: 0), "0", "Groups shows an empty count")
        expectEqual(SettingsNavigation.badge(for: .groups, groupCount: 3), "3", "Groups shows its count")
        expectEqual(SettingsNavigation.badge(for: .general, groupCount: 3), nil, "General has no count")
        expectEqual(SettingsNavigation.badge(for: .setup, groupCount: 3), nil, "Setup has no count")
        expectEqual(
            SettingsNavigation.privacyFooter,
            "Local only · no audio recorded",
            "privacy footer stays exact"
        )
    }

    // MARK: - Status footer

    private static func testStatusFooter() {
        expectEqual(
            SettingsNavigation.status(
                isIdle: true,
                liveGroupNames: [],
                routingEnabled: true,
                running: true,
                globallySuppressed: false,
                pushToMute: false
            ),
            SettingsStatusSummary(text: "Idle", tone: .idle),
            "idle status"
        )
        expectEqual(
            SettingsNavigation.status(
                isIdle: true,
                liveGroupNames: ["Roblox"],
                routingEnabled: true,
                running: true,
                globallySuppressed: false,
                pushToMute: false
            ),
            SettingsStatusSummary(text: "Idle", tone: .idle),
            "idle never claims a live group"
        )
        expectEqual(
            SettingsNavigation.status(
                isIdle: false,
                liveGroupNames: ["Roblox", "Discord"],
                routingEnabled: true,
                running: true,
                globallySuppressed: false,
                pushToMute: false
            ),
            SettingsStatusSummary(text: "LIVE → Roblox, Discord", tone: .live),
            "live groups are listed"
        )
        expectEqual(
            SettingsNavigation.status(
                isIdle: false,
                liveGroupNames: [],
                routingEnabled: false,
                running: true,
                globallySuppressed: false,
                pushToMute: false
            ),
            SettingsStatusSummary(text: "Routing disabled", tone: .disabled),
            "disabled routing status"
        )
        expectEqual(
            SettingsNavigation.status(
                isIdle: false,
                liveGroupNames: [],
                routingEnabled: true,
                running: true,
                globallySuppressed: false,
                pushToMute: false
            ),
            SettingsStatusSummary(text: "Ready", tone: .ready),
            "push to talk ready status"
        )
        expectEqual(
            SettingsNavigation.status(
                isIdle: false,
                liveGroupNames: [],
                routingEnabled: true,
                running: true,
                globallySuppressed: false,
                pushToMute: true
            ),
            SettingsStatusSummary(text: "Muted", tone: .ready),
            "push to mute holds muted status"
        )
        expectEqual(
            SettingsNavigation.status(
                isIdle: false,
                liveGroupNames: [],
                routingEnabled: true,
                running: true,
                globallySuppressed: true,
                pushToMute: false
            ),
            SettingsStatusSummary(text: "Silent", tone: .silent),
            "fail-safe silence status"
        )
        expectEqual(
            SettingsNavigation.status(
                isIdle: false,
                liveGroupNames: [],
                routingEnabled: true,
                running: false,
                globallySuppressed: false,
                pushToMute: false
            ),
            SettingsStatusSummary(text: "Silent", tone: .silent),
            "stopped audio status"
        )
    }

    // MARK: - Result

    private static func finish() {
        if failures > 0 {
            print("SettingsNavigation: \(failures) failure(s) in \(checks) checks")
            exit(1)
        }
        print("SettingsNavigation: \(checks) checks passed")
    }
}
