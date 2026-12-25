import Foundation

/// Pure presentation decisions shared by `SetupSettingsView` and the offline
/// setup presentation test. Keep this file free of SwiftUI, AppKit, app state
/// and MicRouterCore so it can be compiled and exercised directly with
/// `swiftc`.
enum SetupPresentation {
    // MARK: - Stable native identities

    struct NativeEndpoint: Equatable {
        let uid: String
        let name: String
    }

    /// Resolve the two built-in microphones by their public Core Audio UIDs,
    /// never by a display name that can be renamed or spoofed.
    static let nativeEndpoints = [
        NativeEndpoint(uid: "com.microuter.microphone.1", name: "MicRouter 1"),
        NativeEndpoint(uid: "com.microuter.microphone.2", name: "MicRouter 2")
    ]

    static var nativeEndpointUIDs: Set<String> {
        Set(nativeEndpoints.map(\.uid))
    }

    // MARK: - Inputs

    enum Tone: Equatable {
        case idle
        case ok
        case checking
        case warning
        case blocked
        case optional
    }

    enum MicrophonePermission: Equatable {
        case authorized
        case notDetermined
        case denied
        case restricted
    }

    enum PhysicalInput: Equatable {
        case available(name: String)
        case missingSelected
        case none
    }

    enum DriverState: Equatable {
        case checking
        case absent
        case installed(version: String, valid: Bool)
        case conflict
    }

    struct GroupAssignment: Equatable {
        let name: String
        let virtualDeviceUID: String?
        let isEnabled: Bool

        init(name: String, virtualDeviceUID: String?, isEnabled: Bool) {
            self.name = name
            self.virtualDeviceUID = virtualDeviceUID
            self.isEnabled = isEnabled
        }
    }

    struct Input: Equatable {
        let isIdle: Bool
        let micPermission: MicrophonePermission
        let inputMonitoringGranted: Bool
        let keyboardMonitorRunning: Bool
        let physicalInput: PhysicalInput
        let groups: [GroupAssignment]
        let assignmentIssue: String?
        let availableVirtualUIDs: Set<String>
        let driverState: DriverState
        let bundledDriverVersion: String?
        let isChangingDriver: Bool

        init(
            isIdle: Bool,
            micPermission: MicrophonePermission,
            inputMonitoringGranted: Bool,
            keyboardMonitorRunning: Bool,
            physicalInput: PhysicalInput = .available(name: "Built-in Microphone"),
            groups: [GroupAssignment] = [],
            assignmentIssue: String? = nil,
            availableVirtualUIDs: Set<String> = [],
            driverState: DriverState = .checking,
            bundledDriverVersion: String? = nil,
            isChangingDriver: Bool = false
        ) {
            self.isIdle = isIdle
            self.micPermission = micPermission
            self.inputMonitoringGranted = inputMonitoringGranted
            self.keyboardMonitorRunning = keyboardMonitorRunning
            self.physicalInput = physicalInput
            self.groups = groups
            self.assignmentIssue = assignmentIssue
            self.availableVirtualUIDs = availableVirtualUIDs
            self.driverState = driverState
            self.bundledDriverVersion = bundledDriverVersion
            self.isChangingDriver = isChangingDriver
        }
    }

    // MARK: - Outputs

    struct SummaryRow: Equatable {
        let id: String
        let title: String
        let text: String
        let symbol: String
        let tone: Tone
    }

    struct Issue: Equatable {
        let id: String
        let title: String
        let detail: String?
        let fix: String
        let symbol: String
        let tone: Tone
    }

    struct EndpointPresentation: Equatable {
        let uid: String
        let name: String
        let isAvailable: Bool
        let text: String
        let symbol: String
        let tone: Tone
    }

    enum PermissionState: Equatable {
        case granted
        case needsAction
        case blocked
    }

    struct PermissionRowPresentation: Equatable {
        let title: String
        let state: PermissionState
        let label: String
        let primaryTitle: String
        let secondaryTitle: String?
    }

