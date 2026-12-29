#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build
stage=$(mktemp -d "$PWD/build/.bundle.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Temple Threads.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/Info.plist "$app/Contents/"
cp assets/Temple.icns serve.py index.html "$app/Contents/Resources/"

xcrun --sdk macosx swiftc -Osize -target "$(uname -m)-apple-macosx15.0" \
    main.swift SideChats.swift MenuWindow.swift Theme.swift CodexAppearance.swift AppearanceView.swift \
    StatusMark.swift UnreadState.swift Monitoring.swift WatchList.swift -o "$app/Contents/MacOS/TempleThreads"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

rm -rf "build/Temple Threads.app"
mv "$app" build/
echo "Built build/Temple Threads.app"
