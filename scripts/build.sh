#!/bin/bash
# Builds MotionWall.app (Apple silicon + Intel) and packages it as a DMG and a ZIP in dist/.
# Needs only Apple's Command Line Tools (xcode-select --install), not the full Xcode.
#
#   scripts/build.sh            # version from the VERSION file
#   VERSION=1.2.0 scripts/build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-$(cat "$ROOT/VERSION")}"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP="$BUILD/MotionWall.app"
MIN_MACOS=14.0

rm -rf "$BUILD" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$DIST"

echo "Compiling MotionWall $VERSION…"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos$MIN_MACOS" "$ROOT"/Sources/*.swift -o "$BUILD/MotionWall-$arch"
done
lipo -create "$BUILD/MotionWall-arm64" "$BUILD/MotionWall-x86_64" -output "$APP/Contents/MacOS/MotionWall"

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" \
  "$ROOT/Resources/Info.plist" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "Drawing the icon…"
ICONSET="$BUILD/AppIcon.iconset"; mkdir -p "$ICONSET"
swiftc -O "$ROOT/scripts/icon/main.swift" "$ROOT/Sources/Mark.swift" -o "$BUILD/make-icon"
"$BUILD/make-icon" "$BUILD/icon-1024.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$BUILD/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$BUILD/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature: required to run on Apple silicon. Not notarized (that needs a paid Apple
# Developer ID), so people approve it once in System Settings; see the README.
# Hardened runtime: macOS refuses to load code into MotionWall that isn't signed with it and
# ignores DYLD_* environment variables. MotionWall needs none of its exceptions.
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --strict "$APP"

echo "Packaging…"
rm -f "$DIST/MotionWall.dmg" "$DIST/MotionWall.zip"
STAGE="$BUILD/dmg"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "MotionWall" -srcfolder "$STAGE" -ov -format UDZO "$DIST/MotionWall.dmg"
ditto -c -k --keepParent "$APP" "$DIST/MotionWall.zip"
cp "$BUILD/icon-1024.png" "$DIST/icon-1024.png"

echo "Done:"
ls -lh "$DIST"