    struct PermissionsPresentation: Equatable {
        let microphone: PermissionRowPresentation
        let inputMonitoring: PermissionRowPresentation
        let needsAttention: Bool
        let summaryRow: SummaryRow
    }

    enum DriverActionKind: Equatable, Hashable {
        case install
        case repair
        case uninstall
    }

    struct DriverAction: Equatable {
        let kind: DriverActionKind
        let title: String
        let isEnabled: Bool
        let isDestructive: Bool
        let isProminent: Bool
    }

    struct DriverPresentation: Equatable {
        let statusText: String
        let statusSymbol: String
        let statusTone: Tone
        let versionText: String?
        let bundleWarning: String?
        let detailText: String?
        let detailSymbol: String?
        let detailTone: Tone
        let primaryAction: DriverAction?
        let advancedActions: [DriverAction]
        let showsProgress: Bool
        let isHealthy: Bool
        let issues: [Issue]

        var showsAdvanced: Bool { !advancedActions.isEmpty }
    }

    /// Attention-only Setup card. `showsCard` is false for healthy setups and
    /// plain idle, so no card or success summary is rendered unless there is a
    /// real issue or a driver operation/check is in progress.
    struct HealthSummary: Equatable {
        let title: String
        let message: String
        let symbol: String
        let tone: Tone
        let showsCard: Bool
        let issues: [Issue]

        var needsAttention: Bool { showsCard }
    }

    struct Presentation: Equatable {
        let health: HealthSummary
        let permissions: PermissionsPresentation?
        let driver: DriverPresentation

        var showsPermissions: Bool { permissions != nil }
    }

    // MARK: - Assembly

    static func make(_ input: Input) -> Presentation {
        let enabled = input.groups.filter(\.isEnabled)
        let nativeUIDs = nativeEndpointUIDs
        let nativeRequired = enabled.contains { group in
            guard let uid = group.virtualDeviceUID else { return false }
            return nativeUIDs.contains(uid)
        }
        let legacyRoutesWorking = workingLegacyRoutes(input, enabled: enabled)
        let endpoints = makeEndpoints(
            availableUIDs: input.availableVirtualUIDs,
            nativeRequired: nativeRequired
        )
        let permissions: PermissionsPresentation? = input.isIdle ? nil : makePermissions(
            micPermission: input.micPermission,
            inputMonitoringGranted: input.inputMonitoringGranted,
            keyboardMonitorRunning: input.keyboardMonitorRunning
        )
        let driver = makeDriver(
            input: input,
            endpoints: endpoints,
            nativeRequired: nativeRequired,
            legacyRoutesWorking: legacyRoutesWorking
        )

        var issues: [Issue] = []
        if !input.isIdle {
            issues += makePermissionIssues(
                micPermission: input.micPermission,
                inputMonitoringGranted: input.inputMonitoringGranted,
                keyboardMonitorRunning: input.keyboardMonitorRunning
            )
            issues += makePhysicalInputIssues(input.physicalInput)
            if let assignmentIssue = input.assignmentIssue, !assignmentIssue.isEmpty {
                issues.append(Issue(
                    id: "assignments",
                    title: "Group assignment needs attention",
                    detail: assignmentIssue,
                    fix: "Open Groups and choose a distinct, available virtual microphone for each enabled group.",
                    symbol: "exclamationmark.triangle.fill",
                    tone: .warning
                ))
            }
        }
        issues += driver.issues

        let status = makeHealthStatus(input: input, issues: issues)
        let health = HealthSummary(
            title: status.title,
            message: status.message,
            symbol: status.symbol,
            tone: status.tone,
            showsCard: status.showsCard,
            issues: issues
        )
        return Presentation(health: health, permissions: permissions, driver: driver)
    }

    // MARK: - Routes

