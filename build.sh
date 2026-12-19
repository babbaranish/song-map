#!/bin/sh
# Builds Song Map.app into dist/. No Xcode needed.
set -e
cd "$(dirname "$0")"
. ./sdk.sh
VERSION=$(cat VERSION)
swift build -c release --product SongMap
A="dist/Song Map.app/Contents"
rm -rf "dist/Song Map.app"; mkdir -p "$A/MacOS" "$A/Resources"
cp .build/release/SongMap "$A/MacOS/SongMap"
[ -f icon.icns ] && cp icon.icns "$A/Resources/icon.icns"
cat > "$A/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SongMap</string>
<key>CFBundleIdentifier</key><string>local.songmap</string>
<key>CFBundleName</key><string>Song Map</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "dist/Song Map.app"
