#!/bin/zsh
set -e
cd "$(dirname "$0")"
swift build -c release
APP=SimHub.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS
cp .build/release/SimHub $APP/Contents/MacOS/SimHub
cat > $APP/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>SimHub</string>
<key>CFBundleIdentifier</key><string>local.simhub</string>
<key>CFBundleExecutable</key><string>SimHub</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
codesign --force --sign "8C38894A42E58DFFDBD08F5DD969245336DFCA48" $APP
echo "OK: $PWD/$APP"
