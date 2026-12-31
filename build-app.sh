#!/bin/bash
# Builds LiveScribe.app in the "build" folder. VERSION=1.2.3 sets the version.
set -euo pipefail
cd "$(dirname "$0")"

[ -f vendor/libtinyasr.a ] || { echo "Run ./setup.sh first." >&2; exit 1; }
swift build -c release --product LiveScribeApp

app=build/LiveScribe.app
# Do not write into the files of an app that runs.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/LiveScribeApp "$app/Contents/MacOS/LiveScribe"
# The debug symbols contain the folder names of this Mac.
strip -S -x "$app/Contents/MacOS/LiveScribe"
cp Info.plist "$app/Contents/"
if [ -n "${VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$VERSION" "$app/Contents/Info.plist"
fi
cp models.txt AppIcon.icns vendor/LICENSE.tinyasr "$app/Contents/Resources/"

# With a fixed certificate, macOS keeps the sound permission after a new build.
identity=$(security find-identity -p codesigning | awk '/"LiveScribe Local"/ && !id { id = $2 } END { print id }')
if [ -z "$identity" ]; then
  codesign --force --sign - "$app"
  echo "No certificate: macOS will ask for the permission again. To prevent this, run ./make-certificate.sh."
elif ! codesign --force --sign "$identity" "$app"; then
  codesign --force --sign - "$app"
  echo "Cannot use the certificate, so macOS will ask for the permission again." >&2
fi
echo "Done: $PWD/$app"
