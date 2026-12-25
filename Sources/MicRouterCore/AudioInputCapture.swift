import Foundation
import CoreAudio
import AudioToolbox

/// Captures one physical microphone exactly once using an input-only AUHAL
/// unit, mixes its channels to mono, and publishes frames into the shared ring
/// buffer. No audio is written to disk or retained beyond the ring.
public final class AudioInputCapture {
    public let deviceID: AudioDeviceID
    public let deviceName: String
    public let ring: CaptureRingBuffer

    public private(set) var sampleRate: Double = 0
    public private(set) var hardwareChannels: Int = 0
    public private(set) var isPrepared = false
    public private(set) var isRunning = false

    private var audioUnit: AudioUnit?
    private let scratchCapacity = 8_192
    private let maxChannels = 32
    private let channelScratch: UnsafeMutablePointer<Float>
    private let monoScratch: UnsafeMutablePointer<Float>
    private let bufferListStorage: UnsafeMutableRawPointer

    public init(deviceID: AudioDeviceID, deviceName: String, ring: CaptureRingBuffer) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.ring = ring
        self.channelScratch = UnsafeMutablePointer<Float>.allocate(capacity: maxChannels * scratchCapacity)
        self.channelScratch.initialize(repeating: 0, count: maxChannels * scratchCapacity)
        self.monoScratch = UnsafeMutablePointer<Float>.allocate(capacity: scratchCapacity)
        self.monoScratch.initialize(repeating: 0, count: scratchCapacity)

        let ablSize = MemoryLayout<AudioBufferList>.size + (maxChannels - 1) * MemoryLayout<AudioBuffer>.size
        self.bufferListStorage = UnsafeMutableRawPointer.allocate(
            byteCount: ablSize,
            alignment: max(MemoryLayout<AudioBufferList>.alignment, MemoryLayout<AudioBuffer>.alignment)
        )
        self.bufferListStorage.initializeMemory(as: UInt8.self, repeating: 0, count: ablSize)
    }

    deinit {
        teardown()
        channelScratch.deinitialize(count: maxChannels * scratchCapacity)
        channelScratch.deallocate()
        monoScratch.deinitialize(count: scratchCapacity)
        monoScratch.deallocate()
        bufferListStorage.deallocate()
    }

    /// Create and configure the AUHAL unit and read its hardware format,
    /// without starting I/O yet. Returns the capture sample rate so output
    /// units can be configured before any device begins rendering.
    @discardableResult
    public func prepare() throws -> Double {
        if isPrepared { return sampleRate }

        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw CoreAudioError.startFailed(device: deviceName)
        }

        var unit: AudioUnit?
        try checkOSStatus(AudioComponentInstanceNew(component, &unit), "Create input AudioUnit")
        guard let unit else { throw CoreAudioError.startFailed(device: deviceName) }

        do {
            // Hardware input lives on bus 1; disable the unit's output side.
            var enableInput: UInt32 = 1
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enableInput, UInt32(MemoryLayout<UInt32>.size)),
                "Enable input I/O"
            )
            var disableOutput: UInt32 = 0
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &disableOutput, UInt32(MemoryLayout<UInt32>.size)),
                "Disable input unit output I/O"
            )

            var device = deviceID
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size)),
                "Select input device"
            )

            // Hardware format for the input bus.
            var hardwareFormat = AudioStreamBasicDescription()
            var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try checkOSStatus(
                AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardwareFormat, &formatSize),
                "Read input hardware format"
            )

            let rate = hardwareFormat.mSampleRate
            let channels = Int(hardwareFormat.mChannelsPerFrame)
            guard rate >= 8_000, rate <= 768_000, rate.isFinite else {
                throw CoreAudioError.unsupportedSampleRate(device: deviceName, rate: rate)
            }
            guard channels > 0 else { throw CoreAudioError.noInputChannels(device: deviceName) }
            guard channels <= maxChannels else {
                throw CoreAudioError.invalidStreamFormat(device: deviceName, detail: "\(channels) input channels (max \(maxChannels))")
            }

            self.sampleRate = rate
            self.hardwareChannels = channels

            // Client-side format on bus 1: Float32, non-interleaved, one buffer
            // per hardware channel. We mix to mono in the callback.
            var clientFormat = makeFloat32ASBD(sampleRate: rate, channels: channels, interleaved: false)
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &clientFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)),
                "Set input client format"
            )

            var maxFrames = UInt32(scratchCapacity)
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, UInt32(MemoryLayout<UInt32>.size)),
                "Set input slice size"
            )

            var callback = AURenderCallbackStruct(
                inputProc: micRouterInputCallback,
                inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
            )
            try checkOSStatus(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)),
                "Install input callback"
            )

            self.audioUnit = unit
            self.isPrepared = true
            return rate
        } catch {
            AudioComponentInstanceDispose(unit)
            self.audioUnit = nil
            throw error
        }
    }

    public func start() throws {
        guard isPrepared, let unit = audioUnit, !isRunning else { return }
        try checkOSStatus(AudioUnitInitialize(unit), "Initialize input AudioUnit")
        let startStatus = AudioOutputUnitStart(unit)
        guard startStatus == noErr else {
            AudioUnitUninitialize(unit)
            ring.setInputStopped()
            throw CoreAudioError.osStatus(operation: "Start input AudioUnit", status: startStatus)
        }
        isRunning = true
    }

    /// Stop I/O immediately and mark the ring unhealthy so outputs fail to
    /// silence even if a callback was in flight.
    public func stop() {
        ring.setInputStopped()
        if let unit = audioUnit {
            if isRunning {
                AudioOutputUnitStop(unit)
            }
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }
        isRunning = false
        isPrepared = false
    }

    public func teardown() {
        stop()
    }

    // MARK: - Real-time callback

    fileprivate func handleInput(
        actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        timestamp: UnsafePointer<AudioTimeStamp>,
        frameCount: UInt32
    ) -> OSStatus {
        guard let unit = audioUnit else { return noErr }
        let frames = Int(frameCount)
        guard frames > 0, frames <= scratchCapacity, hardwareChannels > 0 else {
            ring.reportInputError()
            return noErr
        }

        let channels = hardwareChannels
        let ablPointer = bufferListStorage.assumingMemoryBound(to: AudioBufferList.self)
        ablPointer.pointee.mNumberBuffers = UInt32(channels)

        // Rebuild buffer descriptors for this slice. Each channel uses its own
        // preallocated region of channelScratch.
        let buffers = UnsafeMutableAudioBufferListPointer(ablPointer)
        let byteSize = UInt32(frames * MemoryLayout<Float>.size)
        for channel in 0..<channels {
            buffers[channel] = AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: byteSize,
                mData: channelScratch + channel * scratchCapacity
            )
        }

        let status = AudioUnitRender(unit, actionFlags, timestamp, 1, frameCount, ablPointer)
        guard status == noErr else {
            ring.reportInputError()
            return noErr
        }

        // Mix all hardware channels down to mono. This handles mono and
        // multi-channel physical microphones without relying on AUHAL channel
        // mapping heuristics.
        let scale = channels > 1 ? 1.0 / Float(channels) : 1.0
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels {
                sum += channelScratch[channel * scratchCapacity + frame]
            }
            monoScratch[frame] = sum * scale
        }

        ring.write(samples: monoScratch, count: frames)
        return noErr
    }
}

