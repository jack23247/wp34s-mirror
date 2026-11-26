#!/bin/bash
# Usage: sign_app.sh <App.app>  — signs every nested binary, then the bundle, hardened runtime
set -e
ID="Developer ID Application: Pascal Meheut (KH5YHE4336)"
APP="$1"
# nested code: dylibs and plugins first, then frameworks, then the app
find "$APP/Contents" -type f \( -name "*.dylib" -o -name "*.so" \) -print0 | xargs -0 -n1 codesign --force --timestamp --options runtime -s "$ID"
for fw in "$APP"/Contents/Frameworks/*.framework; do
  [ -d "$fw" ] && codesign --force --timestamp --options runtime -s "$ID" "$fw"
done
codesign --force --timestamp --options runtime -s "$ID" "$APP"
codesign --verify --deep --strict --verbose=1 "$APP"
