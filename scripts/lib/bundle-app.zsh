# Sourced by scripts/bundle.sh and scripts/bundle-dev.sh (from the repository root): builds and assembles one flavour
# of the app. The two flavours are separate apps to macOS (own bundle ID, preferences, privacy permissions, helper):
#   release  build/Housekeeper.app              app.housekeeping.mac       swift build -c release
#   dev      build/dev/Housekeeper Dev.app      app.housekeeping.mac.dev   the same, plus -Xswiftc -DHOUSEKEEPER_DEV,
#                                                                          in its own scratch path (.build/dev)
# Only the dev flavour compiles the HOUSEKEEPER_DEV code: the screenshot autopilot, HK_* environment variables, HK_ROOT
# fixture roots, simulated system commands and the other development aids. scripts/check-release.sh proves the release
# bundle has none of it. The dev flavour keeps its own build folder, so the release products in .build are never
# built with the development flag.
#
# The SwiftPM product keeps the internal name `Housekeeping`; it ships as the executable `Housekeeper`
# (CFBundleExecutable in Resources/Info.plist), so the process, menus and Activity Monitor say Housekeeper.
# Version: the newest `v<major>.<minor>.<patch>` tag from `git describe` (0.1.0 without one);
# build number: the commit count. The full `git describe` string goes into HKSourceRevision.
#
# bundle_app <release|dev> sets APP, BIN_DIR, EXECUTABLE and SWIFT_BUILD (the hooks in scripts/bundle.d use them).
bundle_app() {
  FLAVOUR=$1
  EXECUTABLE=Housekeeper
  local bundle_id name
  case $FLAVOUR in
    release)
      APP=build/Housekeeper.app
      SWIFT_BUILD=(swift build -c release --arch arm64 --arch x86_64)
      bundle_id=app.housekeeping.mac name=Housekeeper ;;
    dev)
      APP="build/dev/Housekeeper Dev.app"
      SWIFT_BUILD=(swift build -c release --scratch-path .build/dev -Xswiftc -DHOUSEKEEPER_DEV)
      bundle_id=app.housekeeping.mac.dev name="Housekeeper Dev" ;;
    *) print -u2 "bundle_app: unknown flavour '$FLAVOUR' (release or dev)"; return 1 ;;
  esac

  "${SWIFT_BUILD[@]}" --product Housekeeping
  BIN_DIR=$("${SWIFT_BUILD[@]}" --show-bin-path)

  # Icon: regenerate only when missing. From the user's artwork (Resources/AppIconSource.png) when it's there,
  # otherwise the generative fallback (scripts/make-icon.swift).
  if [[ ! -f Resources/AppIcon.icns ]]; then
    rm -rf build/AppIcon.iconset   # previous build output only
    if [[ -f Resources/AppIconSource.png ]]; then
      swift scripts/make-icon-from-artwork.swift Resources/AppIconSource.png build/AppIcon.iconset
    else
      swift scripts/make-icon.swift build/AppIcon.iconset
    fi
    iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
  fi

  local describe version build revision
  describe=$(git describe --tags --match 'v[0-9]*' --dirty 2>/dev/null || true)   # e.g. v1.2.0-5-gabc1234-dirty
  version=${${describe#v}%%-*}
  [[ $version =~ '^[0-9]+(\.[0-9]+){0,2}$' ]] || version=0.1.0
  build=$(git rev-list --count HEAD 2>/dev/null || echo 1)
  revision=$(git describe --tags --always --dirty 2>/dev/null || echo unknown)

  rm -rf "$APP"   # previous build output of this flavour only
  [[ $FLAVOUR == release ]] && rm -rf build/Housekeeping.app   # the release app's name before the rename
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BIN_DIR/Housekeeping" "$APP/Contents/MacOS/$EXECUTABLE"
  cp Resources/Info.plist "$APP/Contents/Info.plist"
  [[ $(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist") == "$EXECUTABLE" ]] \
    || { print -u2 "bundle: CFBundleExecutable in Resources/Info.plist must be $EXECUTABLE"; return 1; }
  # The icon is the user's artwork. A missing or changed file would otherwise ship a generic icon unnoticed.
  [[ $(shasum -a 256 Resources/AppIcon.icns | cut -d' ' -f1) == 149ed7d1ded11599ee446e97d334efd5e19bf27f6afe7558d8e6123833cb5fc0 ]] \
    || { print -u2 "bundle: Resources/AppIcon.icns is not the original HouseKeeper icon"; return 1; }
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp LICENSE "$APP/Contents/Resources/Housekeeper-Free-LICENSE.txt"
  cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $build" \
    -c "Add :HKSourceRevision string $revision" -c "Set :CFBundleIdentifier $bundle_id" \
    -c "Set :CFBundleName $name" -c "Set :CFBundleDisplayName $name" "$APP/Contents/Info.plist"

  # Extra Info.plist keys, one fragment per feature (Resources/Info.d/*.plist).
  local fragment hook
  for fragment in Resources/Info.d/*.plist(N); do
    /usr/libexec/PlistBuddy -c "Merge $fragment" "$APP/Contents/Info.plist" >/dev/null
  done
  # Feature hooks (scripts/bundle.d/*.sh), sourced in order; they may add files to $APP and use $BIN_DIR, $SWIFT_BUILD.
  for hook in scripts/bundle.d/*.sh(N); do source "$hook"; done

  if [[ $FLAVOUR == release ]]; then
    source scripts/lib/universal-macho.zsh
    local binary
    for binary in "$APP"/**/*(.DN); do
      if [[ $(file -b "$binary") == *Mach-O* ]]; then
        require_universal_macho "$binary" || return 1
      fi
    done
  fi

  codesign --force --sign - --timestamp=none "$APP"
  codesign --verify --deep --strict "$APP"
  echo "Built $APP $version ($build, $revision; $bundle_id, $FLAVOUR), $(du -sh "$APP" | cut -f1), signature verified (ad hoc)"
}
