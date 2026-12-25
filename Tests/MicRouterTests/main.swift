import Foundation

func makeCoreTests() -> [TestCase] {
    let shortcuts = ShortcutTests()
    let recording = ShortcutRecordingTests()
    let ring = RingAndDriftTests()
    let native = NativeDeviceTests()
    let prefs = PreferencesAndDeviceTests()
    let liveConsumers = LiveMicConsumersTests()

    return [
        TestCase(name: "LiveMicConsumersTests.filteringAndDeduplication", run: liveConsumers.filteringAndDeduplication),
        TestCase(name: "LiveMicConsumersTests.helperFoldingAndRepresentativeSelection", run: liveConsumers.helperFoldingAndRepresentativeSelection),
        TestCase(name: "LiveMicConsumersTests.representativeNameFallback", run: liveConsumers.representativeNameFallback),
        TestCase(name: "LiveMicConsumersTests.sortingAndMultiDeviceGrouping", run: liveConsumers.sortingAndMultiDeviceGrouping),
        TestCase(name: "GroupApplicationTests.discovery", run: GroupApplicationTests().discovery),
        TestCase(name: "GroupApplicationTests.installedBundles", run: GroupApplicationTests().installedBundles),
        TestCase(name: "GroupApplicationTests.persistence", run: GroupApplicationTests().persistence),
        TestCase(name: "MenuIndicatorTests.persistence", run: menuAppearancePersistence),
        TestCase(name: "MenuIndicatorTests.states", run: menuIndicatorStates),
        TestCase(name: "MenuIndicatorTests.shortcuts", run: menuShortcutTransitions),
        TestCase(name: "MenuIndicatorTests.deviceBranches", run: menuDeviceBranches),
        TestCase(name: "RecoveryTests.overlappingEvents", run: RecoveryTests().overlappingEvents),
        TestCase(name: "RecoveryTests.staleWakeCannotMuteNewGraph", run: RecoveryTests().staleWakeCannotMuteNewGraph),
        TestCase(name: "RecoveryTests.retryAndPolling", run: RecoveryTests().retryAndPolling),

        TestCase(name: "RouteGateTests.confirmationRequired", run: RouteGateTests().confirmationRequired),
        TestCase(name: "MenuIndicatorTests.multiple", run: multiGroupIndicators),
        TestCase(name: "RouteGateTests.simultaneousReaders", run: RouteGateTests().simultaneousReaders),
        TestCase(name: "RouteGateTests.rapidTransitions", run: RouteGateTests().rapidTransitions),
        TestCase(name: "RouteGateTests.failClosed", run: RouteGateTests().failClosed),
        TestCase(name: "RouteGateTests.pushToTalkRegression", run: RouteGateTests().pushToTalkRegression),
        TestCase(name: "ShortcutTests.routeMasks", run: shortcuts.routeMasks),

        // Shortcut resolution (keyboard state contract)
        TestCase(name: "ShortcutTests.defaultFourKeyboardStates", run: shortcuts.defaultFourKeyboardStates),
        TestCase(name: "ShortcutTests.extraModifierOrKeyPreventsFalseActivation", run: shortcuts.extraModifierOrKeyPreventsFalseActivation),
        TestCase(name: "ShortcutTests.unknownOrUnavailableKeyboardStateFailsClosed", run: shortcuts.unknownOrUnavailableKeyboardStateFailsClosed),
        TestCase(name: "ShortcutTests.duplicateOrInvalidShortcutsAreSilent", run: shortcuts.duplicateOrInvalidShortcutsAreSilent),
        TestCase(name: "ShortcutTests.keyCombinationShortcutRequiresExactModifiersAndSingleKey", run: shortcuts.keyCombinationShortcutRequiresExactModifiersAndSingleKey),
        TestCase(name: "ShortcutTests.suppressionDisablesAllShortcuts", run: shortcuts.suppressionDisablesAllShortcuts),
        TestCase(name: "ShortcutTests.modifierOnlyShortcutRequiresNoOrdinaryKey", run: shortcuts.modifierOnlyShortcutRequiresNoOrdinaryKey),
        TestCase(name: "ShortcutTests.modifierSetIgnoresUnrelatedHighFlagBits", run: shortcuts.modifierSetIgnoresUnrelatedHighFlagBits),

        // Shortcut recorder
        TestCase(name: "ShortcutRecordingTests.recordsLeftOptionModifierOnly", run: recording.recordsLeftOptionModifierOnly),
        TestCase(name: "ShortcutRecordingTests.recordsChordOfBothOptionKeys", run: recording.recordsChordOfBothOptionKeys),
        TestCase(name: "ShortcutRecordingTests.recordsKeyCombinationEvenWhenModifiersReleaseFirst", run: recording.recordsKeyCombinationEvenWhenModifiersReleaseFirst),
        TestCase(name: "ShortcutRecordingTests.pureEscapeCancels", run: recording.pureEscapeCancels),
        TestCase(name: "ShortcutRecordingTests.escapeWithModifierIsAValidShortcut", run: recording.escapeWithModifierIsAValidShortcut),
        TestCase(name: "ShortcutRecordingTests.multipleNonModifierKeysAreRejected", run: recording.multipleNonModifierKeysAreRejected),
        TestCase(name: "ShortcutRecordingTests.uncertainStateDoesNotCommit", run: recording.uncertainStateDoesNotCommit),

        // Ring buffer and drift compensation
        TestCase(name: "RingAndDriftTests.ringBufferWrapsAndReportsPeak", run: ring.ringBufferWrapsAndReportsPeak),
        TestCase(name: "RingAndDriftTests.ringBufferSanitizesNonFiniteAndClamps", run: ring.ringBufferSanitizesNonFiniteAndClamps),
        TestCase(name: "RingAndDriftTests.inactiveReaderOutputsExactSilenceEvenWithBufferedAudio", run: ring.inactiveReaderOutputsExactSilenceEvenWithBufferedAudio),
        TestCase(name: "RingAndDriftTests.activationDiscardsPreActivationAudioAndStartsFresh", run: ring.activationDiscardsPreActivationAudioAndStartsFresh),
        TestCase(name: "RingAndDriftTests.releaseSilencesImmediatelyAndNextPressExcludesOldBuffer", run: ring.releaseSilencesImmediatelyAndNextPressExcludesOldBuffer),
        TestCase(name: "RingAndDriftTests.inputErrorFailsClosedToSilence", run: ring.inputErrorFailsClosedToSilence),
        TestCase(name: "RingAndDriftTests.underrunRecoversAndReportsSilence", run: ring.underrunRecoversAndReportsSilence),
        TestCase(name: "RingAndDriftTests.excessBacklogDropsOldestFrames", run: ring.excessBacklogDropsOldestFrames),
        TestCase(name: "RingAndDriftTests.readerAbsorbsPositiveClockDrift", run: ring.readerAbsorbsPositiveClockDrift),
        TestCase(name: "RingAndDriftTests.readerAbsorbsNegativeClockDrift", run: ring.readerAbsorbsNegativeClockDrift),
        TestCase(name: "RingAndDriftTests.readerMaintainsTargetFillAtNominalRate", run: ring.readerMaintainsTargetFillAtNominalRate),

        TestCase(name: "NativeDeviceTests.invalidGraphsStaySilent", run: native.invalidGraphsStaySilent),
        TestCase(name: "NativeDeviceTests.discovery", run: native.discovery),
        TestCase(name: "NativeDeviceTests.missingAndInvalidPairs", run: native.missingAndInvalidPairs),
        TestCase(name: "NativeDeviceTests.engineDestinations", run: native.engineDestinations),
        TestCase(name: "NativeDeviceTests.idleAndSingleGroup", run: native.idleAndSingleGroup),
        TestCase(name: "NativeDeviceTests.firstLaunchPolicy", run: native.firstLaunchPolicy),
        TestCase(name: "NativeDeviceTests.upgradeAndRestore", run: native.upgradeAndRestore),
        TestCase(name: "NativeDeviceTests.blockedMigration", run: native.blockedMigration),
        TestCase(name: "NativeDeviceTests.preferencesSurviveDisconnect", run: native.preferencesSurviveDisconnect),

        // Preferences and device classification
        TestCase(name: "PreferencesAndDeviceTests.temporarySessionPreservesPreferences", run: prefs.temporarySessionPreservesPreferences),
        TestCase(name: "PreferencesAndDeviceTests.legacyProfilesBecomeGroups", run: prefs.legacyProfilesBecomeGroups),
        TestCase(name: "PreferencesAndDeviceTests.defaultsMatchRequestedGroups", run: prefs.defaultsMatchRequestedGroups),
        TestCase(name: "PreferencesAndDeviceTests.preferencesRoundTrip", run: prefs.preferencesRoundTrip),
        TestCase(name: "PreferencesAndDeviceTests.corruptOrFuturePreferencesFallBackToSafeDefaults", run: prefs.corruptOrFuturePreferencesFallBackToSafeDefaults),
        TestCase(name: "PreferencesAndDeviceTests.invalidShortcutsAreSanitizedOnLoadAndSave", run: prefs.invalidShortcutsAreSanitizedOnLoadAndSave),
        TestCase(name: "PreferencesAndDeviceTests.virtualDeviceFilteringAndOrdering", run: prefs.virtualDeviceFilteringAndOrdering),
        TestCase(name: "PreferencesAndDeviceTests.singleVirtualDeviceDoesNotSatisfyTwoGroups", run: prefs.singleVirtualDeviceDoesNotSatisfyTwoGroups),
        TestCase(name: "PreferencesAndDeviceTests.defaultVirtualDeviceAssignment", run: prefs.defaultVirtualDeviceAssignment),
        TestCase(name: "PreferencesAndDeviceTests.loopbackAppDevicesAreRecognizedAndMatchedByGroupName", run: prefs.loopbackAppDevicesAreRecognizedAndMatchedByGroupName)
    ]
}

