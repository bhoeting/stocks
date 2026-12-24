#!/bin/bash
# Builds and runs the tests. They use no network and no Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh
fw=$DEVELOPER_DIR/Library/Developer/Frameworks
mkdir -p build
compile StocksTests build/tests -Onone -F "$fw" -Xlinker -rpath -Xlinker "$fw" -Xlinker -rpath -Xlinker "$DEVELOPER_DIR/Library/Developer/usr/lib" \
  -plugin-path "$DEVELOPER_DIR/usr/lib/swift/host/plugins/testing" Sources/Core/*.swift Tests/*.swift
build/tests
