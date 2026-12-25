import CoreAudio
import Foundation

// Compiled in the scratch MicRouterCore target only. No HAL lookups or streams.
public enum SettingsDevices {
    public static let input = AudioDeviceInfo(
        id: 1, uid: "test.input", name: "Test Microphone", manufacturer: "Fixture",
        inputChannels: 1, outputChannels: 0, nominalSampleRate: 48_000, isAlive: true,
        transportType: kAudioDeviceTransportTypeBuiltIn, isHidden: false)

    public static let outputs = (1...2).map { n in
        AudioDeviceInfo(id: UInt32(n + 1), uid: "com.microuter.microphone.\(n)",
                        name: "MicRouter \(n)", manufacturer: "Fixture", inputChannels: 1,
                        outputChannels: 0, nominalSampleRate: 48_000, isAlive: true,
                        transportType: kAudioDeviceTransportTypeVirtual, isHidden: false)
    }

    public static func liveRoute(_ group: RoutingGroup) -> RouteStatus {
        RouteStatus(id: group.id, name: group.name, outputDeviceName: outputs[0].name,
                    outputHealthy: true, renderPeak: 0.5, underruns: 0, overflows: 0, isTransmitting: true)
    }
}
