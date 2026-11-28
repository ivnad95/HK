# M8/M14 helper: the privileged helper and its launchd plist (sourced by scripts/lib/bundle-app.zsh after the app's build;
# uses $APP, $BIN_DIR and $SWIFT_BUILD, the flavour's build command). Nothing here registers, loads or runs the helper: that only happens when the user clicks Install in
# Settings › General (SMAppService) and approves it in System Settings › Login Items.
#   Contents/MacOS/HousekeepingHelper                     (BundleProgram)
#   Contents/Library/LaunchDaemons/<label>.plist          (SMAppService.daemon(plistName:))
# The label comes from the bundle ID being packaged, by the same rule as HelperIdentity (Core):
#   app.housekeeping.mac → app.housekeeping.helper,  app.housekeeping.mac.dev → app.housekeeping.helper.dev
# (internal names, kept when the product became Housekeeper: renaming them would orphan an installed helper).
# Resources/LaunchDaemons/app.housekeeping.helper.plist is the production plist for reference; tests check that this
# hook writes the same thing for app.housekeeping.mac.
# The helper is signed here, before bundle.sh signs the app, so the app's signature seals the signed helper. Its code
# identifier (app.housekeeping.helper, every flavour) comes from the Info.plist linked into the binary, so
# sign-release.sh's Developer ID re-signing keeps it too.

# housekeeping_helper_plist <bundle-id> <out.plist>: writes the on-demand daemon plist for that app flavour.
# Prints the label. Also used by HelperIdentityTests (sourced without $APP, so nothing is built).
housekeeping_helper_plist() {
  local bundle_id=$1 out=$2
  [[ $bundle_id =~ '^app\.housekeeping\.mac(\.[A-Za-z0-9-]+)*$' ]] \
    || { print -u2 "10-helper.sh: no helper for bundle ID '$bundle_id'"; return 1; }
  local label=app.housekeeping.helper${bundle_id#app.housekeeping.mac}
  rm -f -- $out   # the file this function writes, nothing else
  /usr/libexec/PlistBuddy \
    -c "Add :Label string $label" \
    -c "Add :BundleProgram string Contents/MacOS/HousekeepingHelper" \
    -c "Add :MachServices dict" \
    -c "Add :MachServices:$label bool true" \
    -c "Add :AssociatedBundleIdentifiers array" \
    -c "Add :AssociatedBundleIdentifiers:0 string $bundle_id" \
    $out >/dev/null
  plutil -lint -s $out
  print $label
}

if [[ -n ${APP:-} ]]; then () {
  local helper=$APP/Contents/MacOS/HousekeepingHelper
  local daemons=$APP/Contents/Library/LaunchDaemons
  local bundle_id label plist

  "${SWIFT_BUILD[@]:-swift build -c release}" --product HousekeepingHelper
  bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' $APP/Contents/Info.plist)
  mkdir -p $daemons
  label=$(housekeeping_helper_plist $bundle_id $daemons/.helper.plist) || return 1
  plist=$daemons/$label.plist
  mv $daemons/.helper.plist $plist
  cp $BIN_DIR/HousekeepingHelper $helper

  # The plist must start the helper from the bundle, on demand, under the app (HelperBundleLayout checks the same).
  [[ $(/usr/libexec/PlistBuddy -c 'Print :BundleProgram' $plist) == Contents/MacOS/HousekeepingHelper ]] \
    || { print -u2 "10-helper.sh: BundleProgram is wrong in $plist"; return 1; }
  [[ $(/usr/libexec/PlistBuddy -c "Print :MachServices:$label" $plist) == true ]] \
    || { print -u2 "10-helper.sh: MachServices is wrong in $plist"; return 1; }

  codesign --force --sign - --timestamp=none $helper
  local identifier
  identifier=$(codesign -dv $helper 2>&1 | awk -F= '/^Identifier=/ { print $2 }')
  [[ $identifier == app.housekeeping.helper ]] \
    || { print -u2 "10-helper.sh: helper signed as '$identifier', expected app.housekeeping.helper"; return 1; }
  print "Helper: ${helper#$APP/} ($(du -h $helper | cut -f1), signed as $identifier) and ${plist#$APP/} (for $bundle_id)"
}; fi
