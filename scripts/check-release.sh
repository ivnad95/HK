#!/bin/zsh
# Release gate: proves a release bundle carries no development code. scripts/bundle.sh runs it last and fails when it
# fails; scripts/dmg.sh and scripts/sign-release.sh run it on the app they package. Read-only.
#   1. The bundle is the release flavour (bundle ID app.housekeeping.mac, not the .dev one).
#   2. None of these is in the bundle: HK_ environment names, "autopilot", the menu-bar "stand-in" panel, the
#      screenshot fixture's names and files, "development root" messages. Each is counted three ways:
#      - strings:   `strings -a` over every Mach-O in the bundle;
#      - raw bytes: the same files byte by byte (strings skips the symbol table, where type and function names are);
#      - sources:   the Swift code a release build compiles (outside `#if HOUSEKEEPER_DEV`, comments left out).
#        Swift keeps string literals of up to 15 bytes inside instructions, where no binary scan can see them
#        (".hk-commands", "Inkwell"); the source count covers those.
#   3. The release `Roots.fromEnvironment()` is `{ .system }`: it never reads HK_ROOT.
# Usage: scripts/check-release.sh [path/to/Housekeeper.app]   (default build/Housekeeper.app)
set -euo pipefail
unsetopt MONITOR 2>/dev/null || true
cd "${0:A:h}/.."
APP=${1:-build/Housekeeper.app}
RELEASE_ID=app.housekeeping.mac
failed=0
fail() { print -u2 -r -- "check-release: $*"; failed=1; }

[[ -d $APP && -f $APP/Contents/Info.plist ]] || { print -u2 "check-release: $APP is not an app bundle"; exit 1; }
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null || true)
print "Release gate: $APP ($bundle_id)"
[[ $bundle_id == "$RELEASE_ID" ]] || fail "bundle ID is '$bundle_id', expected $RELEASE_ID (the dev flavour never ships)"

# The app icon is the user's artwork. If Resources/AppIcon.icns goes missing the bundle script quietly regenerates a
# generic house-and-star icon, so the shipped icon must match the pinned checksum.
ICON_SHA256=149ed7d1ded11599ee446e97d334efd5e19bf27f6afe7558d8e6123833cb5fc0
icon_sha=$(shasum -a 256 "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null | cut -d' ' -f1)
[[ $icon_sha == "$ICON_SHA256" ]] || fail "app icon checksum is '${icon_sha:-missing}', expected the original HouseKeeper icon ($ICON_SHA256)"

machos=()
for file in "$APP"/**/*(N.); do
  [[ $(file -b "$file") == *Mach-O* ]] && machos+=("$file")
done
(( ${#machos} )) || { print -u2 "check-release: no Mach-O files in $APP"; exit 1; }
names=("${(@)machos#$APP/}")
print "  Mach-O files: ${#machos} (${(j:, :)names})"
dump=$(for file in $machos; do strings -a -- "$file"; done)

# What a release build compiles, as "<file>:<line>:<TAB><code>": lines outside `#if HOUSEKEEPER_DEV`, no comment lines.
release_code=$(awk '
  FNR == 1 { depth = 0; split("", dev); split("", isdev) }
  /^[ \t]*#if[ \t]/ { depth++; isdev[depth] = ($0 ~ /^[ \t]*#if[ \t]+HOUSEKEEPER_DEV([ \t]|$)/); dev[depth] = isdev[depth]; next }
  /^[ \t]*#elseif[ \t]/ { dev[depth] = 0; next }
  /^[ \t]*#else([ \t]|$)/ { if (isdev[depth]) dev[depth] = 0; next }
  /^[ \t]*#endif/ { dev[depth] = 0; isdev[depth] = 0; depth--; next }
  /^[ \t]*\/\// { next }
  { inside = 0; for (i = 1; i <= depth; i++) if (dev[i]) inside = 1; if (!inside) print FILENAME ":" FNR ":\t" $0 }
' Sources/**/*.swift)

# name|extended regex|flags (i = ignore case). Every count must be 0.
checks=(
  'HK_ environment names|HK_[A-Z]|'
  'autopilot|autopilot|i'
  'stand-in panel|[Ss]tand-[Ii]n|StandIn|'
  'fixture names|inkwell|marble browser|marble\.browser|tunebox|pixelforge|archive ssd|field recorder|i'
  'fixture files|hk-fixture|\.hk-commands|\.hk-capacity|i'
  'development root|development ?root|i'
  'development licence keys|HK-PRO-TEST-|'
  'development Pro preview|previewpro|i'
  'competitor marks|CleanMyMac|MacPaw|i'
)
printf '  %-22s %8s %10s %8s\n' "" strings "raw bytes" sources
for check in $checks; do
  name=${check%%|*} rest=${check#*|}
  flags=${rest##*|} pattern=${rest%|*}
  opts=(-E) && [[ $flags == *i* ]] && opts+=(-i)
  in_strings=$(print -r -- $dump | grep -c "${opts[@]}" -- "$pattern" || true)
  in_bytes=$(for file in $machos; do LC_ALL=C grep -a -o "${opts[@]}" -- "$pattern" "$file" || true; done | wc -l | tr -d ' ')
  in_sources=$(print -r -- $release_code | grep -c "${opts[@]}" -- $'\t.*('"$pattern)" || true)
  printf '  %-22s %8s %10s %8s\n' "$name" "$in_strings" "$in_bytes" "$in_sources"
  if (( in_strings + in_bytes + in_sources > 0 )); then
    fail "$name found:"
    { print -r -- $dump | grep "${opts[@]}" -- "$pattern" || true
      for file in $machos; do
        LC_ALL=C grep -a -o "${opts[@]}" -- "[[:alnum:]_$. -]{0,40}($pattern)[[:alnum:]_$. -]{0,40}" "$file" || true
      done
      print -r -- $release_code | grep "${opts[@]}" -- $'\t.*('"$pattern)" || true
    } | sort -u | sed -n '1,8s/^/    /p' >&2
  fi
done

roots=$(print -r -- $release_code | grep '^Sources/HousekeepingCore/Roots.swift:' || true)
if ! print -r -- $roots | grep -qF 'public static func fromEnvironment() -> Roots { .system }'; then
  fail "the release Roots.fromEnvironment() must be '{ .system }' (Sources/HousekeepingCore/Roots.swift)"
elif print -r -- $roots | grep -qE 'HK_ROOT|environment\['; then
  fail "release code in Roots.swift reads the environment:"
  print -r -- $roots | grep -E 'HK_ROOT|environment\[' >&2
fi
print "  Roots.fromEnvironment  release build: { .system }, never reads HK_ROOT"

if (( failed )); then
  print -u2 "Release gate FAILED: $APP contains development code. Build releases with scripts/bundle.sh only."
  exit 1
fi
print "Release gate passed: no development or simulation code in $APP."
