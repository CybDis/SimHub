#!/bin/zsh
# Builds SimHub.app (release).
# Signing: SIMHUB_SIGN_ID (environment or local, untracked file build.local),
# otherwise ad-hoc ("-").
set -e
cd "$(dirname "$0")"
[[ -f build.local ]] && source ./build.local
SIGN_ID="${SIMHUB_SIGN_ID:--}"
VERSION="1.0.1"

swift build -c release
APP=SimHub.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp .build/release/SimHub $APP/Contents/MacOS/SimHub
# Localizations: Sources/SimHub/Resources/<lang>.lproj -> Contents/Resources (English = source keys)
for d in Sources/SimHub/Resources/*.lproj; do
  plutil -lint "$d"/*.strings >/dev/null
  cp -R "$d" $APP/Contents/Resources/
done
# App icon; regenerate with scripts/make-icon.swift + iconutil
cp Sources/SimHub/Resources/AppIcon.icns $APP/Contents/Resources/
cat > $APP/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
<key>CFBundleName</key><string>SimHub</string>
<key>CFBundleDisplayName</key><string>SimHub</string>
<key>CFBundleIdentifier</key><string>local.simhub</string>
<key>CFBundleExecutable</key><string>SimHub</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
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
