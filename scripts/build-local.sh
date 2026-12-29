#!/bin/bash
# Builds build/KeychronBattery.app with only the Command Line Tools (no Xcode), signed ad hoc for this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/KeychronBattery.app
obj=build/local
rm -rf "$app" "$obj"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$obj"
target="$(uname -m)-apple-macosx15.0"

swiftc -O -wmo -parse-as-library -swift-version 6 -target "$target" -module-name BatteryKit \
  -emit-module -emit-module-path "$obj/BatteryKit.swiftmodule" -emit-library -static -o "$obj/libBatteryKit.a" \
  BatteryKit/Sources/BatteryKit/*.swift
swiftc -O -wmo -parse-as-library -swift-version 5 -target "$target" -module-name KeychronBattery \
  -default-isolation MainActor -enable-upcoming-feature MemberImportVisibility \
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances \
  -I "$obj" -L "$obj" -lBatteryKit -o "$app/Contents/MacOS/KeychronBattery" KeychronBattery/*.swift

iconset="$obj/AppIcon.iconset"
cp -R KeychronBattery/Assets.xcassets/AppIcon.appiconset "$iconset"
rm "$iconset/Contents.json"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp KeychronBattery/Assets.xcassets/MenuBarIcon.imageset/icon.png "$app/Contents/Resources/MenuBarIcon.png"

plist="$app/Contents/Info.plist"
cp KeychronBattery/Info.plist "$plist"
for entry in CFBundleExecutable=KeychronBattery CFBundleIdentifier=dev.rrazvan.KeychronBattery CFBundleName=KeychronBattery \
  CFBundlePackageType=APPL CFBundleIconFile=AppIcon CFBundleShortVersionString=1.2.0-local CFBundleVersion=1 \
  LSMinimumSystemVersion=15.0 NSPrincipalClass=NSApplication; do
  plutil -replace "${entry%%=*}" -string "${entry#*=}" "$plist"
done

entitlements="$obj/app.entitlements"
cp KeychronBattery/KeychronBattery.entitlements "$entitlements"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox bool true' "$entitlements"
codesign --force --options runtime --sign - --entitlements "$entitlements" "$app"
echo "Built $app"
