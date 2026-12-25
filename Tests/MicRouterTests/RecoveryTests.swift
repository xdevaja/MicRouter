import MicRouterCore

struct RecoveryTests {
    func overlappingEvents() {
        for first in [RecoveryState.Blocker.systemSleep, .displaySleep, .locked] {
            var state = RecoveryState()
            expect(state.update(first, active: false) == .unchanged)
            expect(state.update(first, active: true) == .pause)
            for blocker in [RecoveryState.Blocker.locked, .displaySleep, .systemSleep] {
                expect(state.update(blocker, active: true) == .unchanged)
            }
            expect(state.update(.displaySleep, active: false) == .unchanged)
            expect(state.update(.systemSleep, active: false) == .unchanged)
            expect(state.suspended)
            expect(state.update(.locked, active: false) == .resume)
            expect(!state.suspended)
            expect(state.update(.locked, active: false) == .unchanged)
        }
        var state = RecoveryState()
        expect(state.update(.locked, active: true) == .pause)
        expect(state.update(.displaySleep, active: true) == .unchanged)
        expect(state.update(.locked, active: false) == .unchanged)
        expect(state.update(.displaySleep, active: false) == .resume)
    }

    func staleWakeCannotMuteNewGraph() {
        let sequence = RebuildSequence()
        let changes = RebuildSequence()
        let wake = sequence.pending(sequence.advance()) { changes.advance() }
        let device = sequence.pending(sequence.advance()) { changes.advance() }
        device.perform()
        expectEqual(changes.current, 1)
        wake.perform()
        expectEqual(changes.current, 1)
        let beforeLock = sequence.pending(sequence.advance()) { changes.advance() }
        sequence.advance()
        beforeLock.perform()
        expectEqual(changes.current, 1)
    }

    func retryAndPolling() {
        expectEqual((0...5).map { RecoveryState.retryDelay(attempt: $0) }, [2, 4, 8, nil, nil, nil])
        expect(!RecoveryState.shouldScanDevices(visible: false, recovering: false, elapsed: 4.99))
        expect(RecoveryState.shouldScanDevices(visible: false, recovering: false, elapsed: 5))
        expect(RecoveryState.shouldScanDevices(visible: true, recovering: false, elapsed: 0))
        expect(RecoveryState.shouldScanDevices(visible: false, recovering: true, elapsed: 0))
    }
}
