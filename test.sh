#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
mkdir -p build
for test in Tests/*.swift; do
    binary="build/$(basename "$test" .swift)"
    xcrun swiftc -target "$(uname -m)-apple-macosx13.0" Sources/{System,Backups,Docker,ProjectCaches,Worktrees,ReviewSelection,Cleanup}.swift "$test" -o "$binary"
    "$binary"
done
