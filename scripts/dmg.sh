#!/bin/zsh
# build/Housekeeper.app → build/Housekeeper.dmg (compressed, with an Applications link to drag onto).
# Writes only inside build/. Runs scripts/bundle.sh first unless --no-build is given. Release flavour only: the
# release gate (scripts/check-release.sh) checks the app first, so a development build can't be packaged.
# The app is ad-hoc signed; Developer ID signing and notarisation are a later step.
set -euo pipefail
cd "${0:A:h}/.."
[[ ${1:-} == --no-build ]] || ./scripts/bundle.sh

APP=build/Housekeeper.app
STAGE=build/dmg-stage
DMG=build/Housekeeper.dmg
[[ -d $APP ]] || { print -u2 "dmg.sh: $APP is missing; run scripts/bundle.sh"; exit 1; }
./scripts/check-release.sh "$APP"
codesign --verify --deep --strict "$APP"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")

rm -rf "$STAGE" "$DMG"   # previous build output only
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Housekeeper.app"   # keeps the signature and extended attributes
ln -s /Applications "$STAGE/Applications"
codesign --verify --deep --strict "$STAGE/Housekeeper.app"

hdiutil create -volname "Housekeeper $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
  -quiet "$DMG"
rm -rf "$STAGE"
hdiutil verify -quiet "$DMG"

# Check the copy inside the image too: mounted read-only, hidden from Finder, under build/.
MOUNT=build/dmg-verify
mkdir -p "$MOUNT"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" -quiet "$DMG"
trap 'hdiutil detach "$MOUNT" -quiet || true; rmdir "$MOUNT" 2>/dev/null || true' EXIT
image_app="$MOUNT/Housekeeper.app"
codesign --verify --deep --strict "$image_app"
# Validate the shipped app even when --no-build packages an existing bundle.
for required in Housekeeper HousekeepingHelper; do
  for arch in arm64 x86_64; do
    lipo "$image_app/Contents/MacOS/$required" -verify_arch "$arch"
  done
done
for binary in "$image_app"/**/*(.DN); do
  if [[ $(file -b "$binary") == *Mach-O* ]]; then
    for arch in arm64 x86_64; do
      lipo "$binary" -verify_arch "$arch" || {
        print -u2 "DMG contains a single-architecture binary: ${binary#$image_app/}"
        exit 1
      }
    done
  fi
done
echo "Built $DMG ($VERSION, build $BUILD), $(du -h "$DMG" | cut -f1): checksum and signature verified"

# Keep this build output out of LaunchServices (see scripts/lib/release-app.zsh).
source scripts/lib/release-app.zsh
release_app_unregister
