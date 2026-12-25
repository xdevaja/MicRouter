#!/bin/bash
# Local files only. Use the packaged artifact to exercise the same transactions as Settings.
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/verify-app.sh
swiftc Sources/MicRouterCore/NativeDriver.swift Tests/DriverTests/InstallerTests.swift \
    -o .build/driver/installer_tests
.build/driver/installer_tests "$PWD/build/MicRouter.app/Contents/Resources/MicRouterAudio.driver"
