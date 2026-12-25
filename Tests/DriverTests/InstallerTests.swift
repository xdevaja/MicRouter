import Foundation

@main
struct InstallerTests {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MicRouter's test \(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let hal = root.appendingPathComponent("HAL")
        let source = root.appendingPathComponent(NativeDriver.name)
        let packaged = URL(fileURLWithPath: CommandLine.arguments[1])
        try fm.copyItem(at: packaged, to: source)
        let target = hal.appendingPathComponent(NativeDriver.name)
        let neighbor = hal.appendingPathComponent("OtherAudio.driver")
        try fm.createDirectory(at: neighbor, withIntermediateDirectories: true)
        let marker = neighbor.appendingPathComponent("untouched")
        try Data("independent".utf8).write(to: marker)

        func command(_ action: NativeDriver.Action) throws -> String {
            try NativeDriver.transaction(action, source: source, directory: hal)
        }
        func execute(_ script: String) throws {
            assert(!script.contains("coreaudiod") && !script.contains("/Library/Audio/Plug-Ins/HAL"))
            try NativeDriver.run("/bin/sh", ["-c", script])
        }
        func expectFailure(_ script: String) {
            do {
                try execute(script)
                fatalError("Unsafe operation unexpectedly succeeded")
            } catch { }
        }

        let state = NativeDriver.inspect(source)
        guard case .installed(let version, true) = state else { fatalError("Invalid fixture") }
        assert(NativeDriver.inspect(target) == .absent)
        try execute(command(.install))
        assert(NativeDriver.inspect(target) == state)
        expectFailure(try command(.install))
        print("PASS  install version \(version), quoted paths and duplicate refusal")

        let notice = "Contents/Resources/NOTICE.md"
        let altered = Data("changed".utf8)
        let pending = try command(.repair)
        let failedActivation = pending.replacingOccurrences(of: #"/bin/mv "$staged" "$target""#, with: "false")
        assert(failedActivation != pending)
        expectFailure(failedActivation)
        assert(NativeDriver.inspect(target) == state)
        try altered.write(to: source.appendingPathComponent(notice))
        expectFailure(pending)
        assert(NativeDriver.inspect(target) == state)
        let invalidRepair = try? command(.repair)
        assert(invalidRepair == nil)
        try fm.removeItem(at: source)
        try fm.copyItem(at: packaged, to: source)
        try fm.removeItem(at: target.appendingPathComponent("Contents/MacOS/MicRouterAudio"))
        assert(NativeDriver.inspect(target) == .installed(version: version, valid: false))
        try execute(command(.repair))
        assert(NativeDriver.inspect(target) == state)
        print("PASS  source tampering refused, existing driver preserved, missing executable repaired")

        try execute(command(.uninstall))
        assert(NativeDriver.inspect(target) == .absent)
        try fm.createSymbolicLink(at: target, withDestinationURL: neighbor)
        assert(NativeDriver.inspect(target) == .conflict)
        expectFailure(try command(.uninstall))
        expectFailure(try command(.repair))
        try fm.removeItem(at: target)
        try fm.createDirectory(at: target.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let foreign = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "other.driver"],
                                                          format: .xml, options: 0)
        try foreign.write(to: target.appendingPathComponent("Contents/Info.plist"))
        assert(NativeDriver.inspect(target) == .conflict)
        expectFailure(try command(.repair))
        expectFailure(try command(.uninstall))
        let remaining = try fm.contentsOfDirectory(atPath: hal.path)
        assert(Set(remaining) == [target.lastPathComponent, neighbor.lastPathComponent])
        let contents = try Data(contentsOf: marker)
        assert(contents == Data("independent".utf8))
        print("PASS  uninstall, symlink and foreign bundle protection, neighboring driver preserved")
    }
}
