#!/bin/sh
# Builds dist/mE - Disk Guard.app from the Swift package.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --arch arm64 --arch x86_64 --product DiskGuardMac
bin="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
app="dist/mE - Disk Guard.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/DiskGuardMac" "$app/Contents/MacOS/DiskGuardMac"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>DiskGuardMac</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.ekancepts.diskguard.mac</string>
    <key>CFBundleName</key><string>mE - Disk Guard</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
# App icon from the logo PNG.
set_dir="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$set_dir" "$app/Contents/Resources"
for s in 16 32 128 256 512; do
    sips -z $s $s Resources/icon-1024.png --out "$set_dir/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) Resources/icon-1024.png --out "$set_dir/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set_dir" -o "$app/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$app"
echo "Built $app"