    private static func workingLegacyRoutes(_ input: Input, enabled: [GroupAssignment]) -> Bool {
        guard !enabled.isEmpty, input.assignmentIssue == nil else { return false }
        let nativeUIDs = nativeEndpointUIDs
        var seen = Set<String>()
        for group in enabled {
            guard let uid = group.virtualDeviceUID,
                  !uid.isEmpty,
                  !nativeUIDs.contains(uid),
                  input.availableVirtualUIDs.contains(uid),
                  seen.insert(uid).inserted else { return false }
        }
        return true
    }

    // MARK: - Permissions

    static func makePermissions(
        micPermission: MicrophonePermission,
        inputMonitoringGranted: Bool,
        keyboardMonitorRunning: Bool
    ) -> PermissionsPresentation {
        let microphone: PermissionRowPresentation
        switch micPermission {
        case .authorized:
            microphone = PermissionRowPresentation(
                title: "Microphone",
                state: .granted,
                label: "Allowed",
                primaryTitle: "Open Settings",
                secondaryTitle: "Open Settings"
            )
        case .notDetermined:
            microphone = PermissionRowPresentation(
                title: "Microphone",
                state: .needsAction,
                label: "Not requested yet",
                primaryTitle: "Allow Microphone",
                secondaryTitle: nil
            )
        case .denied:
            microphone = PermissionRowPresentation(
                title: "Microphone",
                state: .blocked,
                label: "Denied",
                primaryTitle: "Open Microphone Settings",
                secondaryTitle: "Open Settings"
            )
        case .restricted:
            microphone = PermissionRowPresentation(
                title: "Microphone",
                state: .blocked,
                label: "Restricted by macOS",
                primaryTitle: "Open Microphone Settings",
                secondaryTitle: "Open Settings"
            )
        }

        let inputMonitoring: PermissionRowPresentation
        if inputMonitoringGranted && keyboardMonitorRunning {
            inputMonitoring = PermissionRowPresentation(
                title: "Input Monitoring",
                state: .granted,
                label: "Allowed",
                primaryTitle: "Open Settings",
                secondaryTitle: "Open Settings"
            )
        } else if inputMonitoringGranted {
            inputMonitoring = PermissionRowPresentation(
                title: "Input Monitoring",
                state: .needsAction,
                label: "Allowed — event tap not running",
                primaryTitle: "Retry Event Tap",
                secondaryTitle: "Open Settings"
            )
        } else if keyboardMonitorRunning {
            inputMonitoring = PermissionRowPresentation(
                title: "Input Monitoring",
                state: .needsAction,
                label: "Event tap active, permission recheck needed",
                primaryTitle: "Allow Global Shortcuts",
                secondaryTitle: "Open Settings"
            )
        } else {
            inputMonitoring = PermissionRowPresentation(
                title: "Input Monitoring",
                state: .needsAction,
                label: "Required",
                primaryTitle: "Allow Global Shortcuts",
                secondaryTitle: "Open Settings"
            )
        }

        var problems: [String] = []
        switch micPermission {
        case .authorized: break
        case .notDetermined: problems.append("Microphone not requested")
        case .denied: problems.append("Microphone denied")
        case .restricted: problems.append("Microphone restricted")
        }
        if !inputMonitoringGranted {
            problems.append("Input Monitoring required")
        } else if !keyboardMonitorRunning {
            problems.append("Event tap not running")
        }

        let needsAttention = !problems.isEmpty
        let blocked = micPermission == .denied || micPermission == .restricted
        let tone: Tone = blocked ? .blocked : (needsAttention ? .warning : .ok)
        let symbol: String
        if blocked {
            symbol = "xmark.circle.fill"
        } else if needsAttention {
            symbol = "exclamationmark.triangle.fill"
        } else {
            symbol = "checkmark.circle.fill"
        }
        let summaryRow = SummaryRow(
            id: "permissions",
            title: "Permissions",
            text: problems.isEmpty ? "Microphone and shortcuts allowed" : problems.joined(separator: " · "),
            symbol: symbol,
            tone: tone
        )
        return PermissionsPresentation(
            microphone: microphone,
            inputMonitoring: inputMonitoring,
            needsAttention: needsAttention,
            summaryRow: summaryRow
        )
    }

