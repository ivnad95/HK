# Shared release architecture gate for the built app and the mounted DMG.
require_universal_macho() {
  emulate -L zsh
  local binary=$1 architectures arch
  local IFS=$' \t\n'
  local -i has_arm64=0 has_x86_64=0

  if ! architectures=$(lipo -archs "$binary"); then
    print -u2 -- "Could not inspect architectures in $binary (lipo -archs failed)"
    return 1
  fi

  for arch in ${=architectures}; do
    case "$arch" in
      arm64) has_arm64=1 ;;
      x86_64) has_x86_64=1 ;;
    esac
  done

  if (( !has_arm64 || !has_x86_64 )); then
    print -u2 -- "Expected arm64 and x86_64 in $binary; found: ${architectures:-none}"
    return 1
  fi
}
