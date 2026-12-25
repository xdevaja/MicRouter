import AppKit
import Foundation

/// Offline regression test for the Setup page presentation logic.
///
/// Compiled directly with `Sources/MicRouter/SetupPresentation.swift` so it
/// exercises the production decisions used by `SetupSettingsView` without
/// launching the app or touching audio, keyboard, preferences or system
/// drivers.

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
struct SetupPresentationTests {
    private static let native1 = "com.microuter.microphone.1"
    private static let native2 = "com.microuter.microphone.2"
    private static let legacy1 = "com.rogueamoeba.Loopback::roblox"

    static func main() {
        testIdleHidesPermissions()
        testHealthyReadyHidesAttentionCard()
        testDeniedPermissions()
        testRestrictedAndUndeterminedPermissions()
        testEventTapDown()
        testPermissionsAllowed()
        testPhysicalInputMissing()
        testAssignmentIssues()
        testLegacyOnlyDoesNotRequireNativeInstallation()
        testAbsentDriverShowsInstall()
        testHealthyInstalledHidesRepairAndUninstallUnderAdvanced()
        testInvalidInstalledSurfacesRepair()
        testMissingEndpointSurfacesRepair()
        testLegacyOnlyWithMissingEndpointStillAllowsLegacyReady()
        testCheckingHasNoFalseSuccessOrDriverChanges()
        testConflictHasNoDriverChangesOrFalseSuccess()
        testBusyDisablesMutations()
        testMissingBundleDisablesInstallAndRepair()
        testEndpointsUseStableIdentity()
        testSymbolsAreAvailable()
        finish()
    }

    // MARK: - Builders

    private static let healthyDriver = SetupPresentation.DriverState.installed(
        version: "1.0.0 (7)",
        valid: true
    )

    private static let nativeGroup = SetupPresentation.GroupAssignment(
        name: "Roblox",
        virtualDeviceUID: native1,
        isEnabled: true
    )

    private static let bothEndpoints: Set<String> = [native1, native2]

    private static func input(
        isIdle: Bool = false,
        mic: SetupPresentation.MicrophonePermission = .authorized,
        inputGranted: Bool = true,
        tapRunning: Bool = true,
        physical: SetupPresentation.PhysicalInput = .available(name: "Built-in Microphone"),
        groups: [SetupPresentation.GroupAssignment]? = nil,
        assignmentIssue: String? = nil,
        availableUIDs: Set<String> = bothEndpoints,
        driverState: SetupPresentation.DriverState = healthyDriver,
        bundled: String? = "1.0.0",
        changingDriver: Bool = false
    ) -> SetupPresentation.Input {
        SetupPresentation.Input(
            isIdle: isIdle,
            micPermission: mic,
            inputMonitoringGranted: inputGranted,
            keyboardMonitorRunning: tapRunning,
            physicalInput: physical,
            groups: groups ?? (isIdle ? [] : [nativeGroup]),
            assignmentIssue: assignmentIssue,
            availableVirtualUIDs: availableUIDs,
            driverState: driverState,
            bundledDriverVersion: bundled,
            isChangingDriver: changingDriver
        )
    }

    private static func issueTitles(_ issues: [SetupPresentation.Issue]) -> [String] {
        issues.map(\.title)
    }

    private static func hasIssue(_ issues: [SetupPresentation.Issue], id: String) -> Bool {
        issues.contains { $0.id == id }
    }

    private static func expectNoReadyText(_ presentation: SetupPresentation.Presentation, _ label: String) {
        expect(
            !presentation.health.title.contains("Setup ready")
                && !presentation.health.message.contains("Setup ready"),
            "\(label) has no Setup ready text"
        )
        expect(
            !presentation.health.title.contains("Routing is idle")
                && !presentation.health.message.contains("Routing is idle"),
            "\(label) has no idle health text"
        )
    }

    private static func expectAttention(
        _ presentation: SetupPresentation.Presentation,
        _ label: String,
        title: String? = nil
    ) {
        expect(presentation.health.showsCard, "\(label) shows the attention card")
        expect(presentation.health.needsAttention, "\(label) needs attention")
        expect(!presentation.health.title.isEmpty, "\(label) has an attention title")
        expect(!presentation.health.message.isEmpty, "\(label) has an attention message")
        if let title {
            expectEqual(presentation.health.title, title, "\(label) attention title")
        }
    }

    // MARK: - Idle

