#!/bin/zsh
# Developer ID signing for a release build of Housekeeper (release flavour only; never the dev app).
#   1. builds build/Housekeeper.app (scripts/bundle.sh) unless --no-build or --app is given, and runs the release
#      gate (scripts/check-release.sh, read-only) on the app it signs, so development code can't be signed;
#   2. optionally writes the update feed address (HK_UPDATE_FEED_URL, https only) into the app's Info.plist;
#   3. signs every nested Mach-O and nested bundle (deepest first), then the app, with the hardened runtime
#      (--options runtime), a secure timestamp and Resources/Housekeeper.entitlements on the app;
#   4. verifies with codesign --verify --deep --strict and spctl -a -t exec -vv.
#
# The disk image is not built here. It has to be created after the app is stapled, so scripts/notarize.sh builds and
# signs it once; an image made before stapling would only be thrown away. For a quick unnotarised image, scripts/dmg.sh.
#
# Needs:    HK_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
# Optional: HK_UPDATE_FEED_URL=https://housekeeper-mac.pages.dev/update.json
#           HK_SPARKLE_FEED_URL=https://example.org/housekeeper/appcast.xml
#           HK_SPARKLE_PUBLIC_KEY=<32-byte Ed25519 public key, base64> (both Sparkle values together)
# Usage:    scripts/sign-release.sh [--no-build] [--app PATH] [--dry-run]
#           scripts/sign-release.sh --check-identity   (read-only: counts this Mac's signing identities by type)
#
# Network: --timestamp asks Apple's timestamp server to countersign (it receives a hash of the signature only).
# Nothing is uploaded for notarisation here; that is scripts/notarize.sh, and only with --submit.
# --dry-run prints every command that would change a file and runs none of them (no keychain access either).
set -euo pipefail
unsetopt MONITOR 2>/dev/null || true
cd "${0:A:h}/.."

APP=build/Housekeeper.app
ENTITLEMENTS=Resources/Housekeeper.entitlements
BUILD=1 DRY=0 CHECK=0
usage() { print -u2 "usage: scripts/sign-release.sh [--no-build] [--app PATH] [--dry-run] | --check-identity"; }
while (( $# )); do
  case $1 in
    --no-build) BUILD=0 ;;
    --app) [[ $# -ge 2 ]] || { usage; exit 2; }; APP=$2; BUILD=0; shift ;;
    --dry-run) DRY=1 ;;
    --check-identity) CHECK=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  shift
done

# Counts and types only (e.g. "1 × Developer ID Application"); never prints names or hashes.
identity_summary() {
  security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '
    NF >= 3 { label = $2; t = index(label, ":") ? substr(label, 1, index(label, ":") - 1) : "other"; c[t]++; n++ }
    END { if (n == 0) print "  no valid code-signing identities"; for (k in c) printf "  %d × %s\n", c[k], k }'
}

if (( CHECK )); then
  print "Code-signing identities on this Mac (valid only):"
  identity_summary
  if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Developer ID Application: '; then
    print "A Developer ID Application identity is available for scripts/sign-release.sh."
  else
    print "No Developer ID Application identity: create one in Xcode › Settings › Accounts › Manage Certificates (see docs/RELEASE.md)."
  fi
  exit 0
fi

ID=${HK_SIGN_IDENTITY:-}
if [[ -z $ID ]]; then
  print -u2 "sign-release.sh: set HK_SIGN_IDENTITY to your Developer ID Application identity, for example"
  print -u2 '  HK_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/sign-release.sh'
  print -u2 "List what this Mac has with: scripts/sign-release.sh --check-identity. Nothing was built or signed."
  exit 1
fi
if [[ $ID != "Developer ID Application: "* ]]; then
  print -u2 "sign-release.sh: HK_SIGN_IDENTITY must be a \"Developer ID Application: …\" identity; apps distributed"
  print -u2 "outside the App Store need it for notarisation. Nothing was built or signed."
  exit 1
fi
FEED=${HK_UPDATE_FEED_URL:-}
SPARKLE_FEED=${HK_SPARKLE_FEED_URL:-}
SPARKLE_KEY=${HK_SPARKLE_PUBLIC_KEY:-}
if [[ -n $SPARKLE_FEED || -n $SPARKLE_KEY ]] && { [[ -z $SPARKLE_FEED ]] || [[ -z $SPARKLE_KEY ]]; }; then
  print -u2 "sign-release.sh: Sparkle needs both HK_SPARKLE_FEED_URL and HK_SPARKLE_PUBLIC_KEY."
  exit 1
fi
if [[ -n $SPARKLE_FEED && ! $SPARKLE_FEED =~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~%+/-]*)?$' ]]; then
  print -u2 "sign-release.sh: HK_SPARKLE_FEED_URL must be a plain https:// address."
  exit 1
