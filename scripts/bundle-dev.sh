#!/bin/zsh
# Development build → build/dev/Housekeeper Dev.app: release optimisation plus HOUSEKEEPER_DEV (screenshot autopilot,
# HK_ROOT fixture roots, simulated system commands, the other HK_* aids), bundle ID app.housekeeping.mac.dev, display
# name "Housekeeper Dev", helper app.housekeeping.helper.dev. Its own build folder (.build/dev), preferences, privacy
# permissions and helper, so it never mixes with a release. Never ship it: scripts/dmg.sh and scripts/sign-release.sh
# take the release app only, and the release gate (scripts/check-release.sh) rejects this one.
# Used by scripts/shoot.sh and scripts/finder-launch.sh. Same steps as scripts/bundle.sh (scripts/lib/bundle-app.zsh).
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib/bundle-app.zsh
source scripts/lib/dev-app.zsh
[[ -d $DEV_APP ]] && dev_app_unregister   # the copy about to be replaced
mkdir -p build/dev
bundle_app dev
[[ $APP == "$DEV_APP" ]] || { print -u2 "bundle-dev.sh: built $APP, expected $DEV_APP"; exit 1; }
dev_app_unregister   # not left registered by the build