    private static func testIdleHidesPermissions() {
        let p = SetupPresentation.make(input(
            isIdle: true,
            mic: .denied,
            inputGranted: false,
            tapRunning: false,
            physical: .none,
            assignmentIssue: "Choose a virtual microphone for Roblox in Groups.",
            availableUIDs: [],
            driverState: .absent,
            bundled: "1.0.0"
        ))

        expect(!p.showsPermissions, "idle hides the permissions card")
        expect(p.permissions == nil, "idle has no permissions presentation")
        expect(!p.health.showsCard, "idle hides the attention card")
        expect(!p.health.needsAttention, "idle needs no attention without issues or progress")
        expectEqual(p.health.title, "", "idle has no health title")
        expectEqual(p.health.message, "", "idle has no health message")
        expectNoReadyText(p, "idle")
        expect(!p.health.issues.contains { $0.id == "microphone" }, "idle hides denied microphone issue")
        expect(!p.health.issues.contains { $0.id == "input-monitoring" }, "idle hides input monitoring issue")
        expect(!p.health.issues.contains { $0.id == "physical-input" }, "idle hides physical input issue")
        expect(!p.health.issues.contains { $0.id == "assignments" }, "idle hides assignment issue")
        let endpoints = SetupPresentation.makeEndpoints(availableUIDs: [], nativeRequired: false)
        expect(endpoints.count == 2, "idle still resolves native endpoint availability")
        expect(endpoints.allSatisfy { !$0.isAvailable && $0.tone == .optional }, "idle endpoints are optional")
    }

    // MARK: - Attention card visibility

    private static func testHealthyReadyHidesAttentionCard() {
        let p = SetupPresentation.make(input())
        expect(!p.health.showsCard, "healthy setup hides the attention card")
        expect(!p.health.needsAttention, "healthy setup needs no attention")
        expect(p.health.issues.isEmpty, "healthy setup has no issues")
        expectEqual(p.health.title, "", "healthy setup has no success title")
        expectEqual(p.health.message, "", "healthy setup has no success message")
        expectNoReadyText(p, "healthy setup")
    }

    // MARK: - Permissions

    private static func testDeniedPermissions() {
        let p = SetupPresentation.make(input(mic: .denied, inputGranted: false, tapRunning: false))
        guard let permissions = p.permissions else {
            failures += 1
            checks += 1
            print("FAIL: non-idle denied permissions should be shown")
            return
        }

        expectEqual(permissions.microphone.title, "Microphone", "microphone row title")
        expectEqual(permissions.microphone.state, .blocked, "denied microphone is blocked")
        expectEqual(permissions.microphone.label, "Denied", "denied microphone label")
        expectEqual(permissions.microphone.primaryTitle, "Open Microphone Settings", "denied microphone action")
        expectEqual(permissions.microphone.secondaryTitle, "Open Settings", "denied microphone secondary action")

        expectEqual(permissions.inputMonitoring.title, "Input Monitoring", "input monitoring row title")
        expectEqual(permissions.inputMonitoring.state, .needsAction, "missing input monitoring needs action")
        expectEqual(permissions.inputMonitoring.label, "Required", "missing input monitoring label")
        expectEqual(permissions.inputMonitoring.primaryTitle, "Allow Global Shortcuts", "missing input monitoring action")
        expectEqual(permissions.inputMonitoring.secondaryTitle, "Open Settings", "missing input monitoring secondary action")

        expect(permissions.needsAttention, "denied permissions need attention")
        expectEqual(permissions.summaryRow.tone, .blocked, "denied permission summary tone")
        expectEqual(permissions.summaryRow.symbol, "xmark.circle.fill", "denied permission summary symbol")
        expect(permissions.summaryRow.text.contains("Microphone denied"), "summary names denied microphone")
        expect(permissions.summaryRow.text.contains("Input Monitoring required"), "summary names missing input monitoring")

        expectAttention(p, "denied permissions", title: "Setup needs attention")
        expectEqual(p.health.tone, .blocked, "denied permissions health tone")
        expectEqual(p.health.symbol, "xmark.circle.fill", "denied permissions health symbol")

        let micIssue = p.health.issues.first { $0.id == "microphone" }
        expect(micIssue?.title == "Microphone access is denied", "denied microphone issue title")
        expect(micIssue?.tone == .blocked, "denied microphone issue tone")
        expect(micIssue?.fix.contains("Open Microphone Settings") == true, "denied microphone actionable fix")
        expect(hasIssue(p.health.issues, id: "input-monitoring"), "missing input monitoring issue present")
        expectNoReadyText(p, "denied permissions")
    }

