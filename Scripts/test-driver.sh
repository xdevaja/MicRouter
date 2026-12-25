#!/bin/bash
# Offline only. No audio devices, Core Audio restart or installation required.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/driver
clang -std=c11 -Wall -Wextra -Werror -O2 -DMR_TEST -IDriver \
    Driver/MicRouterAudioCore.c Tests/DriverTests/audio_core_tests.c \
    -o .build/driver/audio_core_tests
.build/driver/audio_core_tests

clang -std=c11 -Wall -Wextra -Werror -O2 -DMR_TEST -IDriver \
    Driver/MicRouterAudioCore.c Tests/DriverTests/driver_tests.c \
    -framework CoreAudio -framework CoreFoundation -o .build/driver/driver_tests
.build/driver/driver_tests

./Scripts/build-driver.sh
clang -std=c11 -Wall -Wextra -Werror -O2 Tests/DriverTests/bundle_tests.c \
    -framework CoreAudio -framework CoreFoundation -o .build/driver/bundle_tests
.build/driver/bundle_tests "$PWD/build/MicRouterAudio.driver"
