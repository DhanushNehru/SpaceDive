#!/bin/sh
# Builds SpaceDive.app. Needs only the Xcode Command Line Tools: xcode-select --install
set -e
cd "$(dirname "$0")"
APP=build/SpaceDive.app
mkdir -p "$APP/Contents/MacOS"
swiftc -O ${DEV:+-D DEV} -swift-version 5 -target "$(uname -m)-apple-macos14.0" src/*.swift -o "$APP/Contents/MacOS/SpaceDive"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>org.spacedive.app</string>
  <key>CFBundleName</key><string>SpaceDive</string>
  <key>CFBundleExecutable</key><string>SpaceDive</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>SpaceDive listens when you press the microphone button, so you can speak a task.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>SpaceDive turns what you say into text on this Mac. Audio is never sent or saved.</string>
</dict></plist>
P
# Ad-hoc by default. Set SIGN_ID to a certificate name so macOS keeps the Accessibility permission between builds.
# The hardened runtime stops other programs from loading code into SpaceDive to borrow its permissions.
cat > build/entitlements.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
P
codesign --force --options runtime --entitlements build/entitlements.plist --sign "${SIGN_ID:--}" "$APP"
# macOS ties the permission to the exact build, so clear the stale entry and let the app ask again.
[ -n "$SIGN_ID" ] || tccutil reset Accessibility org.spacedive.app >/dev/null 2>&1 || true
echo "Built $APP"