    private static func testRestrictedAndUndeterminedPermissions() {
        let restricted = SetupPresentation.make(input(mic: .restricted))
        expectEqual(restricted.permissions?.microphone.state, .blocked, "restricted microphone is blocked")
        expectEqual(restricted.permissions?.microphone.label, "Restricted by macOS", "restricted microphone label")
        expectEqual(restricted.permissions?.microphone.primaryTitle, "Open Microphone Settings", "restricted microphone action")
        expect(restricted.health.issues.contains { $0.id == "microphone" && $0.title == "Microphone access is restricted by macOS" }, "restricted microphone issue")
        expectAttention(restricted, "restricted microphone", title: "Setup needs attention")
        expectEqual(restricted.health.tone, .blocked, "restricted microphone blocks health")

        let notDetermined = SetupPresentation.make(input(mic: .notDetermined))
        expectEqual(notDetermined.permissions?.microphone.state, .needsAction, "undetermined microphone needs action")
        expectEqual(notDetermined.permissions?.microphone.label, "Not requested yet", "undetermined microphone label")
        expectEqual(notDetermined.permissions?.microphone.primaryTitle, "Allow Microphone", "undetermined microphone action")
        expect(notDetermined.permissions?.microphone.secondaryTitle == nil, "undetermined microphone has no secondary action")
        expect(notDetermined.health.issues.contains { $0.id == "microphone" && $0.title == "Microphone permission not requested" }, "undetermined microphone issue")
        expectAttention(notDetermined, "undetermined microphone", title: "Setup needs attention")
        expectEqual(notDetermined.health.tone, .warning, "undetermined microphone warns")
        expectNoReadyText(notDetermined, "undetermined microphone")
    }

    private static func testEventTapDown() {
        let p = SetupPresentation.make(input(inputGranted: true, tapRunning: false))
        guard let permissions = p.permissions else {
            failures += 1
            checks += 1
            print("FAIL: event tap down should show permissions")
            return
        }
        expectEqual(permissions.microphone.state, .granted, "allowed microphone stays granted")
        expectEqual(permissions.inputMonitoring.state, .needsAction, "event tap down needs action")
        expectEqual(permissions.inputMonitoring.label, "Allowed — event tap not running", "event tap down label")
        expectEqual(permissions.inputMonitoring.primaryTitle, "Retry Event Tap", "event tap down action")
        expectEqual(permissions.inputMonitoring.secondaryTitle, "Open Settings", "event tap down secondary action")
        expect(permissions.needsAttention, "event tap down needs attention")
        expectEqual(permissions.summaryRow.tone, .warning, "event tap down summary tone")
        expect(permissions.summaryRow.text.contains("Event tap not running"), "event tap down summary text")
        expectAttention(p, "event tap down", title: "Setup needs attention")
        expectEqual(p.health.tone, .warning, "event tap down health tone")
        let issue = p.health.issues.first { $0.id == "event-tap" }
        expect(issue?.title == "Keyboard event tap is not running", "event tap down issue title")
        expect(issue?.fix.contains("Retry Event Tap") == true, "event tap down actionable fix")

        let activeTapWithoutPermission = SetupPresentation.make(input(inputGranted: false, tapRunning: true))
        expectEqual(
            activeTapWithoutPermission.permissions?.inputMonitoring.label,
            "Event tap active, permission recheck needed",
            "active tap without permission label"
        )
        expectEqual(
            activeTapWithoutPermission.permissions?.inputMonitoring.primaryTitle,
            "Allow Global Shortcuts",
            "active tap without permission action"
        )
    }

    private static func testPermissionsAllowed() {
        let p = SetupPresentation.make(input())
        guard let permissions = p.permissions else {
            failures += 1
            checks += 1
            print("FAIL: allowed permissions should be shown when active")
            return
        }
        expect(!permissions.needsAttention, "allowed permissions need no attention")
        expectEqual(permissions.microphone.state, .granted, "microphone granted")
        expectEqual(permissions.microphone.label, "Allowed", "microphone allowed label")
        expectEqual(permissions.microphone.primaryTitle, "Open Settings", "allowed microphone action")
        expectEqual(permissions.microphone.secondaryTitle, "Open Settings", "allowed microphone secondary action")
        expectEqual(permissions.inputMonitoring.state, .granted, "input monitoring granted")
        expectEqual(permissions.inputMonitoring.label, "Allowed", "input monitoring allowed label")
        expectEqual(permissions.inputMonitoring.primaryTitle, "Open Settings", "allowed input monitoring action")
        expectEqual(permissions.summaryRow.tone, .ok, "allowed permissions summary tone")
        expectEqual(permissions.summaryRow.symbol, "checkmark.circle.fill", "allowed permissions summary symbol")
        expectEqual(permissions.summaryRow.text, "Microphone and shortcuts allowed", "allowed permissions summary text")
        expect(!p.health.issues.contains { $0.id == "microphone" || $0.id == "event-tap" || $0.id == "input-monitoring" }, "allowed permissions produce no permission issues")
        expect(!p.health.showsCard, "healthy fully configured setup hides the attention card")
        expect(permissions.summaryRow.tone == .ok, "permission card still reports ok tone")
        expectNoReadyText(p, "allowed permissions")
    }

    // MARK: - Input and assignments

