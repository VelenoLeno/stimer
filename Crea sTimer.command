#!/bin/bash
# Compila sTimer.swift, crea ~/Applications/sTimer.app con l'icona e la apre.
set -e
cd "$(dirname "$0")"

APP="$HOME/Applications/sTimer.app"
pkill -x sTimer 2>/dev/null || true
pkill -x Timer 2>/dev/null || true
rm -rf "$APP" "$HOME/Applications/Timer.app"   # anche la vecchia versione
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compilo sTimer…"
swiftc -O -swift-version 5 -parse-as-library sTimer.swift -o "$APP/Contents/MacOS/sTimer"

iconutil -c icns AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>sTimer</string>
    <key>CFBundleDisplayName</key><string>sTimer</string>
    <key>CFBundleIdentifier</key><string>com.simonedilisio.stimer</string>
    <key>CFBundleExecutable</key><string>sTimer</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
touch "$APP"
echo "Fatto: $APP"
open "$APP"
