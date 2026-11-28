# M8 Shortcuts: App Intents metadata (sourced by scripts/lib/bundle-app.zsh after the app's build; uses $APP, $BIN_DIR,
# $EXECUTABLE). The Swift module keeps the internal name `Housekeeping`; the binary is Contents/MacOS/Housekeeper.
#
# Shortcuts finds an app's actions through Contents/Resources/Metadata.appintents, which Xcode makes
# and SwiftPM doesn't. SwiftPM's default build system (Swift Build) already leaves what Xcode's two
# App Intents steps read next to the objects: the compiler's const values for the App Intents
# protocols (*.swiftconstvalues), the source-file list and the linker's dependency info. This runs
# those two steps on them, as an Xcode build would, so there is no second build and no extra flag:
#   1. appintentsmetadataprocessor   → Metadata.appintents/{extract.actionsdata, version.json}
#   2. appintentsnltrainingprocessor → the App Shortcuts phrase assets (Metadata.appintents/nlu, …)
# Anything missing skips the step with a warning: the app still works, Shortcuts just can't list it.
() {
  local module=Housekeeping work=build/.appintents
  local objects=${BIN_DIR:h:h}/Intermediates.noindex/$module.build/Release/$module-p.build/Objects-normal/$(uname -m)
  local resources=$APP/Contents/Resources plist=$APP/Contents/Info.plist
  local metadata=$resources/Metadata.appintents
  local skip="warning: App Intents metadata skipped"

  if [[ ! -f $objects/$module.SwiftFileList || ! -f $objects/${module}_dependency_info.dat ]]; then
    print -u2 "$skip: no Swift Build intermediates in $objects (SwiftPM's native build system emits no const values)"
    return 0
  fi
  local -a constvals=($objects/*.swiftconstvalues(N))
  if (( ${#constvals} == 0 )); then print -u2 "$skip: no *.swiftconstvalues in $objects"; return 0; fi
  local processor trainer
  if ! processor=$(xcrun --find appintentsmetadataprocessor 2>/dev/null) \
     || ! trainer=$(xcrun --find appintentsnltrainingprocessor 2>/dev/null); then
    print -u2 "$skip: the App Intents tools come with Xcode (not the Command Line Tools alone)"
    return 0
  fi

  rm -rf $work $metadata   # previous scratch output and this bundle's copy only
  mkdir -p $work
  print -l -- $constvals > $work/const-values.list
  : > $work/no-dependencies.list   # no frameworks of ours carry App Intents
  local bundle_id min_os xcode_build toolchain sdk
  bundle_id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" $plist)
  min_os=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" $plist)
  xcode_build=$(/usr/libexec/PlistBuddy -c "Print :ProductBuildVersion" "$(xcode-select -p)/../version.plist" 2>/dev/null \
                || xcodebuild -version | awk '/Build version/ { print $3 }')
  toolchain=${$(xcrun --find swift):h:h:h}
  sdk=$(xcrun --sdk macosx --show-sdk-path)

  if ! $processor --toolchain-dir $toolchain --module-name $module --sdk-root $sdk --xcode-version $xcode_build \
      --platform-family macOS --deployment-target $min_os --bundle-identifier $bundle_id --output $resources \
      --target-triple $(uname -m)-apple-macos$min_os --binary-file $APP/Contents/MacOS/$EXECUTABLE \
      --dependency-file $objects/${module}_dependency_info.dat --stringsdata-file $work/ExtractedAppShortcutsMetadata.stringsdata \
      --source-file-list $objects/$module.SwiftFileList --swift-const-vals-list $work/const-values.list \
      --metadata-file-list $work/no-dependencies.list --static-metadata-file-list $work/no-dependencies.list \
      --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization >$work/metadata.log 2>&1; then
    rm -rf $metadata
    print -u2 "$skip: appintentsmetadataprocessor failed (log: $work/metadata.log)"
    return 0
  fi
  # Every action must be there, or nothing ships (a partial list would be confusing in Shortcuts).
  local action
  for action in UninstallAppIntent RunSmartCareIntent FreeSpaceIntent; do
    if ! plutil -extract actions.$action.identifier raw -o - $metadata/extract.actionsdata >/dev/null 2>&1; then
      rm -rf $metadata
      print -u2 "$skip: $action is missing from extract.actionsdata (log: $work/metadata.log)"
      return 0
    fi
  done

  if ! $trainer --infoplist-path $plist --temp-dir-path $work/ssu --bundle-id $bundle_id --product-path $resources \
      --extracted-metadata-path $metadata --metadata-file-list $work/no-dependencies.list \
      --archive-ssu-assets --deployment-postprocessing >$work/nltraining.log 2>&1; then
    print -u2 "warning: App Shortcuts phrases skipped: appintentsnltrainingprocessor failed (log: $work/nltraining.log)"
  fi
  local actions shortcuts
  actions=$(plutil -extract actions raw -o - $metadata/extract.actionsdata | sort | tr '\n' ' ')
  shortcuts=$(plutil -extract autoShortcuts raw -o - $metadata/extract.actionsdata)
  print "App Intents metadata: actions ${actions% }; $shortcuts App Shortcuts; $(ls $metadata | tr '\n' ' ')"
}