    private static func makePermissionIssues(
        micPermission: MicrophonePermission,
        inputMonitoringGranted: Bool,
        keyboardMonitorRunning: Bool
    ) -> [Issue] {
        var issues: [Issue] = []
        switch micPermission {
        case .authorized:
            break
        case .notDetermined:
            issues.append(Issue(
                id: "microphone",
                title: "Microphone permission not requested",
                detail: nil,
                fix: "Click Allow Microphone to grant access.",
                symbol: "exclamationmark.triangle.fill",
                tone: .warning
            ))
        case .denied:
            issues.append(Issue(
                id: "microphone",
                title: "Microphone access is denied",
                detail: nil,
                fix: "Open Microphone Settings and allow MicRouter; routing stays silent.",
                symbol: "xmark.circle.fill",
                tone: .blocked
            ))
        case .restricted:
            issues.append(Issue(
                id: "microphone",
                title: "Microphone access is restricted by macOS",
                detail: nil,
                fix: "Open Microphone Settings to review restrictions; routing stays silent.",
                symbol: "xmark.circle.fill",
                tone: .blocked
            ))
        }

        if !inputMonitoringGranted {
            issues.append(Issue(
                id: "input-monitoring",
                title: "Input Monitoring permission is required",
                detail: "MicRouter needs listen-only shortcut detection.",
                fix: "Click Allow Global Shortcuts and allow MicRouter in System Settings.",
                symbol: "exclamationmark.triangle.fill",
                tone: .warning
            ))
        } else if !keyboardMonitorRunning {
            issues.append(Issue(
                id: "event-tap",
                title: "Keyboard event tap is not running",
                detail: "Input Monitoring is allowed, but MicRouter is not receiving shortcuts.",
                fix: "Click Retry Event Tap; open Input Monitoring settings if it still fails.",
                symbol: "exclamationmark.triangle.fill",
                tone: .warning
            ))
        }
        return issues
    }

    private static func makePhysicalInputIssues(_ input: PhysicalInput) -> [Issue] {
        switch input {
        case .available:
            return []
        case .missingSelected:
            return [Issue(
                id: "physical-input",
                title: "Selected microphone is unavailable",
                detail: nil,
                fix: "Reconnect the saved microphone or choose another one in General.",
                symbol: "mic.slash",
                tone: .warning
            )]
        case .none:
            return [Issue(
                id: "physical-input",
                title: "No physical microphone found",
                detail: nil,
                fix: "Connect a microphone, then click Refresh.",
                symbol: "mic.slash",
                tone: .warning
            )]
        }
    }

    // MARK: - Endpoints

    static func makeEndpoints(
        availableUIDs: Set<String>,
        nativeRequired: Bool
    ) -> [EndpointPresentation] {
        nativeEndpoints.map { endpoint in
            let available = availableUIDs.contains(endpoint.uid)
            let tone: Tone
            let symbol: String
            if available {
                tone = .ok
                symbol = "checkmark.circle.fill"
            } else if nativeRequired {
                tone = .warning
                symbol = "exclamationmark.triangle.fill"
            } else {
                tone = .optional
                symbol = "minus.circle"
            }
            return EndpointPresentation(
                uid: endpoint.uid,
                name: endpoint.name,
                isAvailable: available,
                text: available ? "Available" : "Unavailable",
                symbol: symbol,
                tone: tone
            )
        }
    }

    // MARK: - Driver

    private static func action(
        _ kind: DriverActionKind,
        enabled: Bool,
        prominent: Bool
    ) -> DriverAction {
        let title: String
        let destructive: Bool
        switch kind {
        case .install:
            title = "Install Driver…"
            destructive = false
        case .repair:
            title = "Repair Driver…"
            destructive = false
        case .uninstall:
            title = "Uninstall…"
            destructive = true
        }
        return DriverAction(
            kind: kind,
            title: title,
            isEnabled: enabled,
            isDestructive: destructive,
            isProminent: prominent
        )
    }

