import Foundation
@testable import MicRouterCore

struct RingAndDriftTests {
    private func render(_ reader: DriftReader, _ ring: CaptureRingBuffer, active: Bool, frames: Int = 512) -> [Float] {
        var output = [Float](repeating: 0, count: frames)
        output.withUnsafeMutableBufferPointer { buffer in
            reader.render(into: buffer.baseAddress!, frameCount: frames, ring: ring, active: active)
        }
        return output
    }

    private func maxAbs(_ values: [Float]) -> Float {
        values.reduce(Float(0)) { max($0, abs($1)) }
    }

    func ringBufferWrapsAndReportsPeak() {
        let ring = CaptureRingBuffer(capacity: 16)
        expect(!ring.inputHealthy)
        expect(ring.writeIndex == 0)

        ring.write((0..<10).map { Float($0) / 10 })
        expect(ring.inputHealthy)
        expect(ring.writeIndex == 10)
        expect(abs(ring.inputPeak - 0.9) < 0.0001)
        expect(ring.sample(at: 0) == 0)
        expect(abs(ring.sample(at: 9) - 0.9) < 0.0001)

        // Wrap around and verify absolute indexing.
        ring.write([1, -1, 0.5, 0.25, 0.75, 0.125, 0, 0.375])
        expect(ring.writeIndex == 18)
        expect(abs(ring.sample(at: 10) - 1) < 0.0001)
        expect(abs(ring.sample(at: 11) + 1) < 0.0001)
        expect(abs(ring.sample(at: 14) - 0.75) < 0.0001)
        expect(ring.sample(at: 16) == 0)
        expect(abs(ring.sample(at: 17) - 0.375) < 0.0001)

        ring.reportInputError()
        expect(!ring.inputHealthy)
        expect(ring.inputErrorCount == 1)
        expect(ring.inputPeak == 0)
    }

    func ringBufferSanitizesNonFiniteAndClamps() {
        let ring = CaptureRingBuffer(capacity: 8)
        ring.write([Float.nan, Float.infinity, 2.0, -3.0, 0.5])
        expect(ring.sample(at: 0) == 0)
        expect(ring.sample(at: 1) == 0)
        expect(ring.sample(at: 2) == 1)
        expect(ring.sample(at: 3) == -1)
        expect(ring.sample(at: 4) == 0.5)
    }

    func inactiveReaderOutputsExactSilenceEvenWithBufferedAudio() {
        let ring = CaptureRingBuffer(capacity: 4096)
        let reader = DriftReader(sampleRate: 48_000)
        ring.write([Float](repeating: 0.8, count: 2000))

        let out = render(reader, ring, active: false)
        expect(out.count == 512)
        expect(out.allSatisfy { $0 == 0 })
        expect(!reader.isPrimed)
    }

    func activationDiscardsPreActivationAudioAndStartsFresh() {
        let ring = CaptureRingBuffer(capacity: 16_384)
        let reader = DriftReader(sampleRate: 48_000)

        // Loud "stale" audio captured before the shortcut was pressed.
        ring.write([Float](repeating: 0.9, count: 1000))

        // First active callback after the gate opens anchors at the current
        // write position and outputs silence while priming.
        let priming = render(reader, ring, active: true)
        expect(priming.allSatisfy { $0 == 0 })
        expect(reader.isPrimed)

        // Fresh audio captured after activation.
        ring.write([Float](repeating: 0.25, count: 1200))
        let fresh = render(reader, ring, active: true)
        expect(abs(fresh[0] - 0.25) < 0.0001)
        expect(abs(maxAbs(fresh) - 0.25) < 0.0001)
        expect(fresh.allSatisfy { abs($0 - 0.25) < 0.0001 })
    }

    func releaseSilencesImmediatelyAndNextPressExcludesOldBuffer() {
        let ring = CaptureRingBuffer(capacity: 16_384)
        let reader = DriftReader(sampleRate: 48_000)

        // First press: make the ring healthy, anchor, then feed fresh audio.
        ring.write([Float](repeating: 0, count: 480))
        let firstAnchor = render(reader, ring, active: true)
        expect(firstAnchor.allSatisfy { $0 == 0 })
        ring.write([Float](repeating: 0.5, count: 1200))
        let active = render(reader, ring, active: true)
        expect(abs(active[0] - 0.5) < 0.0001)

        // Release: the very next render must be exact zeros.
        let released = render(reader, ring, active: false)
        expect(released.allSatisfy { $0 == 0 })
        expect(!reader.isPrimed)

        // While inactive, more speech-like audio accumulates in the ring.
        ring.write([Float](repeating: 0.7, count: 2000))

        // Second press: must re-prime from now, never consume the 0.7 history.
        let secondAnchor = render(reader, ring, active: true)
        expect(secondAnchor.allSatisfy { $0 == 0 })
        ring.write([Float](repeating: 0.2, count: 1200))
        let secondActive = render(reader, ring, active: true)
        expect(abs(secondActive[0] - 0.2) < 0.0001)
        expect(secondActive.allSatisfy { abs($0 - 0.2) < 0.0001 })
    }

