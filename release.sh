#!/bin/bash
# Tests and builds the app, packs it, and publishes it on GitHub.
# Usage: ./release.sh 1.0.0          publishes v1.0.0 from the main branch
#        ./release.sh 1.0.0 --pack   only makes the files in the "build" folder
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "$1" >&2; exit 1; }

version=${1:-}
mode=${2:-}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Usage: ./release.sh 1.0.0 [--pack]"
[[ -z $mode || $mode == --pack ]] || fail "Unknown option: $mode"
tag="v$version"

if [ -z "$mode" ]; then
  # Do all checks before the long build.
  gh auth status >/dev/null 2>&1 || fail "Sign in first: gh auth login"
  [ -z "$(git status --porcelain)" ] || fail "Commit your changes first."
  [ "$(git branch --show-current)" = main ] || fail "Go to the main branch first."
  git fetch -q --tags origin main
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "main is not the same as on GitHub. Push or pull first."
  ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null || fail "$tag is already there."
fi

./test.sh
VERSION=$version ./build-app.sh
codesign --verify --strict build/LiveScribe.app

dmg=build/LiveScribe.dmg
zip=build/LiveScribe.zip
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
ditto build/LiveScribe.app "$folder/LiveScribe.app"
# The user drags the app to this link.
ln -s /Applications "$folder/Applications"
rm -f "$dmg" "$zip"
hdiutil create -quiet -volname LiveScribe -srcfolder "$folder" -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"
ditto -c -k --keepParent build/LiveScribe.app "$zip"
ls -lh "$dmg" "$zip"
[ -z "$mode" ] || exit 0

notes="**Install:** download \`LiveScribe.dmg\`, open it, and drag **LiveScribe** to Applications.

Apple did not check this app, so macOS blocks the first start. Open **System Settings > Privacy & Security**, and click **Open Anyway**.

Needs macOS 14.4 or later and a Mac with an Apple chip."
# GitHub makes the tag. If an upload fails, nothing is public.
gh release create "$tag" "$dmg" "$zip" --target "$(git rev-parse HEAD)" --title "$tag" --notes "$notes" --generate-notes
git fetch -q --tags origin