let arguments = CommandLine.arguments
var filters: [String] = []
var index = 1
while index < arguments.count {
    if arguments[index] == "--filter", index + 1 < arguments.count {
        filters.append(arguments[index + 1])
        index += 2
    } else if arguments[index].hasPrefix("--filter=") {
        filters.append(String(arguments[index].dropFirst("--filter=".count)))
        index += 1
    } else {
        index += 1
    }
}

if arguments == [arguments[0], "--native-observe"] {
    do { exit(try observeNativeInputs() ? 0 : 1) } catch { print(error); exit(1) }
}
if arguments == [arguments[0], "--native-tone-child"] {
    do { try runNativeProducer() } catch { print(error); exit(1) }
    exit(0)
}
let sweep = arguments.contains("--native-buffer-sweep")
let nativeLive = arguments.contains("--native-live") || sweep
let allTests: [TestCase]
if sweep {
    allTests = [128, 192, 256, 512, 1024].map { (frames: UInt32) in
        TestCase(name: "NativeLive.buffer.\(frames)") { try runNativeBufferTest(frames) }
    }
} else if nativeLive {
    allTests = [
        TestCase(name: "NativeLive.pushToMute", run: runNativePushToMuteTest),
        TestCase(name: "NativeLive.writerLoss", run: runNativeWriterLossTest),
        TestCase(name: "NativeLive.syntheticRouting", run: runNativeLiveTest),
        TestCase(name: "NativeLive.steadySignal", run: runNativeSteadyTest),
        TestCase(name: "NativeLive.rebuild", run: runNativeRebuildTest)
    ]
} else {
    allTests = makeCoreTests() + (hardwareTestsEnabled() ? makeHardwareTests() : [])
}
let selected = allTests.filter { test in
    filters.isEmpty || filters.contains { test.name.localizedCaseInsensitiveContains($0) }
}

