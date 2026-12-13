#!/bin/zsh
# Builds build/Ivennbee.app. Usage: ./build.sh  (add --install to copy it to /Applications)
set -e
HERE="${0:A:h}"
OUT="$HERE/build/Ivennbee.app"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

# minimal transparent chat page
cp "$HERE/Resources/chat.html" "$OUT/Contents/Resources/chat.html"
[ -f "$HERE/Resources/AppIcon.icns" ] && cp "$HERE/Resources/AppIcon.icns" "$OUT/Contents/Resources/AppIcon.icns"

cat > "$OUT/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Ivennbee</string>
  <key>CFBundleDisplayName</key><string>Ivennbee</string>
  <key>CFBundleIdentifier</key><string>local.ivennbee.buddy</string>
  <key>CFBundleExecutable</key><string>Ivennbee</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Ivennbee listens when you tap the mic so you can talk instead of typing.</string>
  <key>NSAppleEventsUsageDescription</key><string>Ivennbee reads and controls your browser tab when you ask it to do a task.</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
EOF

swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos13.0" "$HERE"/Sources/*.swift -o "$OUT/Contents/MacOS/Ivennbee"
codesign --force -s - "$OUT" >/dev/null 2>&1 || true
echo "Built: $OUT"

if [[ "$1" == "--install" ]]; then
  pkill -f "/Applications/Ivennbee.app/Contents/MacOS" 2>/dev/null || true
  rm -rf /Applications/Ivennbee.app && ditto "$OUT" /Applications/Ivennbee.app
  codesign --force -s - /Applications/Ivennbee.app >/dev/null 2>&1 || true
  open /Applications/Ivennbee.app
  echo "Installed to /Applications/Ivennbee.app"
fi
