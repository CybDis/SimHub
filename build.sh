#!/bin/zsh
# Baut SimHub.app (Release).
# Signatur: SIMHUB_SIGN_ID (Umgebung oder lokale, nicht eingecheckte Datei build.local),
# sonst ad-hoc ("-").
set -e
cd "$(dirname "$0")"
[[ -f build.local ]] && source ./build.local
SIGN_ID="${SIMHUB_SIGN_ID:--}"
VERSION="1.0"

swift build -c release
APP=SimHub.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS
cp .build/release/SimHub $APP/Contents/MacOS/SimHub
cat > $APP/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>SimHub</string>
<key>CFBundleDisplayName</key><string>SimHub</string>
<key>CFBundleIdentifier</key><string>local.simhub</string>
<key>CFBundleExecutable</key><string>SimHub</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
codesign --force --sign "$SIGN_ID" $APP
echo "OK: $PWD/$APP"
