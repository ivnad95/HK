#!/bin/zsh
# Opens the development app (build/dev/Housekeeper Dev.app, from scripts/bundle-dev.sh) the way Finder does
# (LaunchServices, no Terminal environment), so macOS judges the app's *own* privacy permissions instead of
# Terminal's (it has its own bundle ID, app.housekeeping.mac.dev, so its own permissions too). Captures its window
# into docs/screens/<name>.png, then quits that instance (by PID) and removes it from LaunchServices again.
# It never scans: no HK_* variables reach an app opened this way, so there's no autopilot and no fixture
# root. Real paths are only probed for Full Disk Access (silently) and read by the menu-bar companion.
# Usage: scripts/finder-launch.sh [name]   (default g-m7-fda-onboarding; SHOT_DELAY seconds, default 5)
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib/dev-app.zsh
dev_app_require
NAME=${1:-g-m7-fda-onboarding}
EXE=$PWD/$DEV_EXE
LOCK=/tmp/hk-shoot.lock   # shared with shoot.sh: one Housekeeper window on screen at a time
for i in {1..900}; do
  if mkdir $LOCK 2>/dev/null; then echo $$ > $LOCK/pid; break; fi
  owner=$(cat $LOCK/pid 2>/dev/null || true)
  if [[ -n $owner ]] && ! kill -0 $owner 2>/dev/null; then rm -rf $LOCK; continue; fi
  (( i == 900 )) && { print -u2 "finder-launch.sh: lock busy for 15 min"; exit 1; }
  sleep 1
done
APP_PID=""
cleanup() {
  if [[ -n $APP_PID ]] && kill $APP_PID 2>/dev/null; then
    for i in {1..50}; do kill -0 $APP_PID 2>/dev/null || break; sleep 0.1; done
  fi
  dev_app_unregister   # `open` registered it with LaunchServices
  rm -rf $LOCK
}
trap cleanup EXIT
[[ -x build/window-id ]] || swiftc -O -o build/window-id scripts/window-id.swift

before=$(pgrep -f -- "$EXE" || true)
open -n "${EXE:h:h:h}"   # -n: a new instance even if another Housekeeper is running
for i in {1..40}; do
  APP_PID=$(pgrep -f -- "$EXE" | grep -vxF "${before:-none}" | head -1 || true)
  [[ -n $APP_PID ]] && break
  sleep 0.25
done
[[ -n $APP_PID ]] || { print -u2 "finder-launch.sh: the app didn't start"; exit 1; }
sleep ${SHOT_DELAY:-5}
id=$(build/window-id $APP_PID 0 largest) || { print -u2 "no window for pid $APP_PID"; exit 1; }
screencapture -o -x -l "$id" "docs/screens/$NAME.png" && echo "docs/screens/$NAME.png (pid $APP_PID)"
