#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p ".build/tests"
run_test() {
    local name="$1"
    shift
    xcrun swiftc -swift-version 6 "$@" "tests/$name.swift" -o ".build/tests/$name"
    ".build/tests/$name"
}
run_test CoreTests "Configuration.swift"
run_test LoginItemTests "LoginItem.swift"
run_test SettingsTests "Configuration.swift" "LoginItem.swift" "Settings.swift"
if [[ "${1:-}" == "--integration" ]]; then
    run_test DispatchTests "Configuration.swift" "HotKeys.swift"
    bash "build.sh"
    python3 "tests/integration.py" ".build/OptHop.app/Contents/MacOS/OptHop" ".build/tests"
fi
