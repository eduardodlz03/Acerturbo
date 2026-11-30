#!/bin/bash
# Compila o AcerModes.app (barra de menus). Precisa do Xcode ou das Command Line Tools.
set -e
cd "$(dirname "$0")"
APP=build/AcerModes.app
rm -rf build && mkdir -p "$APP/Contents/MacOS"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>AcerModes</string>
	<key>CFBundleIdentifier</key>
	<string>com.eduardo.AcerModes</string>
	<key>CFBundleName</key>
	<string>AcerModes</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.6.0</string>
	<key>CFBundleVersion</key>
	<string>1.6.0</string>
	<key>LSMinimumSystemVersion</key>
	<string>13.0</string>
	<key>LSUIElement</key>
	<true/>
</dict>
</plist>
PLIST

xcrun swiftc -O -target x86_64-apple-macos13.0 \
  -framework AppKit -framework IOKit -framework ServiceManagement \
  main.swift Saver.swift BrightnessHUD.swift -o "$APP/Contents/MacOS/AcerModes"

codesign --force --sign - "$APP"

echo ""
echo "Pronto: $(pwd)/$APP"
