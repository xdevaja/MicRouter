import Foundation
import CryptoKit

/// Only the packaged app can supply an installation source. The privileged
/// operation never searches PATH, the current directory or adjacent projects.
public enum NativeDriver {
    public enum Action: String, Sendable {
        case install = "Install"
        case repair = "Repair"
        case uninstall = "Uninstall"
    }

    public enum State: Equatable, Sendable {
        case absent
        case installed(version: String, valid: Bool)
        case conflict
    }

    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    static let name = "MicRouterAudio.driver"
    static let identifier = "com.microuter.audiodriver"
    static let systemHAL = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL", isDirectory: true)
    static let files = ["Info.plist", "MacOS/MicRouterAudio", "Resources/NOTICE.md", "_CodeSignature/CodeResources"]

    private static var source: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Resources").appendingPathComponent(name)
    }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    static func inspect(_ url: URL) -> State {
        let fm = FileManager.default
        if isLink(url) { return .conflict }
        guard fm.fileExists(atPath: url.path) else { return .absent }
        let contents = url.appendingPathComponent("Contents")
        let plist = contents.appendingPathComponent("Info.plist")
        guard !isLink(contents), !isLink(plist),
              let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier else { return .conflict }
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let executable = contents.appendingPathComponent("MacOS/MicRouterAudio")
        let valid = !version.isEmpty && !build.isEmpty
            && info["CFBundleExecutable"] as? String == "MicRouterAudio"
            && fm.isExecutableFile(atPath: executable.path)
            && files.allSatisfy {
                let file = contents.appendingPathComponent($0)
                return !isLink(file) && !isLink(file.deletingLastPathComponent()) && fm.fileExists(atPath: file.path)
            }
            && (try? run("/usr/bin/codesign", ["--verify", "--strict", url.path])) != nil
        return .installed(version: version.isEmpty ? "Unknown" : "\(version) (\(build))", valid: valid)
    }

    public static func installedState() -> State {
        inspect(systemHAL.appendingPathComponent(name))
    }

    public static func bundledVersion() -> String? {
        guard case .installed(let version, true) = inspect(source) else { return nil }
        return version
    }

    @discardableResult
    static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard task.terminationStatus == 0 else {
            if text.contains("(-128)") { throw Failure("Administrator approval was cancelled.") }
            throw Failure(text.isEmpty ? "Driver operation failed." : String(text.suffix(500)))
        }
        return text
    }

    private static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Generate a bounded file transaction. Tests run it unprivileged in a
    /// temporary directory. Audio service management is separate and live only.
    static func transaction(_ action: Action, source: URL, directory: URL) throws -> String {
        var script = """
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        umask 022
        hal=\(quote(directory.path))
        target="$hal/\(name)"
        fail() { echo "$1" >&2; exit 1; }
        [ ! -L "$hal" ] && [ ! -L "$target" ] || fail 'Unexpected symbolic link.'
        """
        if action == .install {
            script += """

            /bin/mkdir -p "$hal"
            [ ! -e "$target" ] || fail 'Driver already exists. Refresh and choose Repair.'
            """
        } else {
            script += """

            [ -d "$target" ] && [ ! -L "$target/Contents" ] && [ ! -L "$target/Contents/Info.plist" ] || fail 'Driver path changed. Refresh devices.'
            id=$(/usr/bin/plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")
            [ "$id" = "\(identifier)" ] || fail 'This is not the MicRouter driver.'
            """
        }
        script += """

        work=$(/usr/bin/mktemp -d "$hal/.microuter.XXXXXXXX")
        cleanup() {
            if [ -d "$work/previous" ] && [ ! -e "$target" ]; then
                /bin/mv "$work/previous" "$target" || return
            fi
            if [ ! -e "$work/previous" ]; then /bin/rm -rf "$work"; fi
        }
        trap cleanup EXIT
        """
        if action != .uninstall {
            guard case .installed(_, true) = inspect(source) else {
                throw Failure("Bundled driver missing or invalid. Rebuild the packaged app.")
            }
            script += """

            staged="$work/\(name)"
            /bin/mkdir -p "$staged/Contents/MacOS" "$staged/Contents/Resources" "$staged/Contents/_CodeSignature"
            """
            // Pin each file before authorization and copy only these four files.
            // Nothing from the source bundle is executed with elevated privileges.
            for file in files {
                let url = source.appendingPathComponent("Contents").appendingPathComponent(file)
                let hash = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
                let mode = file.hasPrefix("MacOS/") ? "755" : "644"
                script += """

                dest="$staged/Contents/\(file)"
                /usr/bin/install -m \(mode) \(quote(url.path)) "$dest"
                digest=$(/usr/bin/shasum -a 256 < "$dest")
                [ "${digest%% *}" = "\(hash)" ] || fail 'Driver changed during authorization.'
                """
            }
            script += """

            [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$staged/Contents/Info.plist")" = "\(identifier)" ] || fail 'Invalid driver identity.'
            /usr/bin/codesign --verify --strict "$staged"
            """
        }
        if action != .install {
            script += "\n/bin/mv \"$target\" \"$work/previous\""
        }
        if action != .uninstall {
            script += """

            [ ! -e "$target" ] || fail 'Driver path changed. Refresh devices.'
            /bin/mv "$staged" "$target" || fail 'Could not activate driver.'
            """
        }
        script += "\n/bin/rm -rf \"$work/previous\""
        return script
    }

    /// Call on a background queue after the user accepts the audio interruption.
    public static func perform(_ action: Action) throws {
        let files = try transaction(action, source: source, directory: systemHAL)
        let command = files + """

        if ! /usr/bin/killall coreaudiod; then
            echo 'Driver files changed. Restart your Mac to finish.' >&2
            exit 1
        fi
        """
        // Pass data as an argument, never interpolate paths into AppleScript.
        let appleScript = """
        on run argv
            do shell script (item 1 of argv) with administrator privileges
        end run
        """
        try run("/usr/bin/osascript", ["-e", appleScript, command])
    }
}
