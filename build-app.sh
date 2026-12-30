#!/bin/bash
# Builds LiveScribe.app in the "build" folder.
set -euo pipefail
cd "$(dirname "$0")"

[ -f vendor/libtinyasr.a ] || { echo "Run ./setup.sh first." >&2; exit 1; }
swift build -c release --product LiveScribeApp

app=build/LiveScribe.app
# Do not write into the files of an app that runs.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/LiveScribeApp "$app/Contents/MacOS/LiveScribe"
cp Info.plist "$app/Contents/"
cp models.txt AppIcon.icns vendor/LICENSE.tinyasr "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Done: $PWD/$app"
