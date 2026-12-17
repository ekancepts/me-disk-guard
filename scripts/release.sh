#!/bin/sh
# Makes dist/mE-Disk-Guard.zip, signed and notarized so it opens on other people's Macs without a warning.
# One-time setup:
#   1. Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application
#   2. xcrun notarytool store-credentials diskguard     (asks for your Apple ID, team and app-specific password)
set -eu
cd "$(dirname "$0")/.."

identity="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"
[ -n "$identity" ] || { echo "No Developer ID Application certificate found. See the top of this script." >&2; exit 1; }

./scripts/bundle.sh
app="dist/mE - Disk Guard.app"
zip="dist/mE-Disk-Guard.zip"
codesign --force --options runtime --timestamp --sign "$identity" "$app"
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
xcrun notarytool submit "$zip" --keychain-profile diskguard --wait
xcrun stapler staple "$app"
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
spctl --assess --type execute --verbose "$app"
echo "Ready: $zip"
