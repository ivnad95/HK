# Sourced (from the repository root) by bundle.sh and dmg.sh. build/Housekeeper.app shares the release bundle ID with
# the installed copy; if LaunchServices keeps a record of it (or of a deleted one), launchd can resolve the helper's
# parent app to the wrong bundle — the cause of the 2026-10-19 helper spawn loop. So the build output is unregistered
# after every build. Only this checkout's build/Housekeeper.app is ever passed to `lsregister -u`; /Applications and
# every other app are left alone.
RELEASE_APP="build/Housekeeper.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

release_app_unregister() {
  local app=$PWD/$RELEASE_APP
  [[ $app == $PWD/build/Housekeeper.app && $app != *..* ]] || { print -u2 "release_app_unregister: refusing $app"; return 1; }
  [[ -d $app ]] || return 0
  [[ -x $LSREGISTER ]] || { print -u2 "release_app_unregister: lsregister not found; LaunchServices left as it is"; return 0; }
  local out
  if ! out=$("$LSREGISTER" -u "$app" 2>&1); then
    # -10814 (kLSApplicationNotFoundErr): it wasn't registered, so there's nothing to remove.
    [[ $out == *-10814* ]] || print -u2 -r -- "release_app_unregister: lsregister -u $app: $out"
  fi
  return 0
}
