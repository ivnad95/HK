# Sparkle 2.9.6 is linked through SwiftPM; ship the same framework inside the app, preserving symlinks and executables.
if [[ ! -d $BIN_DIR/Sparkle.framework ]]; then
  print -u2 "Sparkle: $BIN_DIR/Sparkle.framework is missing"
  return 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
otool -l "$APP/Contents/MacOS/$EXECUTABLE" | grep -qF "@executable_path/../Frameworks" || \
  install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/$EXECUTABLE"
print "Sparkle: Contents/Frameworks/Sparkle.framework (2.9.6, packaged locally)"
ditto Resources/Sparkle-LICENSE.txt "$APP/Contents/Resources/Sparkle-LICENSE.txt"
