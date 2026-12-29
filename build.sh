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

# No Apple developer account needed. With Notch's own key, which is not in the repository, macOS sees every
# version as the same app and keeps its permissions. Without it, the signature is new in each build.
KEYS="$HOME/Library/Application Support/Notch Signing"
if [ -f "$KEYS/notch.keychain-db" ]; then
  security unlock-keychain -p "$(cat "$KEYS/password")" "$KEYS/notch.keychain-db"
  ID=$(openssl x509 -in "$KEYS/Notch Signing.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)
  SIGN=(--sign "$ID" --keychain "$KEYS/notch.keychain-db")
  SIGNED="with Notch's own key"
else
  SIGN=(--sign -)
  SIGNED="without a key: macOS will ask for the permissions again"
fi
codesign --force "${SIGN[@]}" "$APP/Contents/Resources/NotchHelper.dylib"
codesign --force "${SIGN[@]}" "$APP"
[ ! -f "$KEYS/notch.keychain-db" ] || security lock-keychain "$KEYS/notch.keychain-db"
echo "Built $APP, signed $SIGNED"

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
