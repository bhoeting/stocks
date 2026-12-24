#!/bin/bash
# Builds Stocks.app. `scripts/app.sh` makes a quick build in build/, `--release` an optimized one in dist/.
# It is signed for this Mac only, unless SIGN_IDENTITY names a certificate.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh
if [ "${1:-}" = --release ]; then
  app=dist/Stocks.app; mkdir -p build dist
  binary=build/Stocks-release
  xcrun swiftc "${flags[@]}" -O -whole-module-optimization -module-name Stocks Sources/Core/*.swift Sources/App/*.swift -o "$binary"
else
  app=build/Stocks.app; mkdir -p build
  binary=build/Stocks-debug
  compile Stocks "$binary" -Onone Sources/Core/*.swift Sources/App/*.swift
fi
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Stocks"
cp assets/icon.icns "$app/Contents/Resources/icon.icns"
cp assets/Info.plist "$app/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
echo "$app"
