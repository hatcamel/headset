#!/bin/bash
# Usage: ./build.sh [test|install]
# Builds HeadsetBattery.app. Needs only the Xcode Command Line Tools.
# The output is outside this folder: iCloud adds metadata to bundles in Documents, and that breaks signing.
set -euo pipefail
cd "$(dirname "$0")"

OUT="$HOME/Library/Caches/HeadsetBattery-build"
APP=$OUT/HeadsetBattery.app
WIDGET=$APP/Contents/PlugIns/HeadsetWidget.appex
FLAGS=(-O -target "$(uname -m)-apple-macosx14.0" -sdk "$(xcrun --show-sdk-path)")

mkdir -p "$OUT"
if [[ "${1:-}" == test ]]; then
    swiftc "${FLAGS[@]}" Tests/main.swift Shared/*.swift \
        App/HeadsetReader.swift App/ChargeTracker.swift App/BatteryHistory.swift -o "$OUT/tests"
    exec "$OUT/tests"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/"{MacOS,Resources} "$WIDGET/Contents/MacOS"

swiftc "${FLAGS[@]}" -parse-as-library -module-name HeadsetBattery \
    App/*.swift Shared/*.swift -o "$APP/Contents/MacOS/HeadsetBattery" &
APP_PID=$!
swiftc "${FLAGS[@]}" -parse-as-library -module-name HeadsetWidget -application-extension \
    -Xlinker -e -Xlinker _NSExtensionMain \
    Widget/*.swift Shared/*.swift -o "$WIDGET/Contents/MacOS/HeadsetWidget" &
WIDGET_PID=$!
wait "$APP_PID"
wait "$WIDGET_PID"

cp Resources/App-Info.plist "$APP/Contents/Info.plist"
cp Resources/Widget-Info.plist "$WIDGET/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

codesign --force --sign - --entitlements Resources/Widget.entitlements "$WIDGET"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == install ]]; then
    pkill -x HeadsetBattery || true
    while pgrep -x HeadsetBattery >/dev/null; do sleep 0.2; done
    rm -rf /Applications/HeadsetBattery.app
    ditto "$APP" /Applications/HeadsetBattery.app
    pkill -x HeadsetWidget || true # macOS then loads the new widget.
    open /Applications/HeadsetBattery.app
    echo "Installed and started /Applications/HeadsetBattery.app"
fi
