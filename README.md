<p align="center">
  <img src="docs/images/MicRouter.png" width="128" height="128" alt="MicRouter app icon">
</p>

<h1 align="center">MicRouter</h1>

<p align="center">Use keyboard shortcuts to route one microphone to different apps on your Mac.</p>

<p align="center">
  <strong><a href="https://github.com/xdevaja/MicRouter/releases/download/v1.6.0/MicRouter-1.6.0-arm64.zip">Download MicRouter 1.6.0 for Apple silicon</a></strong> · macOS 15 or later
</p>

## Install and open

Unzip the download, move **MicRouter.app** to **Applications**, then double-click it. Look for the split microphone symbol in the menu bar.

This release is ad-hoc signed and has not been notarized by Apple. If macOS blocks the first launch because it cannot verify the developer, proceed only if you trust the source and are sure the download is intact. After trying to open the app, go to **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** for MicRouter. Authenticate if prompted, then confirm **Open**. Never override a warning that the app is damaged or contains malware. See [Apple’s guidance on safely opening apps](https://support.apple.com/en-us/102445).

## Set up your microphones

1. Click the menu bar symbol and open **Settings → Setup**. Grant **Microphone** and **Input Monitoring** access.
2. Under **MicRouter Audio**, install the bundled driver if needed. Installation requires administrator approval and briefly interrupts audio in all apps.
3. In **Settings → General**, choose your physical microphone. In each voice app, select its virtual microphone as the input.

| Default group | Input to select in the app | Hold to talk |
| --- | --- | --- |
| Roblox | MicRouter 1 | Left Option |
| Discord | MicRouter 2 | Right Option |

With these defaults, releasing both keys or holding both together silences both routes.

Existing setups keep their assignments. Choose **Use MicRouter Inputs…** to switch both built-in groups together. **Restore Previous Inputs…** reverses that switch. See the [setup guide](docs/SETUP.md) for migration and troubleshooting.

## Routing controls

For optional **Push to Mute**, choose it in **Settings → General**. After confirming **Go Live**, all enabled groups hear you whenever no shortcut is held. Hold a shortcut to mute its group. **Mute All** stops transmission to every group. Push to Mute starts muted on each launch.

In **Settings → Groups**, each shortcut controls one virtual microphone. Click a group and use **Choose Apps…** to save a local checklist. To share a group, select that microphone in each app. Any app listening to it receives the same audio.

Remove or disable every group to stop capture and shortcut monitoring. The empty list persists until you add a group or choose **Restore Default Groups**.

## Build and run

Install Xcode or Command Line Tools with Swift 5.10 or newer. From this directory run

```sh
./Scripts/build-app.sh
open build/MicRouter.app
```

## Menu bar and packaging

MicRouter 1.6.0 uses a white split symbol on graphite. In the menu bar, the
left branch fills for MicRouter 1 and the right for MicRouter 2. Use **Settings → General → Preferences**
to switch between the fixed-width symbol and optional group icons. The bundled
MicRouterAudio driver remains at 1.0.0. No driver upgrade is needed for this app update.

From a Git checkout, run `./Scripts/package-local.sh` to produce an architecture-specific ZIP and
SHA-256 checksum under `build/releases/`. It uses the tracked source files in
the current working tree and verifies the extracted ad-hoc signed app. It
leaves `build/MicRouter.app` untouched. Quit the running copy before opening
the extracted app. These local builds are not notarized.

## Development

See [test procedures](docs/TESTING.md) and [legacy device compatibility](docs/LEGACY-DEVICES.md).

```sh
swift build
MICROUTER_RUN_AUDIO_TESTS=0 ./Scripts/test.sh
./Scripts/test-driver.sh
./Scripts/build-app.sh
./Scripts/test-installer.sh
```

These commands build the Swift package and run the Swift, native audio core and HAL plug-in tests without accessing audio hardware. The default test script also runs hardware tests and may post keyboard events.

- [MicRouter](Sources/MicRouter) contains the menu bar app, settings and device management.
- [MicRouterCore](Sources/MicRouterCore) handles shortcut resolution, capture, buffering and independent audio outputs.
- [Tests](Tests/MicRouterTests) covers the Swift core and optional hardware checks.

The [native driver](Driver) builds locally with `./Scripts/build-driver.sh`. The offline driver suite builds and loads `build/MicRouterAudio.driver` in a test process. It does not install the driver. Both installed native microphones have been tested with synthetic audio. See [live checks](docs/LIVE-VERIFICATION.md) for measured results and remaining real-app tests.

## License

MicRouter is available under the [MIT License](LICENSE).

## Acknowledgments

The audio driver draws on Oscar Zhou’s MIT-licensed [CamMicLink Microphone Driver](https://github.com/oscarzhoud/cammiclink-microphone-driver). See the [third-party notice](Driver/NOTICE.md).
