#!/bin/zsh
# Release build → build/Housekeeper.app (bundle ID app.housekeeping.mac): Info.plist with version, icon, helper,
# App Intents metadata, ad-hoc signature. No development code: HOUSEKEEPER_DEV is never defined here, and the release
# gate (scripts/check-release.sh) runs last and fails the build if a binary has any of it.
# The steps are in scripts/lib/bundle-app.zsh; scripts/bundle-dev.sh builds the development flavour with them.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/lib/bundle-app.zsh
bundle_app release
./scripts/check-release.sh "$APP"

# Keep this build output out of LaunchServices (see scripts/lib/release-app.zsh).
source scripts/lib/release-app.zsh
release_app_unregister
