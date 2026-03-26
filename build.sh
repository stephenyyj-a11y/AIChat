#!/bin/bash
set -e

APP_NAME="AIChat"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
MACOS_DIR="${APP_BUNDLE}/Contents/MacOS"
SWIFT_FILE="${SCRIPT_DIR}/${APP_NAME}.swift"

echo "Building ${APP_NAME}..."

# Clean previous build
rm -rf "${APP_BUNDLE}"

# Create .app bundle structure
mkdir -p "${MACOS_DIR}"

# Compile
swiftc \
    -parse-as-library \
    -swift-version 5 \
    -framework SwiftUI \
    -framework AppKit \
    -o "${MACOS_DIR}/${APP_NAME}" \
    "${SWIFT_FILE}"

# Create Info.plist
cat > "${APP_BUNDLE}/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>AIChat</string>
    <key>CFBundleIdentifier</key>
    <string>com.poc.aichat</string>
    <key>CFBundleName</key>
    <string>AI Chat</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

# Clear Gatekeeper quarantine
xattr -cr "${APP_BUNDLE}" 2>/dev/null || true

echo "Build successful: ${APP_BUNDLE}"
echo "Run: open \"${APP_BUNDLE}\""