    private static func makeDriver(
        input: Input,
        endpoints: [EndpointPresentation],
        nativeRequired: Bool,
        legacyRoutesWorking: Bool
    ) -> DriverPresentation {
        let busy = input.isChangingDriver
        let bundledVersion = input.bundledDriverVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasValidBundle = !(bundledVersion ?? "").isEmpty
        let versionText = hasValidBundle ? "Bundled version \(bundledVersion!)" : nil
        var showBundleWarning = false
        if !hasValidBundle {
            if case .checking = input.driverState {
                showBundleWarning = false
            } else {
                showBundleWarning = true
            }
        }
        let bundleWarning = showBundleWarning
            ? "Bundled driver missing or invalid. Open the packaged MicRouter app to install or repair."
            : nil
        let showsProgress = busy || isChecking(input.driverState)

        let install = action(.install, enabled: !busy && hasValidBundle, prominent: true)
        let repairPrimary = action(.repair, enabled: !busy && hasValidBundle, prominent: true)
        let repairAdvanced = action(.repair, enabled: !busy && hasValidBundle, prominent: false)
        let uninstall = action(.uninstall, enabled: !busy, prominent: false)

        let missingNames = endpoints.filter { !$0.isAvailable }.map(\.name)
        let missingText = listNames(missingNames)

        switch input.driverState {
        case .checking:
            return DriverPresentation(
                statusText: "Checking driver files…",
                statusSymbol: "arrow.triangle.2.circlepath",
                statusTone: .checking,
                versionText: versionText,
                bundleWarning: bundleWarning,
                detailText: nil,
                detailSymbol: nil,
                detailTone: .checking,
                primaryAction: nil,
                advancedActions: [],
                showsProgress: showsProgress,
                isHealthy: false,
                issues: []
            )

        case .absent:
            let tone: Tone = (nativeRequired || !legacyRoutesWorking) ? .warning : .optional
            let issue: [Issue] = nativeRequired ? [Issue(
                id: "driver-missing",
                title: "MicRouter Audio is not installed",
                detail: nil,
                fix: "Click Install Driver… or assign other virtual microphones in Groups.",
                symbol: "arrow.down.circle.fill",
                tone: .warning
            )] : []
            return DriverPresentation(
                statusText: "Not installed",
                statusSymbol: tone == .warning ? "arrow.down.circle.fill" : "minus.circle",
                statusTone: tone,
                versionText: versionText,
                bundleWarning: bundleWarning,
                detailText: "Install MicRouter Audio to add MicRouter 1 and MicRouter 2.",
                detailSymbol: "info.circle",
                detailTone: tone,
                primaryAction: install,
                advancedActions: [],
                showsProgress: showsProgress,
                isHealthy: false,
                issues: issue
            )

        case let .installed(version, valid):
            if !valid {
                return DriverPresentation(
                    statusText: "Installed version \(version)",
                    statusSymbol: "exclamationmark.triangle.fill",
                    statusTone: .warning,
                    versionText: versionText,
                    bundleWarning: bundleWarning,
                    detailText: "The installed driver is incomplete or has an invalid signature. Use Repair to replace it.",
                    detailSymbol: "exclamationmark.triangle.fill",
                    detailTone: .warning,
                    primaryAction: repairPrimary,
                    advancedActions: [uninstall],
                    showsProgress: showsProgress,
                    isHealthy: false,
                    issues: [Issue(
                        id: "driver-invalid",
                        title: "Installed MicRouter Audio is invalid",
                        detail: "Installed version \(version)",
                        fix: "Click Repair Driver… to replace it with the bundled driver.",
                        symbol: "exclamationmark.triangle.fill",
                        tone: .warning
                    )]
                )
            }
            if !missingNames.isEmpty {
                let tone: Tone = nativeRequired ? .warning : .optional
                let issue: [Issue] = nativeRequired ? [Issue(
                    id: "driver-pair",
                    title: "\(missingText) unavailable",
                    detail: "Driver files verified for installed version \(version).",
                    fix: "Refresh devices after Core Audio restarts; if it is still missing, click Repair Driver….",
                    symbol: "exclamationmark.triangle.fill",
                    tone: .warning
                )] : []
                let verb = missingNames.count == 1 ? "is" : "are"
                return DriverPresentation(
                    statusText: "Installed version \(version)",
                    statusSymbol: "exclamationmark.triangle.fill",
                    statusTone: tone == .warning ? .warning : .optional,
                    versionText: versionText,
                    bundleWarning: bundleWarning,
                    detailText: "Driver files verified, but \(missingText) \(verb) missing. Refresh devices after Core Audio restarts. If the pair is still missing, try Repair.",
                    detailSymbol: "exclamationmark.triangle.fill",
                    detailTone: tone,
                    primaryAction: repairPrimary,
                    advancedActions: [uninstall],
                    showsProgress: showsProgress,
                    isHealthy: false,
                    issues: issue
                )
            }
            return DriverPresentation(
                statusText: "Installed version \(version)",
                statusSymbol: "checkmark.circle.fill",
                statusTone: .ok,
                versionText: versionText,
                bundleWarning: bundleWarning,
                detailText: "Driver files verified.",
                detailSymbol: "checkmark.circle.fill",
                detailTone: .ok,
                primaryAction: nil,
                advancedActions: [repairAdvanced, uninstall],
                showsProgress: showsProgress,
                isHealthy: true,
                issues: []
            )

        case .conflict:
            return DriverPresentation(
                statusText: "Driver folder can't be verified",
                statusSymbol: "exclamationmark.triangle.fill",
                statusTone: .warning,
                versionText: versionText,
                bundleWarning: bundleWarning,
                detailText: "MicRouter cannot verify the folder at /Library/Audio/Plug-Ins/HAL/MicRouterAudio.driver. It will leave the folder untouched.",
                detailSymbol: "exclamationmark.triangle.fill",
                detailTone: .warning,
                primaryAction: nil,
                advancedActions: [],
                showsProgress: showsProgress,
                isHealthy: false,
                issues: [Issue(
                    id: "driver-conflict",
                    title: "MicRouter Audio folder can't be verified",
                    detail: nil,
                    fix: "MicRouter will leave the folder untouched. Move or remove the unrelated folder if you created it, then Refresh devices.",
                    symbol: "exclamationmark.triangle.fill",
                    tone: .warning
                )]
            )
        }
    }

