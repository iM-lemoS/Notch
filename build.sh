#!/bin/bash
# Compila o Toca.app para build/. Com --install, copia-o também para /Applications.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Toca.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 Sources/*.swift -o "$APP/Contents/MacOS/Toca"
# O perl do sistema é arm64e, por isso o helper leva as duas arquiteturas.
clang -O2 -Wall -fobjc-arc -dynamiclib -framework Foundation -mmacosx-version-min=14.0 \
  -arch arm64 -arch arm64e Helper/TocaHelper.m -o "$APP/Contents/Resources/TocaHelper.dylib"
codesign --force --sign - "$APP/Contents/Resources/TocaHelper.dylib"
codesign --force --sign - "$APP"
echo "Criado: $APP"
if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/Toca.app
  ditto "$APP" /Applications/Toca.app
  echo "Instalado: /Applications/Toca.app"
fi
