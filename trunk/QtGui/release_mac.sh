#!/bin/bash
# Builds, signs, notarises and staples the Mac disk image.
# Usage, from trunk (or branches/wp31s): QtGui/release_mac.sh <volume name> <dmg name>
#   e.g. QtGui/release_mac.sh WP-34s wp-34s-emulator-macosx.dmg
# Needs the universal Qt in ~/Qt (see QMAKE_APPLE_DEVICE_ARCHS) and the "notary" keychain profile.
set -e
VOL="$1"; DMG="$2"
ID="Developer ID Application: Pascal Meheut (KH5YHE4336)"
SIGN="$(cd "$(dirname "$0")" && pwd)/sign_mac_app.sh"
[ -x "$SIGN" ] || SIGN="$(cd "$(dirname "$0")/../../../trunk/QtGui" && pwd)/sign_mac_app.sh"
export PATH="$HOME/Qt/6.9.3/macos/bin:$PATH"
make qt_gui_dist
cd Darwin_qt
xattr -cr apps
for app in apps/*.app; do "$SIGN" "$app"; done
mkdir -p signed
rm -f "signed/$DMG"
hdiutil create -format UDBZ -quiet -volname "$VOL" -srcfolder apps "signed/$DMG"
codesign --force --timestamp -s "$ID" "signed/$DMG"
xcrun notarytool submit "signed/$DMG" --keychain-profile notary --wait
xcrun stapler staple "signed/$DMG"
spctl -a -t open --context context:primary-signature -vv "signed/$DMG"
