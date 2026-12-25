#!/bin/bash
# Run MicRouter's self-contained test runner.
# Hardware tests are enabled by default (they self-skip when permissions or
# devices are missing). Set MICROUTER_RUN_AUDIO_TESTS=0 to run core tests only.
# Extra arguments (for example --filter ShortcutTests) are forwarded.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ "${MICROUTER_RUN_AUDIO_TESTS:-1}" != "0" ]; then
    set -- --audio "$@"
fi

exec swift run MicRouterTests "$@"
