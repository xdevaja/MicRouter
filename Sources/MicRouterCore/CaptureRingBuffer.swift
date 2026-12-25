import Foundation
import Synchronization

/// Single-producer / multi-reader ring buffer of mono Float32 microphone
/// samples. Only the input AudioUnit callback writes; every virtual output
/// callback reads at its own pace. Indices are absolute frame counts that wrap
/// through the power-of-two storage.
public final class CaptureRingBuffer: @unchecked Sendable {
    public let capacity: Int
    private let mask: Int64
    private let storage: UnsafeMutablePointer<Float>

    private let writeIndexAtomic = Atomic<Int64>(0)
    private let inputHealthyAtomic = Atomic<UInt8>(0)
    private let inputErrorCountAtomic = Atomic<UInt64>(0)
    private let inputPeakBitsAtomic = Atomic<UInt32>(0)
    private let framesWrittenAtomic = Atomic<UInt64>(0)

    public init(capacity: Int = 16_384) {
        precondition(capacity > 0 && (capacity & (capacity - 1)) == 0, "capacity must be a power of two")
        self.capacity = capacity
        self.mask = Int64(capacity - 1)
        self.storage = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        self.storage.initialize(repeating: 0, count: capacity)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    public var writeIndex: Int64 {
        writeIndexAtomic.load(ordering: .acquiring)
    }

    public var inputHealthy: Bool {
        inputHealthyAtomic.load(ordering: .acquiring) != 0
    }

    public var inputErrorCount: UInt64 {
        inputErrorCountAtomic.load(ordering: .acquiring)
    }

    public var framesWritten: UInt64 {
        framesWrittenAtomic.load(ordering: .acquiring)
    }

    public var inputPeak: Float {
        Float(bitPattern: inputPeakBitsAtomic.load(ordering: .relaxed))
    }

    public func sample(at absoluteIndex: Int64) -> Float {
        storage[Int(absoluteIndex & mask)]
    }

    /// Called only from the single AudioUnit input callback.
    public func write(samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else {
            inputPeakBitsAtomic.store(Float(0).bitPattern, ordering: .relaxed)
            return
        }

        let oldWriteIndex = writeIndexAtomic.load(ordering: .relaxed)
        let drop = max(0, count - capacity)
        let firstIndex = oldWriteIndex + Int64(drop)
        var peak: Float = 0

        for i in drop..<count {
            var value = samples[i]
            if !value.isFinite { value = 0 }
            if value > 1 { value = 1 }
            if value < -1 { value = -1 }
            storage[Int((firstIndex + Int64(i - drop)) & mask)] = value
            let magnitude = abs(value)
            if magnitude > peak { peak = magnitude }
        }

        let start = firstIndex

        // Publish data before the release-store of the write index.
        writeIndexAtomic.store(start + Int64(count), ordering: .releasing)
        framesWrittenAtomic.store(framesWrittenAtomic.load(ordering: .relaxed) &+ UInt64(count), ordering: .relaxed)
        inputPeakBitsAtomic.store(peak.bitPattern, ordering: .relaxed)
        inputHealthyAtomic.store(1, ordering: .releasing)
    }

    public func write(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            write(samples: base, count: buffer.count)
        }
    }

    public func reportInputError() {
        inputHealthyAtomic.store(0, ordering: .releasing)
        inputPeakBitsAtomic.store(Float(0).bitPattern, ordering: .relaxed)
        inputErrorCountAtomic.store(inputErrorCountAtomic.load(ordering: .relaxed) &+ 1, ordering: .relaxed)
    }

    public func setInputStopped() {
        inputHealthyAtomic.store(0, ordering: .releasing)
        inputPeakBitsAtomic.store(Float(0).bitPattern, ordering: .relaxed)
    }
}
