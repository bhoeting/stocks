#!/bin/bash
# Redraws assets/icon.icns.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh
set=build/icon.iconset; mkdir -p "$set"
xcrun swiftc -module-cache-path build/modules scripts/icon.swift -o build/icon
build/icon "$set"
iconutil -c icns "$set" -o assets/icon.icns
