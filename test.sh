#!/bin/bash
# Runs the tests. The Command Line Tools need the path of the Testing framework. Xcode finds it itself.
set -euo pipefail
cd "$(dirname "$0")"

flags=()
tools=$(xcode-select -p)
if [ -d "$tools/Library/Developer/Frameworks/Testing.framework" ]; then
  frameworks="$tools/Library/Developer/Frameworks"
  flags=(-Xswiftc -F -Xswiftc "$frameworks"
    -Xlinker -F -Xlinker "$frameworks"
    -Xlinker -rpath -Xlinker "$frameworks"
    -Xlinker -rpath -Xlinker "$tools/Library/Developer/usr/lib")
fi
# A different folder, so that the tests do not wait for another build.
swift test --scratch-path .build/tests ${flags[@]+"${flags[@]}"} "$@"