fi
if [[ -n $SPARKLE_KEY && ( ${#SPARKLE_KEY} -ne 44 || ! $SPARKLE_KEY =~ '^[A-Za-z0-9+/]+={0,2}$' ) ]]; then
  print -u2 "sign-release.sh: HK_SPARKLE_PUBLIC_KEY must be a base64-encoded 32-byte Ed25519 public key."
  exit 1
fi
if [[ -n $FEED && ! $FEED =~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~%+/-]*)?$' ]]; then
  print -u2 "sign-release.sh: HK_UPDATE_FEED_URL must be a plain https:// address (letters, digits, . _ ~ % + / -)."
  exit 1
fi
[[ -f $ENTITLEMENTS ]] && plutil -lint -s "$ENTITLEMENTS" || { print -u2 "sign-release.sh: $ENTITLEMENTS is missing or invalid"; exit 1; }

if (( DRY )); then
  run() { print -r -- "would run: ${(q-)@}"; }
  print "Dry run: nothing is built, written or signed, and the keychain isn't read."
else
  run() { "$@"; }
  if ! security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"$ID\""; then
    print -u2 "sign-release.sh: that identity isn't in your keychain (or isn't valid). What this Mac has:"
    identity_summary >&2
    exit 1
  fi
fi

if (( BUILD && ! DRY )); then ./scripts/bundle.sh; fi
[[ -d $APP && -f $APP/Contents/Info.plist ]] || { print -u2 "sign-release.sh: $APP is missing; run scripts/bundle.sh"; exit 1; }
./scripts/check-release.sh "$APP" || { print -u2 "sign-release.sh: $APP isn't a clean release build. Nothing was signed."; exit 1; }
MAIN="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"

if [[ -n $FEED ]]; then
  run /usr/libexec/PlistBuddy -c "Set :HKUpdateFeedURL $FEED" "$APP/Contents/Info.plist"
fi
if [[ -n $SPARKLE_FEED ]]; then
  run /usr/libexec/PlistBuddy -c "Set :SUFeedURL $SPARKLE_FEED" -c "Set :SUPublicEDKey $SPARKLE_KEY" "$APP/Contents/Info.plist"
fi

# Deepest first, so everything is signed before whatever contains it.
by_depth() { awk -F/ '{ print NF "\t" $0 }' | sort -t$'\t' -k1,1nr -k2 | cut -f2-; }
nested_bundles=(${(f)"$(find "$APP/Contents" -mindepth 1 -type d \( -name '*.framework' -o -name '*.appex' -o \
  -name '*.xpc' -o -name '*.app' -o -name '*.bundle' -o -name '*.plugin' -o -name '*.systemextension' \) | by_depth)"})
nested_code=()
while IFS= read -r file; do
  [[ $file == "$MAIN" ]] && continue
  [[ $(file -b "$file") == *Mach-O* ]] && nested_code+=("$file")
done < <(find "$APP/Contents" -type f | by_depth)

SIGN=(codesign --force --sign "$ID" --options runtime --timestamp)
for item in "${nested_code[@]}" "${nested_bundles[@]}"; do
  run "${SIGN[@]}" "$item"
done
run "${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP"
print "Signing order: ${#nested_code} nested Mach-O file(s), ${#nested_bundles} nested bundle(s), then the app."

if (( DRY )); then
  run codesign --verify --deep --strict --verbose=2 "$APP"
  run spctl -a -t exec -vv "$APP"
  exit 0
fi

codesign --verify --deep --strict --verbose=2 "$APP"
details=$(codesign -dv --verbose=2 "$APP" 2>&1)
[[ $details == *"Authority=Developer ID Application"* ]] || { print -u2 "sign-release.sh: not signed with Developer ID"; exit 1; }
[[ $details =~ 'flags=0x[0-9a-f]*\([^)]*runtime' ]] || { print -u2 "sign-release.sh: the hardened runtime flag is missing"; exit 1; }
[[ $details == *"Timestamp="* ]] || { print -u2 "sign-release.sh: the secure timestamp is missing"; exit 1; }
if [[ -n $FEED ]]; then
  [[ $(/usr/libexec/PlistBuddy -c 'Print :HKUpdateFeedURL' "$APP/Contents/Info.plist") == "$FEED" ]] \
    || { print -u2 "sign-release.sh: HKUpdateFeedURL wasn't written"; exit 1; }
fi
if [[ -n $SPARKLE_FEED ]]; then
  [[ $(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$APP/Contents/Info.plist") == "$SPARKLE_FEED" ]] \
    || { print -u2 "sign-release.sh: SUFeedURL wasn't written"; exit 1; }
  [[ $(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist") == "$SPARKLE_KEY" ]] \
    || { print -u2 "sign-release.sh: SUPublicEDKey wasn't written"; exit 1; }
fi

# Gatekeeper: before notarisation a correct Developer ID signature is reported as "Unnotarized Developer ID".
if gatekeeper=$(spctl -a -t exec -vv "$APP" 2>&1); then
  print -r -- "$gatekeeper"
elif [[ $gatekeeper == *"Unnotarized Developer ID"* ]]; then
  print "Gatekeeper: signed with Developer ID, not notarised yet (expected until scripts/notarize.sh --submit)."
else
  print -u2 -r -- "$gatekeeper"
  print -u2 "sign-release.sh: Gatekeeper rejected the signature."
  exit 1
fi

print "Done: $APP signed with Developer ID (hardened runtime, secure timestamp) and verified."
print "Next: HK_NOTARY_PROFILE=… HK_SIGN_IDENTITY=… scripts/notarize.sh --submit — it builds the disk image around"
print "the stapled app, signs it, and notarises both."
