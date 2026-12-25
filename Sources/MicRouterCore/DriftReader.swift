import Foundation

/// Per-output adaptive reader for the shared capture ring.
///
/// Responsibilities:
/// - Gate inactive groups to digital silence.
/// - Never consume audio captured before the current push-to-talk press:
///   every activation starts from the write position observed after the gate
///   opens and primes a small fresh buffer first.
/// - Absorb clock drift between the physical microphone and a virtual device
///   with a tiny variable-rate linear interpolator (±0.5 %). Underruns and
///   overruns are recovered by re-priming / dropping the oldest frames.
///
/// This type is intentionally not thread-safe: each instance is owned by a
/// single output render callback.
public final class DriftReader {
    public let prefillFrames: Int
    public let targetFillFrames: Int
    public let maxFillFrames: Int
    public let maxCorrection: Double
    public let gain: Double

    public private(set) var isPrimed = false
    public private(set) var underrunCount: UInt64 = 0
    public private(set) var overflowCount: UInt64 = 0
    public private(set) var framesSkipped: UInt64 = 0

    private var activation: RouteGate.Activation?
    private var activationStartWrite: Int64 = 0
    private var readPosition: Double = 0
    private var lastAvailable: Int = 0

    public init(sampleRate: Double, maxCorrection: Double = 0.005, gain: Double = 0.05) {
        let rate = max(8_000, sampleRate)
        let prefill = max(Int((rate * 0.010).rounded()), 128)
        let target = max(Int((rate * 0.015).rounded()), prefill + 64)
        self.prefillFrames = prefill
        self.targetFillFrames = target
        self.maxFillFrames = max(Int((rate * 0.100).rounded()), target * 4)
        self.maxCorrection = max(0, maxCorrection)
        self.gain = max(0, gain)
    }

    public func reset() {
        activation = nil
        isPrimed = false
        activationStartWrite = 0
        readPosition = 0
        lastAvailable = 0
    }

    /// Caller checks the same activation again after copying to the device.
    func render(into output: UnsafeMutablePointer<Float>, frameCount: Int, ring: CaptureRingBuffer,
                activation next: RouteGate.Activation?) {
        if activation != next {
            reset()
            activation = next
        }
        render(into: output, frameCount: frameCount, ring: ring, active: next != nil)
    }

    /// Render `frameCount` mono frames. Inactive or unhealthy states always
    /// produce exact zeros and discard any buffered history.
    public func render(
        into output: UnsafeMutablePointer<Float>,
        frameCount: Int,
        ring: CaptureRingBuffer,
        active: Bool
    ) {
        guard frameCount > 0 else { return }

        guard active, ring.inputHealthy else {
            reset()
            output.update(repeating: 0, count: frameCount)
            return
        }

        let write = ring.writeIndex

        if !isPrimed {
            // Observe the write position only after the gate opened. Anything
            // captured earlier is stale and is deliberately excluded.
            activationStartWrite = write
            isPrimed = true
            readPosition = Double(write)
            lastAvailable = 0
            output.update(repeating: 0, count: frameCount)
            return
        }

        // Wait for a fresh pre-roll captured entirely after activation.
        if write - activationStartWrite < Int64(prefillFrames) {
            output.update(repeating: 0, count: frameCount)
            return
        }

        if readPosition < Double(activationStartWrite) {
            readPosition = Double(activationStartWrite)
        }

        let floorStart = Int64(floor(readPosition))
        var available = write - floorStart

        if available <= 0 {
            underrunCount &+= 1
            reset()
            output.update(repeating: 0, count: frameCount)
            return
        }

        if available > Int64(maxFillFrames) {
            // The reader fell too far behind; drop the oldest audio rather
            // than accumulating unbounded latency.
            let desiredPosition = write - Int64(targetFillFrames)
            if desiredPosition > floorStart {
                framesSkipped &+= UInt64(desiredPosition - floorStart)
                overflowCount &+= 1
                readPosition = Double(desiredPosition)
                available = write - desiredPosition
            }
        }

        lastAvailable = Int(available)

        let error = Double(available - Int64(targetFillFrames)) / Double(max(1, targetFillFrames))
        let correction = max(-maxCorrection, min(maxCorrection, error * gain))
        let rate = 1.0 + correction

        var produced = 0
        var underflowed = false

        while produced < frameCount {
            let floorPosition = Int64(floor(readPosition))
            let fraction = readPosition - Double(floorPosition)
            let remaining = write - floorPosition

            if remaining <= 0 {
                underflowed = true
                break
            }

            let first = ring.sample(at: floorPosition)
            if fraction > 0.000_001 && remaining >= 2 {
                let second = ring.sample(at: floorPosition + 1)
                output[produced] = first + (second - first) * Float(fraction)
            } else {
                output[produced] = first
            }

            readPosition += rate
            produced += 1
        }

        if produced < frameCount {
            output.advanced(by: produced).update(repeating: 0, count: frameCount - produced)
        }

        if underflowed {
            underrunCount &+= 1
            reset()
            return
        }

        for i in 0..<frameCount where !output[i].isFinite {
            output[i] = 0
        }
    }

    /// Number of fresh frames available above the target at the last render.
    /// Exposed for diagnostics and tests.
    public var lastAvailableFrames: Int { lastAvailable }
}
