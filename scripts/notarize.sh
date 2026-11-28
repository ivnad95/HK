#!/bin/zsh
# Notarises the release with Apple, staples the ticket to both the app and the disk image, and validates both.
#
# Stapling the app inside the DMG is not possible after the fact: stapling writes into the app bundle, and the DMG's
# signature covers the app's bytes, so the image would no longer verify. The ticket also belongs to the exact bytes
# Apple saw. So this runs app first, then a DMG built from the stapled app:
#   1. notarise the signed app (as a zip), staple it, validate it;
#   2. build build/Housekeeper.dmg around the now-stapled app and sign that image;
#   3. notarise the DMG, staple it, validate it, and ask Gatekeeper about both.
# Two submissions instead of one, because each ticket is issued for the bytes in its own submission.
#
# Nothing is sent to Apple unless BOTH are given:
#   HK_NOTARY_PROFILE=<name>   a notarytool keychain profile you made once with
#                              xcrun notarytool store-credentials <name> --apple-id … --team-id …
#   --submit                   without it this is a dry run: local checks only, nothing is uploaded
# --submit also needs HK_SIGN_IDENTITY, because the disk image is rebuilt after the app is stapled and must be signed
# again: HK_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)".
#
# Usage: HK_NOTARY_PROFILE=housekeeper-notary HK_SIGN_IDENTITY="Developer ID Application: …" \
#          scripts/notarize.sh [--submit] [--app PATH]
# Input: build/Housekeeper.app from `scripts/sign-release.sh` (Developer ID, hardened runtime, timestamp). The disk image
# is this script's output, not its input: it is built around the stapled app, so an image made earlier would be stale.
# Output (with --submit): the stapled app, the built and stapled DMG, build/notary-submit-app.json,
# build/notary-submit.json and, on failure, build/notary-log-<app|dmg>.json.
set -euo pipefail
cd "${0:A:h}/.."