    private static func isChecking(_ state: DriverState) -> Bool {
        if case .checking = state { return true }
        return false
    }

    private static func listNames(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default:
            return names.dropLast().joined(separator: ", ") + ", and " + (names.last ?? "")
        }
    }

    // MARK: - Health status

    private static func makeHealthStatus(
        input: Input,
        issues: [Issue]
    ) -> (title: String, message: String, symbol: String, tone: Tone, showsCard: Bool) {
        if !issues.isEmpty {
            let blocked = issues.contains { $0.tone == .blocked }
            let message = issues.count == 1
                ? "Resolve the issue below before relying on MicRouter."
                : "Resolve the \(issues.count) issues below before relying on MicRouter."
            return (
                "Setup needs attention",
                message,
                blocked ? "xmark.circle.fill" : "exclamationmark.triangle.fill",
                blocked ? .blocked : .warning,
                true
            )
        }
        if input.isChangingDriver {
            return (
                "Updating MicRouter Audio…",
                "Waiting for administrator approval or the driver change to finish; routing is paused.",
                "arrow.triangle.2.circlepath",
                .checking,
                true
            )
        }
        if isChecking(input.driverState) {
            return (
                "Checking setup…",
                "Checking the installed MicRouter Audio driver.",
                "arrow.triangle.2.circlepath",
                .checking,
                true
            )
        }
        return ("", "", "minus.circle", .optional, false)
    }
}
