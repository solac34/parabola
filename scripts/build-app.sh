#!/bin/sh
# Builds build/Parabola.app from the ParabolaApp target.
#
#   scripts/build-app.sh
#   open build/Parabola.app
#
# The bundle records where this repo is, so the app finds its tasks wherever it is launched from.
set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

swift build -c release --product ParabolaApp
swift build -c release --product parabola
bins="$(swift build -c release --show-bin-path)"
bin="$bins/ParabolaApp"

app="$root/build/Parabola.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Parabola"
# The CLI travels inside the app, so the hourly job has a fixed path to run. It sits in
# its own folder: on a case-insensitive disk "parabola" next to "Parabola" is the same file.
mkdir -p "$app/Contents/Resources/bin"
cp "$bins/parabola" "$app/Contents/Resources/bin/parabola"
# The icon comes from design/brand. Rebuild it there with design/brand/build-icns.sh.
cp "$root/design/brand/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Parabola</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.ata.parabola</string>
    <key>CFBundleName</key><string>Parabola</string>
    <key>CFBundleDisplayName</key><string>Parabola</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>ParabolaRoot</key><string>$root</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$app" >/dev/null
echo "$app"