APP=build/Housekeeper.app
DMG=build/Housekeeper.dmg
SUBMIT=0
usage() { print -u2 "usage: HK_NOTARY_PROFILE=<profile> HK_SIGN_IDENTITY=\"Developer ID Application: …\" scripts/notarize.sh [--submit] [--app PATH]"; }
while (( $# )); do
  case $1 in
    --submit) SUBMIT=1 ;;
    --app) [[ $# -ge 2 ]] || { usage; exit 2; }; APP=$2; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  shift
done

PROFILE=${HK_NOTARY_PROFILE:-}
if [[ -z $PROFILE ]]; then
  print -u2 "notarize.sh: set HK_NOTARY_PROFILE to a notarytool keychain profile. Make one once with"
  print -u2 "  xcrun notarytool store-credentials housekeeper-notary --apple-id you@example.com --team-id TEAMID"
  print -u2 "(it asks for an app-specific password; see docs/RELEASE.md). Nothing was sent to Apple."
  exit 1
fi
[[ -d $APP ]] || { print -u2 "notarize.sh: $APP is missing; run scripts/sign-release.sh first. Nothing was sent."; exit 1; }
IDENTITY=${HK_SIGN_IDENTITY:-}
if (( SUBMIT )) && [[ -z $IDENTITY ]]; then
  print -u2 "notarize.sh: --submit rebuilds and re-signs the disk image after stapling the app, so it needs"
  print -u2 "  HK_SIGN_IDENTITY=\"Developer ID Application: Your Name (TEAMID)\""
  print -u2 "Nothing was sent to Apple."
  exit 1
fi

# Local check (read-only): the app must carry a Developer ID signature with the hardened runtime and a secure
# timestamp, or Apple's notary service would refuse it anyway. There is nothing to check about the disk image here,
# because this script hasn't built it yet — building it earlier is exactly what used to be thrown away.
typeset -a problems
MOUNT=""   # set only while the finished image is mounted, so the trap can always clean up
detach() { hdiutil detach "$MOUNT" -quiet 2>/dev/null || true; rmdir "$MOUNT" 2>/dev/null || true
}
trap 'if [[ -n $MOUNT ]]; then detach; fi' EXIT
if codesign --verify --deep --strict "$APP" 2>/dev/null; then
  app_info=$(codesign -dv --verbose=2 "$APP" 2>&1 || true)
  [[ $app_info == *"Authority=Developer ID Application"* ]] || problems+=("the app isn't signed with Developer ID Application")
  [[ $app_info =~ 'flags=0x[0-9a-f]*\([^)]*runtime' ]] || problems+=("the app lacks the hardened runtime")
  [[ $app_info == *"Timestamp="* ]] || problems+=("the app's signature has no secure timestamp")
else
  problems+=("the app's signature doesn't verify")
fi
if (( ${#problems} )); then
  print -u2 "notarize.sh: not ready for notarisation. Nothing was sent to Apple."
  for problem in "${problems[@]}"; do print -u2 "  - $problem"; done
  exit 1
fi

if (( ! SUBMIT )); then
  print "Dry run: $APP passed the local checks. Nothing was sent to Apple."
  print "With --submit (and HK_SIGN_IDENTITY) this runs, in order:"
  print "  ditto -c -k --keepParent $APP build/Housekeeper.zip"
  print "  xcrun notarytool submit build/Housekeeper.zip --keychain-profile $PROFILE --wait --timeout 2h"
  print "  xcrun stapler staple $APP && xcrun stapler validate $APP"
  print "  ./scripts/dmg.sh --no-build   # the only build of the image: around the stapled app"
  print "  codesign --force --sign \"${IDENTITY:-<HK_SIGN_IDENTITY>}\" --timestamp build/Housekeeper.dmg"
  print "  xcrun notarytool submit build/Housekeeper.dmg --keychain-profile $PROFILE --wait --timeout 2h"
  print "  xcrun stapler staple build/Housekeeper.dmg && xcrun stapler validate build/Housekeeper.dmg"
  print "then spctl checks of the DMG and of the stapled app inside it."
  exit 0
fi

submit_wait() {   # $1 = path, $2 = label, $3 = result JSON; 0 when Apple accepted it
  # zsh keeps two things away from plain names here: `status` is read-only, and `path` is tied to $PATH. Hence
  # verdict_* and file_*. (scripts/check-signing.sh dodges `history` for the same reason.)
  local file=$1 label=$2 result=$3 verdict submission
  print "Submitting the $label to Apple's notary service with profile \"$PROFILE\" (this uploads it)…"
  xcrun notarytool submit "$file" --keychain-profile "$PROFILE" --wait --timeout 2h --output-format json > "$result" || true
  verdict=$(plutil -extract status raw -o - "$result" 2>/dev/null || echo unknown)
  submission=$(plutil -extract id raw -o - "$result" 2>/dev/null || echo "")
  if [[ $verdict != Accepted ]]; then
    if [[ -n $submission ]]; then
      xcrun notarytool log "$submission" --keychain-profile "$PROFILE" "build/notary-log-$label.json" || true
      print -u2 "notarize.sh: the $label finished as \"$verdict\" (submission $submission). Apple's log: build/notary-log-$label.json"
    else
      print -u2 "notarize.sh: the $label submission failed before Apple returned a result; see $result and the messages above."
    fi
    return 1
  fi
  print "Apple accepted the $label (submission $submission)."
}

mkdir -p build
print "Notarising $APP first, so its ticket can be stapled before the disk image is built…"
rm -f build/Housekeeper.zip
ditto -c -k --keepParent "$APP" build/Housekeeper.zip
submit_wait build/Housekeeper.zip app build/notary-submit-app.json || { rm -f build/Housekeeper.zip; exit 1; }
rm -f build/Housekeeper.zip
print "Stapling the ticket to the app…"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

print "Building the disk image around the stapled app and signing it…"
./scripts/dmg.sh --no-build
codesign --force --sign "$IDENTITY" --timestamp "$DMG"
codesign --verify --strict "$DMG"

submit_wait "$DMG" dmg build/notary-submit.json || exit 1
print "Stapling the ticket to the disk image…"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl -a -t open --context context:primary-signature -vv "$DMG"

MOUNT=$(mktemp -d "${TMPDIR:-/tmp}/hk-notary-check.XXXXXX")
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" -quiet "$DMG"
xcrun stapler validate "$MOUNT/Housekeeper.app"
spctl -a -t exec -vv "$MOUNT/Housekeeper.app"
print "Done: $APP and $DMG both carry a stapled ticket, and Gatekeeper accepts both."
# The EXIT trap unmounts the image and removes the mountpoint, on this path and on every failure above.
