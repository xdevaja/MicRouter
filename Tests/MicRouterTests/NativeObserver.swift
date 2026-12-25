import Foundation
import CoreGraphics
import MicRouterCore

/// Observe the packaged app from another process. Retain only aggregate counts.
func observeNativeInputs() throws -> Bool {
    var readers: [LoopbackReader] = []
    defer { readers.forEach { $0.stop() } }
    for device in try nativeMicrophones() {
        readers.append(try LoopbackReader(device: device))
    }
    let clock = ProcessInfo.processInfo
    let deadline = clock.systemUptime + 90
    var last = -1
    var changed = clock.systemUptime
    var offsets = readers.map { $0.ring.writeIndex }
    var good = [0, 0, 0, 0]
    var sampled = good
    var unexpected = 0
    var transitions = 0
    while clock.systemUptime < deadline {
        Thread.sleep(forTimeInterval: 0.03)
        let flags = ModifierSet(cgFlagsRawValue: CGEventSource.flagsState(.hidSystemState).rawValue)
        let state = (flags.contains(.leftOption) ? 1 : 0) + (flags.contains(.rightOption) ? 2 : 0)
        if state != last {
            if last >= 0 { transitions += 1 }
            last = state
            changed = clock.systemUptime
            good[0] = 0 // Require fresh silence after the final release.
        }
        let ends = readers.map { $0.ring.writeIndex }
        defer { offsets = ends }
        guard clock.systemUptime - changed > 0.15,
              readers.indices.allSatisfy({ readers[$0].ring.inputHealthy &&
                  ends[$0] - offsets[$0] >= 960 }) else { continue }
        sampled[state] += 1
        let peaks = readers.map { $0.latestWindow(frames: 960).peak }
        if (state != 1 && peaks[0] != 0) || (state != 2 && peaks[1] != 0) {
            unexpected += 1
        } else if state == 0 || state == 3 || peaks[state - 1] > 0.001 {
            good[state] += 1
            if good[state] == 10 && (state != 0 || transitions > 0) {
                print(["Released: silent", "Left: signal on 1", "Right: signal on 2", "Both: silent"][state])
                fflush(stdout)
            }
        }
        if state == 0 && good.allSatisfy({ $0 >= 10 }) && transitions >= 10 { break }
    }
    print("Sampled windows [released, left, right, both]", sampled)
    print("Valid windows [released, left, right, both]", good,
          "unexpected signal", unexpected, "Option transitions", transitions)
    return good.allSatisfy { $0 >= 10 } && transitions >= 10 && unexpected == 0 && last == 0
}
