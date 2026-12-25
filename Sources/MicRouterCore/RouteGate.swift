import Synchronization

/// One control writer under AudioEngine.stateLock. Each callback reads only
/// its own generation and the shared mask. No retries or collection changes.
final class RouteGate: Sendable {
    private final class Slot: Sendable {
        let generation = Atomic<UInt64>(0)
    }
    private let slots = (0..<8).map { _ in Slot() }
    private let mask = Atomic<UInt8>(0)
    private let failed = Atomic<Bool>(false)

    var current: UInt8 { failed.load(ordering: .acquiring) ? 0 : mask.load(ordering: .acquiring) }
    var hasFailed: Bool { failed.load(ordering: .acquiring) }

    func publish(_ next: UInt8) {
        let previous = mask.load(ordering: .relaxed)
        guard previous != next else { return }
        // Advance before opening. A mute and release between renders must
        // invalidate this reader without interrupting other live readers.
        let opening = next & ~previous
        for index in slots.indices where opening & (1 << index) != 0 {
            slots[index].generation.wrappingAdd(1, ordering: .releasing)
        }
        mask.store(next, ordering: .releasing)
    }

    // A render fault silences all outputs until the graph is replaced.
    func reportFailure() { failed.store(true, ordering: .releasing) }

    func resetAfterStop() {
        publish(0)
        failed.store(false, ordering: .releasing)
    }

    struct Activation: Equatable {
        let generation: UInt64
        let inputErrors: UInt64
    }

    func activation(slot: Int, ring: CaptureRingBuffer) -> Activation? {
        guard slots.indices.contains(slot) else { return nil }
        let generation = slots[slot].generation.load(ordering: .acquiring)
        let errors = ring.inputErrorCount
        guard current & (1 << slot) != 0, ring.inputHealthy,
              generation == slots[slot].generation.load(ordering: .acquiring),
              errors == ring.inputErrorCount else { return nil }
        return Activation(generation: generation, inputErrors: errors)
    }
}
