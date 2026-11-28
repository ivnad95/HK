# Sourced (from the repository root) by the scripts that build or run the development app: bundle-dev.sh, shoot.sh,
# finder-launch.sh. Only this flavour compiles HOUSEKEEPER_DEV, so only it honours HK_ROOT, HK_AUTOPILOT and the other
# HK_* variables; a release build ignores them all.
DEV_APP="build/dev/Housekeeper Dev.app"
DEV_EXE="$DEV_APP/Contents/MacOS/Housekeeper"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Stops with a hint when the dev app hasn't been built.
dev_app_require() {
  [[ -x $DEV_EXE ]] || { print -u2 "${ZSH_ARGZERO:t}: $DEV_APP is missing; run scripts/bundle-dev.sh first"; exit 1; }
}

# Removes this checkout's dev app from LaunchServices, so it doesn't stay behind in Open With menus, Services or the
# list of apps after a build or a run (launching an app registers it). Only build/dev bundles of this checkout are
# ever passed to `lsregister -u`; /Applications and every other app are left alone.
dev_app_unregister() {
  local app=$PWD/$DEV_APP
  [[ $app == $PWD/build/dev/*.app && $app != *..* ]] || { print -u2 "dev_app_unregister: refusing $app"; return 1; }
  [[ -x $LSREGISTER ]] || { print -u2 "dev_app_unregister: lsregister not found; LaunchServices left as it is"; return 0; }
  local out
  if ! out=$("$LSREGISTER" -u "$app" 2>&1); then
    # -10814 (kLSApplicationNotFoundErr): it wasn't registered, so there's nothing to remove.
    [[ $out == *-10814* ]] || print -u2 -r -- "dev_app_unregister: lsregister -u $app: $out"
  fi
  return 0
}