    private static func testPhysicalInputMissing() {
        let missingSelected = SetupPresentation.make(input(physical: .missingSelected))
        let selectedIssue = missingSelected.health.issues.first { $0.id == "physical-input" }
        expect(selectedIssue?.title == "Selected microphone is unavailable", "missing selected input issue title")
        expect(selectedIssue?.fix.contains("choose another one in General") == true, "missing selected input actionable fix")
        expectAttention(missingSelected, "missing selected input", title: "Setup needs attention")

        let none = SetupPresentation.make(input(physical: .none))
        let noneIssue = none.health.issues.first { $0.id == "physical-input" }
        expect(noneIssue?.title == "No physical microphone found", "no physical input issue title")
        expect(noneIssue?.fix.contains("Refresh") == true, "no physical input actionable fix")
        expectAttention(none, "no physical input", title: "Setup needs attention")

        let available = SetupPresentation.make(input(physical: .available(name: "USB Mic")))
        expect(!hasIssue(available.health.issues, id: "physical-input"), "available physical input has no issue")
        expect(!available.health.showsCard, "available physical input hides the attention card")
        expectNoReadyText(available, "available physical input")
    }

    private static func testAssignmentIssues() {
        let message = "Roblox’s virtual microphone is unavailable. Reconnect it or choose another device."
        let p = SetupPresentation.make(input(
            groups: [SetupPresentation.GroupAssignment(name: "Roblox", virtualDeviceUID: native1, isEnabled: true)],
            assignmentIssue: message,
            availableUIDs: [native2],
            driverState: healthyDriver
        ))
        let issue = p.health.issues.first { $0.id == "assignments" }
        expect(issue?.title == "Group assignment needs attention", "assignment issue title")
        expect(issue?.detail == message, "assignment issue preserves the current issue text")
        expect(issue?.fix.contains("Open Groups") == true, "assignment issue suggests Groups")
        expectAttention(p, "assignment issue", title: "Setup needs attention")
        let endpoints = SetupPresentation.makeEndpoints(availableUIDs: [native2], nativeRequired: true)
        expect(endpoints.first { $0.uid == native1 }?.isAvailable == false, "missing native assignment endpoint is unavailable")
        expect(endpoints.first { $0.uid == native1 }?.tone == .warning, "missing native endpoint warns when native assignment is enabled")
    }

    // MARK: - Legacy routes

    private static func testLegacyOnlyDoesNotRequireNativeInstallation() {
        let p = SetupPresentation.make(input(
            groups: [SetupPresentation.GroupAssignment(name: "Roblox", virtualDeviceUID: legacy1, isEnabled: true)],
            assignmentIssue: nil,
            availableUIDs: [legacy1],
            driverState: .absent,
            bundled: "1.0.0"
        ))
        expect(p.health.issues.isEmpty, "working legacy routes produce no setup issues")
        expect(!p.health.showsCard, "working legacy routes hide the attention card")
        expectNoReadyText(p, "working legacy routes")
        expectEqual(p.driver.statusTone, .optional, "missing native driver is optional for working legacy routes")
        expectEqual(p.driver.statusText, "Not installed", "legacy driver status stays not installed")
        let endpoints = SetupPresentation.makeEndpoints(availableUIDs: [legacy1], nativeRequired: false)
        expect(endpoints.allSatisfy { !$0.isAvailable && $0.tone == .optional }, "native endpoints are optional for legacy routes")
        expect(p.driver.issues.isEmpty, "legacy driver has no missing-driver issue")
        expectEqual(p.driver.primaryAction?.kind, .install, "absent driver still offers Install")
        expectEqual(p.driver.primaryAction?.title, "Install Driver…", "absent driver Install title")
        expect(p.driver.primaryAction?.isEnabled == true, "Install is enabled with a valid bundle")
        expect(p.driver.advancedActions.isEmpty, "absent driver has no advanced actions")
    }

    // MARK: - Driver

    private static func testAbsentDriverShowsInstall() {
        let assignment = "Roblox’s virtual microphone is unavailable. Reconnect it or choose another device."
        let p = SetupPresentation.make(input(
            groups: [nativeGroup],
            assignmentIssue: assignment,
            availableUIDs: [],
            driverState: .absent,
            bundled: "1.0.0"
        ))
        expectEqual(p.driver.statusText, "Not installed", "absent driver status")
        expectEqual(p.driver.primaryAction?.kind, .install, "absent driver primary action is Install")
        expectEqual(p.driver.primaryAction?.title, "Install Driver…", "absent Install title")
        expect(p.driver.primaryAction?.isEnabled == true, "absent Install enabled when bundle is valid and idle")
        expect(p.driver.primaryAction?.isProminent == true, "absent Install is prominent")
        expect(p.driver.advancedActions.isEmpty, "absent driver has no Repair or Uninstall")
        expect(!p.driver.showsAdvanced, "absent driver hides Advanced")
        expectEqual(p.driver.detailText, "Install MicRouter Audio to add MicRouter 1 and MicRouter 2.", "absent install guidance")
        expect(p.driver.issues.contains { $0.id == "driver-missing" }, "absent native driver is an issue")
        expectAttention(p, "absent native driver", title: "Setup needs attention")
        expectEqual(p.driver.statusTone, .warning, "absent required driver warns")
        expectEqual(p.driver.statusText, "Not installed", "absent required driver status text")
        expectNoReadyText(p, "absent native driver")
    }

