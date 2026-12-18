#!/bin/bash
# Runs the unit tests. With only the Command Line Tools installed, the Swift Testing
# macro plugin lives in a subfolder SwiftPM doesn't search, so point it there.
set -euo pipefail
cd "$(dirname "$0")/.."
PLUGINS="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
if [ -d "$PLUGINS" ]; then
    swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS"
else
    swift test
fi
