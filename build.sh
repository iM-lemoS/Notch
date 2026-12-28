#!/bin/bash
# Builds Notch.app into build/.
#   ./build.sh             build
#   ./build.sh --install   build and copy to /Applications
#   ./build.sh --zip       build and pack build/Notch.zip for a release
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Notch.app
MIN=14.0
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj Resources/AppIcon.icns "$APP/Contents/Resources/"

# Universal app: Apple Silicon and Intel, compiled side by side.
pids=()
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macosx$MIN" Sources/*.swift -o "build/Notch-$arch" & pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create build/Notch-arm64 build/Notch-x86_64 -output "$APP/Contents/MacOS/Notch"
rm build/Notch-arm64 build/Notch-x86_64

# The system perl that loads the helper is arm64e on Apple Silicon and x86_64 on Intel.
clang -O2 -Wall -fobjc-arc -dynamiclib -framework Foundation -mmacosx-version-min=$MIN \
  -arch arm64 -arch arm64e -arch x86_64 Helper/NotchHelper.m -o "$APP/Contents/Resources/NotchHelper.dylib"

# Ad-hoc signature: no Apple developer account needed.
codesign --force --sign - "$APP/Contents/Resources/NotchHelper.dylib"
codesign --force --sign - "$APP"
echo "Built $APP"

case "${1:-}" in
  --install)
    rm -rf /Applications/Notch.app
    ditto "$APP" /Applications/Notch.app
    echo "Installed /Applications/Notch.app" ;;
  --zip)
    rm -f build/Notch.zip
    ditto -c -k --keepParent "$APP" build/Notch.zip
    echo "Packed build/Notch.zip" ;;
esac
