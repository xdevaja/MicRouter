// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MicRouter",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "MicRouterCore", targets: ["MicRouterCore"]),
        .executable(name: "MicRouter", targets: ["MicRouter"])
    ],
    targets: [
        .target(
            name: "MicRouterCore",
            path: "Sources/MicRouterCore"
        ),
        .executableTarget(
            name: "MicRouter",
            dependencies: ["MicRouterCore"],
            path: "Sources/MicRouter",
            resources: [
                .copy("Resources/SETUP.md")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        // Command Line Tools on this machine does not ship XCTest, so the
        // test suite is a self-contained executable rather than an XCTest
        // bundle. Run it with `swift run MicRouterTests` or use Scripts/test.sh.
        .executableTarget(
            name: "MicRouterTests",
            dependencies: ["MicRouterCore"],
            path: "Tests/MicRouterTests"
        )
    ]
)