if nativeLive && selected.isEmpty {
    print("No native test matched the filter.")
    exit(1)
}
print("MicRouter test runner")
print("Selected \(selected.count) of \(allTests.count) tests\n")

var passed = 0
var failed = 0
var skipped = 0
let started = Date()

for test in selected {
    let skipsBefore = micRouterHardwareSkipCount
    let failuresBefore = micRouterTestFailures.count
    let checksBefore = micRouterCheckCount
    do {
        try test.run()
    } catch {
        micRouterTestFailures.append("\(test.name): threw \(error)")
    }
    let newFailures = Array(micRouterTestFailures[failuresBefore...])
    let checks = micRouterCheckCount - checksBefore
    if newFailures.isEmpty && micRouterHardwareSkipCount > skipsBefore {
        skipped += 1
    } else if newFailures.isEmpty {
        passed += 1
        print("PASS  \(test.name) (\(checks) checks)")
    } else {
        failed += 1
        print("FAIL  \(test.name)")
        for failure in newFailures {
            print("      \(failure)")
        }
    }
}

let elapsed = Date().timeIntervalSince(started)
print("\nSummary: \(passed) passed, \(failed) failed, \(skipped) skipped, \(micRouterCheckCount) expectations in \(String(format: "%.2f", elapsed))s")
if failed > 0 || micRouterTestFailures.contains(where: { !$0.hasPrefix("HARDWARE-SKIP") }) {
    exit(1)
}
exit(0)
