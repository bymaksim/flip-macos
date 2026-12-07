#!/bin/sh
set -eu
cd "$(dirname "$0")"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/FLIP.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build
cp Info.plist "$app/Contents/Info.plist"
xcrun swift Tools/AppIcon.swift "$stage/FLIP.iconset"
/usr/bin/iconutil -c icns "$stage/FLIP.iconset" -o "$app/Contents/Resources/FLIP.icns"
xcrun swiftc -target arm64-apple-macos15.0 -O -framework ImageIO \
    Sources/*.swift -o "$app/Contents/MacOS/FLIP"
codesign --force --sign - "$app"

# Sign before the workspace's file provider can attach Finder metadata.
if [ -d build/FLIP.app ]; then
    mv build/FLIP.app "$stage/previous.app"
fi
if ! mv "$app" build/FLIP.app; then
    if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" build/FLIP.app; fi
    exit 1
fi

# A synced destination can attach FinderInfo again during the move.
for attempt in 1 2 3; do
    xattr -d com.apple.FinderInfo build/FLIP.app 2>/dev/null || true
    if codesign --verify --strict build/FLIP.app; then exit 0; fi
done
exit 1