private func micRouterInputCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let capture = Unmanaged<AudioInputCapture>.fromOpaque(inRefCon).takeUnretainedValue()
    return capture.handleInput(actionFlags: ioActionFlags, timestamp: inTimeStamp, frameCount: inNumberFrames)
}

/// Build a canonical Float32 AudioStreamBasicDescription.
public func makeFloat32ASBD(sampleRate: Double, channels: Int, interleaved: Bool) -> AudioStreamBasicDescription {
    var format = AudioStreamBasicDescription()
    format.mSampleRate = sampleRate
    format.mFormatID = kAudioFormatLinearPCM
    format.mFormatFlags = kAudioFormatFlagIsFloat
        | kAudioFormatFlagIsPacked
        | kAudioFormatFlagsNativeEndian
        | (interleaved ? 0 : kAudioFormatFlagIsNonInterleaved)
    format.mBitsPerChannel = 32
    format.mChannelsPerFrame = UInt32(channels)
    format.mFramesPerPacket = 1
    let bytesPerFrame = UInt32(MemoryLayout<Float>.size * channels)
    if interleaved {
        format.mBytesPerFrame = bytesPerFrame
        format.mBytesPerPacket = bytesPerFrame
    } else {
        // For non-interleaved PCM, bytes per frame/packet describe one channel.
        format.mBytesPerFrame = UInt32(MemoryLayout<Float>.size)
        format.mBytesPerPacket = UInt32(MemoryLayout<Float>.size)
    }
    return format
}