    func inputErrorFailsClosedToSilence() {
        let ring = CaptureRingBuffer(capacity: 16_384)
        let reader = DriftReader(sampleRate: 48_000)

        ring.write([Float](repeating: 0, count: 480))
        _ = render(reader, ring, active: true)
        ring.write([Float](repeating: 0.5, count: 1200))
        let active = render(reader, ring, active: true)
        expect(abs(active[0] - 0.5) < 0.0001)

        ring.reportInputError()
        let failed = render(reader, ring, active: true)
        expect(failed.allSatisfy { $0 == 0 })
        expect(!reader.isPrimed)
    }

    func underrunRecoversAndReportsSilence() {
        let ring = CaptureRingBuffer(capacity: 16_384)
        let reader = DriftReader(sampleRate: 48_000)

        ring.write([Float](repeating: 0, count: 480))
        _ = render(reader, ring, active: true) // anchor
        ring.write([Float](repeating: 0.5, count: 600))
        let first = render(reader, ring, active: true, frames: 512) // 600 available, starts here
        expect(abs(first[0] - 0.5) < 0.0001)

        // Continue rendering without new input. Eventually the reader must
        // underrun, emit exact zeros, and stop being primed.
        var sawUnderrun = false
        for _ in 0..<5 {
            _ = render(reader, ring, active: true, frames: 512)
            if reader.underrunCount > 0 {
                sawUnderrun = true
                expect(!reader.isPrimed)
                break
            }
        }
        expect(sawUnderrun)
        let after = render(reader, ring, active: true)
        expect(after.allSatisfy { $0 == 0 })
    }

    func excessBacklogDropsOldestFrames() {
        let ring = CaptureRingBuffer(capacity: 32_768)
        let reader = DriftReader(sampleRate: 48_000)

        ring.write([Float](repeating: 0, count: 480))
        _ = render(reader, ring, active: true) // anchor
        ring.write([Float](repeating: 0.5, count: 1200))
        _ = render(reader, ring, active: true)
        expect(reader.overflowCount == 0)

        // Simulate a huge backlog while the output thread was stalled.
        ring.write([Float](repeating: 0.1, count: 12_000))
        let out = render(reader, ring, active: true)
        expect(reader.overflowCount == 1)
        expect(reader.framesSkipped > 0)
        expect(abs(out[0] - 0.1) < 0.0001)
        expect(out.allSatisfy { abs($0 - 0.1) < 0.0001 })
    }

    private func runDriftSimulation(
        inputRate: Double,
        blocks: Int = 1500
    ) -> (underruns: UInt64, overflows: UInt64, silentFramesAfterWarmup: Int, lastAvailable: Int) {
        let ring = CaptureRingBuffer(capacity: 32_768)
        let reader = DriftReader(sampleRate: 48_000)
        let framesPerBlock = 512

        // Make the ring healthy, anchor the reader, then feed a prefill.
        ring.write([Float](repeating: 0, count: 480))
        _ = render(reader, ring, active: true, frames: framesPerBlock)
        ring.write([Float](repeating: 0.5, count: 2000))

        var accumulator = 0.0
        var silentAfterWarmup = 0

        for block in 0..<blocks {
            accumulator += Double(framesPerBlock) * inputRate / 48_000.0
            let framesToWrite = Int(floor(accumulator))
            accumulator -= Double(framesToWrite)
            if framesToWrite > 0 {
                ring.write([Float](repeating: 0.5, count: framesToWrite))
            }
            let out = render(reader, ring, active: true, frames: framesPerBlock)
            if block > 10 && !out.allSatisfy({ abs($0 - 0.5) < 0.0001 }) {
                silentAfterWarmup += 1
            }
        }

        return (reader.underrunCount, reader.overflowCount, silentAfterWarmup, reader.lastAvailableFrames)
    }

    func readerAbsorbsPositiveClockDrift() {
        let result = runDriftSimulation(inputRate: 48_000 * 1.00015) // +150 ppm
        expect(result.underruns == 0)
        expect(result.overflows == 0)
        expect(result.silentFramesAfterWarmup == 0)
        expect(result.lastAvailable > 400)
        expect(result.lastAvailable < 1100)
    }

    func readerAbsorbsNegativeClockDrift() {
        let result = runDriftSimulation(inputRate: 48_000 * 0.99985) // -150 ppm
        expect(result.underruns == 0)
        expect(result.overflows == 0)
        expect(result.silentFramesAfterWarmup == 0)
        expect(result.lastAvailable > 400)
        expect(result.lastAvailable < 1100)
    }

    func readerMaintainsTargetFillAtNominalRate() {
        let result = runDriftSimulation(inputRate: 48_000, blocks: 1500)
        expect(result.underruns == 0)
        expect(result.overflows == 0)
        expect(result.silentFramesAfterWarmup == 0)
        expect(abs(result.lastAvailable - 720) < 80)
    }
}