    private static func testHealthyInstalledHidesRepairAndUninstallUnderAdvanced() {
        let p = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0.0 (7)", valid: true),
            bundled: "1.0.0"
        ))
        expect(p.driver.isHealthy, "healthy installed driver is healthy")
        expect(p.driver.primaryAction == nil, "healthy installed driver shows no primary Repair or Uninstall")
        expectEqual(p.driver.advancedActions.map(\.kind), [.repair, .uninstall], "healthy controls live under Advanced")
        expect(p.driver.showsAdvanced, "healthy installed driver exposes Advanced disclosure")
        expectEqual(p.driver.advancedActions.map(\.title), ["Repair Driver…", "Uninstall…"], "advanced action titles")
        expect(p.driver.advancedActions.first { $0.kind == .repair }?.isEnabled == true, "advanced Repair enabled when healthy and bundle valid")
        expect(p.driver.advancedActions.first { $0.kind == .uninstall }?.isEnabled == true, "advanced Uninstall enabled when healthy")
        expect(p.driver.advancedActions.first { $0.kind == .uninstall }?.isDestructive == true, "Uninstall is destructive")
        expect(p.driver.advancedActions.first { $0.kind == .repair }?.isDestructive == false, "Repair is not destructive")
        expectEqual(p.driver.statusText, "Installed version 1.0.0 (7)", "healthy installed version text")
        expectEqual(p.driver.statusSymbol, "checkmark.circle.fill", "healthy installed symbol")
        expectEqual(p.driver.statusTone, .ok, "healthy installed tone")
        expectEqual(p.driver.detailText, "Driver files verified.", "healthy installed verification text")
        expectEqual(p.driver.versionText, "Bundled version 1.0.0", "bundled version shown")
        expect(p.driver.bundleWarning == nil, "healthy bundle has no warning")
        expect(p.driver.issues.isEmpty, "healthy installed driver has no issues")
        expect(!p.driver.showsProgress, "healthy installed driver does not show progress")
        expect(p.health.issues.isEmpty, "healthy setup has no issues")
        expect(!p.health.showsCard, "healthy setup hides the attention card")
        expectNoReadyText(p, "healthy installed setup")
    }

    private static func testInvalidInstalledSurfacesRepair() {
        let p = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0.0 (7)", valid: false),
            bundled: "1.0.0"
        ))
        expect(!p.driver.isHealthy, "invalid installed driver is not healthy")
        expectEqual(p.driver.primaryAction?.kind, .repair, "invalid installed driver surfaces Repair automatically")
        expectEqual(p.driver.primaryAction?.title, "Repair Driver…", "invalid installed Repair title")
        expect(p.driver.primaryAction?.isEnabled == true, "invalid installed Repair enabled with valid bundle")
        expectEqual(p.driver.advancedActions.map(\.kind), [.uninstall], "invalid installed puts only Uninstall under Advanced")
        expect(p.driver.advancedActions.first?.isDestructive == true, "invalid installed Advanced Uninstall is destructive")
        expect(p.driver.detailText?.contains("incomplete or has an invalid signature") == true, "invalid installed guidance")
        expect(p.driver.detailText?.contains("Repair") == true, "invalid installed repair guidance")
        expect(p.driver.statusTone == .warning, "invalid installed warns")
        expect(p.health.issues.contains { $0.id == "driver-invalid" }, "invalid installed creates issue")
        expectAttention(p, "invalid installed", title: "Setup needs attention")
        expectEqual(p.driver.statusTone, .warning, "invalid installed driver warns")
    }

    private static func testMissingEndpointSurfacesRepair() {
        let p = SetupPresentation.make(input(
            groups: [nativeGroup],
            assignmentIssue: nil,
            availableUIDs: [native1],
            driverState: .installed(version: "1.0.0 (7)", valid: true),
            bundled: "1.0.0"
        ))
        let endpointList = SetupPresentation.makeEndpoints(availableUIDs: [native1], nativeRequired: true)
        let endpoints = Dictionary(uniqueKeysWithValues: endpointList.map { ($0.uid, $0) })
        expectEqual(endpoints[native1]?.isAvailable, true, "MicRouter 1 available")
        expectEqual(endpoints[native2]?.isAvailable, false, "MicRouter 2 missing")
        expectEqual(endpoints[native1]?.text, "Available", "MicRouter 1 text")
        expectEqual(endpoints[native2]?.text, "Unavailable", "MicRouter 2 text")
        expectEqual(endpoints[native2]?.tone, .warning, "missing required endpoint warns")

        expectEqual(p.driver.primaryAction?.kind, .repair, "missing pair surfaces Repair automatically")
        expect(p.driver.primaryAction?.isEnabled == true, "missing pair Repair enabled")
        expectEqual(p.driver.advancedActions.map(\.kind), [.uninstall], "missing pair keeps only Uninstall under Advanced")
        expect(p.driver.detailText?.contains("MicRouter 2 is missing") == true, "missing pair guidance names MicRouter 2")
        expect(p.driver.detailText?.contains("Repair") == true, "missing pair repair guidance")
        expect(!p.driver.isHealthy, "missing pair is not healthy")
        expect(p.driver.issues.contains { $0.id == "driver-pair" }, "missing pair creates issue")
        expectAttention(p, "missing pair", title: "Setup needs attention")
        expect(p.driver.detailText?.contains("MicRouter 2 is missing") == true, "missing pair driver detail names the endpoint")
        expectEqual(p.driver.statusTone, .warning, "missing one endpoint driver warns")

        let bothMissing = SetupPresentation.make(input(
            groups: [nativeGroup],
            assignmentIssue: nil,
            availableUIDs: [],
            driverState: .installed(version: "1.0.0 (7)", valid: true),
            bundled: "1.0.0"
        ))
        expect(bothMissing.driver.detailText?.contains("MicRouter 1 and MicRouter 2 are missing") == true, "missing both endpoints guidance lists both")
        expectEqual(bothMissing.driver.primaryAction?.kind, .repair, "missing both endpoints surfaces Repair")
    }

    private static func testLegacyOnlyWithMissingEndpointStillAllowsLegacyReady() {
        let p = SetupPresentation.make(input(
            groups: [SetupPresentation.GroupAssignment(name: "Roblox", virtualDeviceUID: legacy1, isEnabled: true)],
            assignmentIssue: nil,
            availableUIDs: [legacy1, native1],
            driverState: .installed(version: "1.0.0 (7)", valid: true),
            bundled: "1.0.0"
        ))
        expectEqual(p.driver.primaryAction?.kind, .repair, "missing endpoint still surfaces Repair guidance automatically")
        expect(p.driver.issues.isEmpty, "legacy routes do not require the missing native endpoint")
        expect(p.health.issues.isEmpty, "legacy routes stay issue-free")
        expect(!p.health.showsCard, "legacy routes with optional endpoint missing hide the attention card")
        expectEqual(p.driver.statusTone, .optional, "missing endpoint is optional for legacy routes")
        expectNoReadyText(p, "legacy routes with missing optional endpoint")
    }

    private static func testCheckingHasNoFalseSuccessOrDriverChanges() {
        let p = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .checking,
            bundled: "1.0.0"
        ))
        expect(p.driver.primaryAction == nil, "checking exposes no primary driver action")
        expect(p.driver.advancedActions.isEmpty, "checking exposes no advanced driver actions")
        expect(!p.driver.showsAdvanced, "checking hides Advanced")
        expectEqual(p.driver.statusText, "Checking driver files…", "checking status text")
        expectEqual(p.driver.statusSymbol, "arrow.triangle.2.circlepath", "checking symbol")
        expectEqual(p.driver.statusTone, .checking, "checking tone")
        expect(p.driver.showsProgress, "checking shows progress")
        expect(!p.driver.isHealthy, "checking is not healthy")
        expect(p.driver.versionText == "Bundled version 1.0.0", "checking still shows bundled version")
        expect(p.driver.bundleWarning == nil, "checking hides missing bundle warning until inspection finishes")
        expect(p.health.issues.isEmpty, "checking produces no resolved issues yet")
        expectAttention(p, "checking", title: "Checking setup…")
        expectEqual(p.health.tone, .checking, "checking health tone")
        expectNoReadyText(p, "checking")

        let noBundle = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .checking,
            bundled: nil
        ))
        expect(noBundle.driver.primaryAction == nil, "checking excludes install even without bundle")
        expect(noBundle.driver.advancedActions.isEmpty, "checking excludes advanced actions without bundle")
        expect(noBundle.driver.bundleWarning == nil, "checking does not show bundle warning")
        expectAttention(noBundle, "checking without bundle", title: "Checking setup…")
    }

    private static func testConflictHasNoDriverChangesOrFalseSuccess() {
        let p = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .conflict,
            bundled: "1.0.0"
        ))
        expect(p.driver.primaryAction == nil, "conflict exposes no primary driver action")
        expect(p.driver.advancedActions.isEmpty, "conflict exposes no advanced driver actions")
        expect(!p.driver.showsAdvanced, "conflict hides Advanced")
        expectEqual(p.driver.statusText, "Driver folder can't be verified", "conflict status text")
        expectEqual(p.driver.statusTone, .warning, "conflict tone")
        expect(p.driver.detailText?.contains("/Library/Audio/Plug-Ins/HAL/MicRouterAudio.driver") == true, "conflict names driver path")
        expect(p.driver.detailText?.contains("leave the folder untouched") == true, "conflict promises folder left untouched")
        expect(!p.driver.isHealthy, "conflict is not healthy")
        expect(!p.driver.showsProgress, "conflict is not progress")
        expect(p.driver.issues.contains { $0.id == "driver-conflict" }, "conflict creates issue")
        expectAttention(p, "conflict", title: "Setup needs attention")
        expectEqual(p.health.tone, .warning, "conflict health tone")
        expectEqual(p.driver.statusText, "Driver folder can't be verified", "conflict driver status")
        expectNoReadyText(p, "conflict")

        let busyConflict = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .conflict,
            bundled: "1.0.0",
            changingDriver: true
        ))
        expect(busyConflict.driver.primaryAction == nil, "busy conflict still exposes no actions")
        expect(busyConflict.driver.advancedActions.isEmpty, "busy conflict still hides advanced")
        expect(busyConflict.driver.showsProgress, "busy conflict can still show progress")
    }

    private static func testBusyDisablesMutations() {
        let absent = SetupPresentation.make(input(
            groups: [nativeGroup],
            assignmentIssue: "Roblox’s virtual microphone is unavailable.",
            availableUIDs: [],
            driverState: .absent,
            bundled: "1.0.0",
            changingDriver: true
        ))
        expectEqual(absent.driver.primaryAction?.kind, .install, "busy absent keeps Install visible")
        expect(absent.driver.primaryAction?.isEnabled == false, "busy disables Install")
        expect(absent.driver.advancedActions.isEmpty, "busy absent has no advanced actions")
        expect(absent.driver.showsProgress, "busy absent shows progress")
        expectAttention(absent, "busy absent", title: "Setup needs attention")
        expectNoReadyText(absent, "busy absent")

        let invalid = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0", valid: false),
            bundled: "1.0.0",
            changingDriver: true
        ))
        expect(invalid.driver.primaryAction?.isEnabled == false, "busy disables Repair")
        expectEqual(invalid.driver.advancedActions.map(\.kind), [.uninstall], "busy invalid still has advanced Uninstall")
        expect(invalid.driver.advancedActions.allSatisfy { !$0.isEnabled }, "busy disables Uninstall")
        expect(invalid.driver.showsProgress, "busy invalid shows progress")

        let healthy = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0", valid: true),
            bundled: "1.0.0",
            changingDriver: true
        ))
        expect(healthy.driver.primaryAction == nil, "busy healthy still has no primary action")
        expect(healthy.driver.advancedActions.allSatisfy { !$0.isEnabled }, "busy disables advanced Repair and Uninstall")
        expect(healthy.driver.showsProgress, "busy healthy shows progress")
        expectAttention(healthy, "busy healthy setup", title: "Updating MicRouter Audio…")
        expectEqual(healthy.health.tone, .checking, "busy healthy setup uses checking tone")
        expectEqual(healthy.health.symbol, "arrow.triangle.2.circlepath", "busy healthy setup uses progress symbol")
        expect(healthy.health.message.contains("routing is paused"), "busy healthy setup explains routing is paused")
        expectNoReadyText(healthy, "busy healthy setup")

        let idleBusy = SetupPresentation.make(input(
            isIdle: true,
            groups: [],
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0", valid: true),
            bundled: "1.0.0",
            changingDriver: true
        ))
        expectAttention(idleBusy, "busy idle", title: "Updating MicRouter Audio…")
        expectEqual(idleBusy.health.tone, .checking, "busy idle uses checking tone")
        expectNoReadyText(idleBusy, "busy idle")
    }

    private static func testMissingBundleDisablesInstallAndRepair() {
        let warning = "Bundled driver missing or invalid. Open the packaged MicRouter app to install or repair."

        let absent = SetupPresentation.make(input(
            groups: [nativeGroup],
            assignmentIssue: "Roblox’s virtual microphone is unavailable.",
            availableUIDs: [],
            driverState: .absent,
            bundled: nil
        ))
        expectEqual(absent.driver.primaryAction?.kind, .install, "absent still shows Install without bundle")
        expect(absent.driver.primaryAction?.isEnabled == false, "missing bundle disables Install")
        expect(absent.driver.bundleWarning == warning, "missing bundle warning shown")
        expect(absent.driver.versionText == nil, "missing bundle has no version text")

        let emptyBundle = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0", valid: false),
            bundled: "   "
        ))
        expect(emptyBundle.driver.primaryAction?.isEnabled == false, "blank bundle disables Repair")
        expect(emptyBundle.driver.bundleWarning == warning, "blank bundle warning shown")
        expectEqual(emptyBundle.driver.advancedActions.map(\.kind), [.uninstall], "blank bundle still allows advanced Uninstall")
        expect(emptyBundle.driver.advancedActions.first?.isEnabled == true, "blank bundle does not disable Uninstall")

        let invalid = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0", valid: false),
            bundled: nil
        ))
        expectEqual(invalid.driver.primaryAction?.kind, .repair, "invalid still shows Repair without bundle")
        expect(invalid.driver.primaryAction?.isEnabled == false, "missing bundle disables Repair")
        expectEqual(invalid.driver.advancedActions.map(\.kind), [.uninstall], "invalid advanced only Uninstall")
        expect(invalid.driver.advancedActions.first?.isEnabled == true, "missing bundle keeps Uninstall available")

        let missingPair = SetupPresentation.make(input(
            groups: [nativeGroup],
            availableUIDs: [native1],
            driverState: .installed(version: "1.0", valid: true),
            bundled: nil
        ))
        expectEqual(missingPair.driver.primaryAction?.kind, .repair, "missing pair still shows Repair without bundle")
        expect(missingPair.driver.primaryAction?.isEnabled == false, "missing bundle disables missing-pair Repair")
        expect(missingPair.driver.advancedActions.first?.isEnabled == true, "missing bundle keeps Uninstall available for missing pair")

        let healthy = SetupPresentation.make(input(
            availableUIDs: bothEndpoints,
            driverState: .installed(version: "1.0", valid: true),
            bundled: nil
        ))
        expectEqual(healthy.driver.advancedActions.map(\.kind), [.repair, .uninstall], "healthy advanced controls remain")
        expect(healthy.driver.advancedActions.first { $0.kind == .repair }?.isEnabled == false, "missing bundle disables advanced Repair")
        expect(healthy.driver.advancedActions.first { $0.kind == .uninstall }?.isEnabled == true, "missing bundle keeps advanced Uninstall")
        expect(healthy.driver.bundleWarning == warning, "healthy installed still warns about missing bundle")
    }

    // MARK: - Stable endpoint identity

    private static func testEndpointsUseStableIdentity() {
        let endpoints = SetupPresentation.makeEndpoints(
            availableUIDs: [native2, "com.example.microuter1"],
            nativeRequired: true
        )
        expectEqual(endpoints.map(\.uid), [native1, native2], "endpoints use the stable Core Audio UIDs in order")
        expectEqual(endpoints.map(\.name), ["MicRouter 1", "MicRouter 2"], "endpoints keep canonical names by identity")
        expectEqual(endpoints.map(\.isAvailable), [false, true], "availability matches stable UID, not a similar name or UID")
        expectEqual(endpoints.map(\.text), ["Unavailable", "Available"], "endpoint availability text")
        expectEqual(endpoints[0].tone, .warning, "missing required first endpoint warns")
        expectEqual(endpoints[1].tone, .ok, "available second endpoint is ok")
        expectEqual(endpoints[0].symbol, "exclamationmark.triangle.fill", "missing required endpoint symbol")
        expectEqual(endpoints[1].symbol, "checkmark.circle.fill", "available endpoint symbol")

        let legacy = SetupPresentation.makeEndpoints(availableUIDs: [], nativeRequired: false)
        expect(legacy.allSatisfy { !$0.isAvailable && $0.tone == .optional && $0.symbol == "minus.circle" }, "missing optional endpoints use neutral optional presentation")
    }

    // MARK: - Symbols

    private static func testSymbolsAreAvailable() {
        let p = SetupPresentation.make(input(
            mic: .denied,
            inputGranted: false,
            tapRunning: false,
            physical: .missingSelected,
            assignmentIssue: "Choose a virtual microphone.",
            availableUIDs: [native1],
            driverState: .installed(version: "1.0", valid: true),
            bundled: "1.0"
        ))
        var symbols = Set<String>()
        symbols.insert(p.health.symbol)
        symbols.insert(p.driver.statusSymbol)
        symbols.formUnion(SetupPresentation.makeEndpoints(availableUIDs: [native1], nativeRequired: true).map(\.symbol))
        symbols.formUnion(p.health.issues.map(\.symbol))
        if let permissions = p.permissions {
            symbols.insert(permissions.summaryRow.symbol)
        }
        if let detailSymbol = p.driver.detailSymbol {
            symbols.insert(detailSymbol)
        }
        for symbol in symbols {
            expect(!symbol.isEmpty, "symbol name is not empty")
            expect(
                NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                "SF Symbol \(symbol) is available"
            )
        }
        expect(symbols.count >= 4, "presentation exposes distinct symbols for state and rows")
    }

    // MARK: - Result

    private static func finish() {
        if failures > 0 {
            print("SetupPresentation: \(failures) failure(s) in \(checks) checks")
            exit(1)
        }
        print("SetupPresentation: \(checks) checks passed")
    }
}
