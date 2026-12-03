#!/bin/zsh
# Launches the development app (build/dev/Housekeeper Dev.app, from scripts/bundle-dev.sh; release builds have no
# autopilot) with an autopilot step and captures its window into docs/screens/. Afterwards the dev app is removed from
# LaunchServices again (scripts/lib/dev-app.zsh), so screenshot runs leave no registered app behind.
# Usage: scripts/shoot.sh <name> <autopilot-step> [VAR=value ...]
#   HK_FIXTURE   fixture root (default /tmp/hk-fixture); pass HK_ROOT= for a read-only real-Mac scan
#   SHOT_DELAY   seconds before the first capture (default 4)
#   PICK         largest (main window, default) | smallest (e.g. Settings) | panel (menu-bar stand-in); set it
#                in the script's environment (PICK=panel scripts/shoot.sh …): VAR=value arguments go to the app
#   EXTRA_SHOTS  "name:seconds name2:seconds" extra captures later in the same run
# A global lock keeps one Housekeeper window on screen at a time (parallel worktrees share the screen).
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib/dev-app.zsh
dev_app_require
NAME=$1 STEP=$2; shift 2
LOCK=/tmp/hk-shoot.lock
for i in {1..900}; do
  if mkdir $LOCK 2>/dev/null; then echo $$ > $LOCK/pid; break; fi
  owner=$(cat $LOCK/pid 2>/dev/null || true)
  if [[ -n $owner ]] && ! kill -0 $owner 2>/dev/null; then rm -rf $LOCK; continue; fi   # stale lock
  (( i == 900 )) && { print -u2 "shoot.sh: lock busy for 15 min"; exit 1; }
  sleep 1
done
APP_PID=""
cleanup() {
  if [[ -n $APP_PID ]] && kill $APP_PID 2>/dev/null; then
    for i in {1..50}; do kill -0 $APP_PID 2>/dev/null || break; sleep 0.1; done   # it puts fixture moves back first
  fi
  dev_app_unregister
  rm -rf $LOCK
}
trap cleanup EXIT

env HK_ROOT=${HK_FIXTURE:-/tmp/hk-fixture} HK_AUTOPILOT="$STEP" "$@" "$DEV_EXE" >/dev/null 2>&1 &
APP_PID=$!
capture() {
  # Launch Services may re-parent an app opened from the executable. Resolve the actual
  # process for this dev bundle rather than selecting a same-named release app window.
  # macOS preserves a relative executable path in ps, so match the bundle, not $PWD/$DEV_EXE.
  local pid id attempt process_pattern
  process_pattern="(^|/)build/dev/Housekeeper Dev[.]app/Contents/MacOS/Housekeeper$"
  for attempt in {1..150}; do
    pid=$(pgrep -f "$process_pattern" | tail -n 1)
    [[ -n $pid ]] && break
    kill -0 $APP_PID 2>/dev/null || break
    sleep 0.1
  done
  [[ -n $pid ]] || { print -u2 "no Housekeeper Dev process (launcher pid $APP_PID)"; return 1; }
  for attempt in {1..150}; do
    id=$(build/window-id "$pid" 0 ${PICK:-largest}) && break
    id=""
    kill -0 $APP_PID 2>/dev/null || break
    sleep 0.1
  done
  [[ -n $id ]] || { print -u2 "no window for Housekeeper Dev pid $pid"; return 1; }
  screencapture -o -x -l "$id" "docs/screens/$1.png" && echo "docs/screens/$1.png"
}
[[ -x build/window-id ]] || { mkdir -p build && swiftc -O -o build/window-id scripts/window-id.swift; }
sleep ${SHOT_DELAY:-4}
# `|| exit 1`, not plain errexit: when a *function* fails under `set -e`, zsh exits without running the EXIT trap,
# which left the app running (and registered) after a missed window on 2026-10-20.
capture "$NAME" || exit 1
elapsed=${SHOT_DELAY:-4}
for extra in ${=EXTRA_SHOTS:-}; do
  sleep $(( ${extra#*:} - elapsed )); elapsed=${extra#*:}
  capture "${extra%%:*}" || exit 1
done
