#!/usr/bin/env bash
set -euo pipefail

prepare_app() (
  local source_app="$1" output="$2"
  local plist="$source_app/Info.plist"
  local bundle_id executable minimum_os
  bundle_id="$(plutil -extract CFBundleIdentifier raw -o - "$plist")"
  executable="$(plutil -extract CFBundleExecutable raw -o - "$plist")"
  minimum_os="$(plutil -extract MinimumOSVersion raw -o - "$plist")"
  [[ "$bundle_id" =~ ^[A-Za-z0-9]+(\.[A-Za-z0-9-]+)+$ ]]
  [[ "$executable" =~ ^[A-Za-z0-9_-]+$ ]]
  [[ "$minimum_os" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]
  test -x "$source_app/$executable"
  test ! -e "$source_app/embedded.mobileprovision"
  lipo "$source_app/$executable" -verify_arch arm64

  local scratch signed_app entitlements tool_dir
  scratch="$(mktemp -d "${TMPDIR:-/tmp}/memos-deb-sign.XXXXXX")"
  trap 'rm -rf -- "$scratch"' EXIT
  mkdir -p "$output"
  signed_app="$output/MoeMemos.app"
  test ! -e "$signed_app"
  ditto "$source_app" "$signed_app"

  # Use the bundle's own identifier for app-local Keychain storage.
  entitlements="$scratch/Entitlements.plist"
  tool_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  cp "$tool_dir/ios-deb-entitlements.plist" "$entitlements"
  plutil -insert application-identifier -string "$bundle_id" "$entitlements"

  if [[ -d "$signed_app/Frameworks" ]]; then
    local dependency
    find "$signed_app/Frameworks" -depth \
      \( -type d -name '*.framework' -o -type f -name '*.dylib' \) -print0 > "$scratch/frameworks"
    while IFS= read -r -d '' dependency; do
      codesign --force --sign - --timestamp=none "$dependency"
    done < "$scratch/frameworks"
  fi
  codesign --force --sign - --timestamp=none --generate-entitlement-der \
    --entitlements "$entitlements" "$signed_app"
  codesign --verify --deep --strict "$signed_app"
  # dpkg installs this copy as root, but iOS runs Memos as mobile.
  chmod -R a+rX "$signed_app"
  printf '%s\n%s\n' "$executable" "$minimum_os" > "$output/bundle-info"
)

package_deb() (
  local prepared="$1" deb_version="$2" output="$3" scheme="$4" arch="$5" prefix="$6"
  local executable minimum_os
  { IFS= read -r executable; IFS= read -r minimum_os; } < "$prepared/bundle-info"
  [[ "$executable" =~ ^[A-Za-z0-9_-]+$ ]]
  [[ "$minimum_os" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]
  test -x "$prepared/MoeMemos.app/$executable"

  local stage root app_path deb
  stage="$(mktemp -d "${TMPDIR:-/tmp}/memos-deb.XXXXXX")"
  trap 'rm -rf -- "$stage"' EXIT
  root="$stage/package"
  app_path="$prefix/Applications/MoeMemos.app"
  deb="$output/moe-memos-ios-$scheme.deb"
  mkdir -p "$root/DEBIAN" "$root$prefix/Applications" "$output"
  cp -pPR "$prepared/MoeMemos.app" "$root$app_path"
  cat > "$root/DEBIAN/control" <<EOF
Package: me.mudkip.moememos
Name: Memos
Version: $deb_version
Architecture: $arch
Maintainer: Memos maintainers
Section: Applications
Priority: optional
Depends: firmware (>= $minimum_os), uikittools | uikittools-ng
Description: Personal notebook for local use and self-hosted Memos
Homepage: https://github.com/bluarry/MemosApp
EOF
  cat > "$root/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
if [ "\${1:-}" = configure ]; then
  PATH="$prefix/usr/bin:/usr/bin:/bin:\$PATH"
  uicache -p "$app_path"
fi
EOF
  cat > "$root/DEBIAN/prerm" <<EOF
#!/bin/sh
set -e
if [ "\${1:-}" = remove ]; then
  PATH="$prefix/usr/bin:/usr/bin:/bin:\$PATH"
  uicache -u "$app_path"
fi
EOF
  chmod 0755 "$root/DEBIAN/postinst" "$root/DEBIAN/prerm"
  sh -n "$root/DEBIAN/postinst"
  sh -n "$root/DEBIAN/prerm"
  COPYFILE_DISABLE=1 dpkg-deb -Zgzip --root-owner-group --build "$root" "$deb"
  test "$(dpkg-deb -f "$deb" Architecture)" = "$arch"
  test "$(dpkg-deb -f "$deb" Version)" = "$deb_version"
  dpkg-deb -c "$deb" > "$stage/contents"
  grep -Fq ".$app_path/$executable" "$stage/contents"
)

package_prepared_app() {
  local prepared="$1" version="$2" output="$3"
  local deb_version="$version"
  if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]]; then
    echo "Invalid release version: $version" >&2
    return 1
  fi
  # Debian sorts a tilde prerelease before the corresponding stable version.
  if [[ "$version" == *-* ]]; then
    deb_version="${version%%-*}~${version#*-}"
  fi
  package_deb "$prepared" "$deb_version" "$output" rootless iphoneos-arm64 /var/jb
  package_deb "$prepared" "$deb_version" "$output" rootful iphoneos-arm ''
}

case "${1:-}" in
  --prepare)
    prepare_app "${2:?Missing source app}" "${3:?Missing staging directory}"
    ;;
  --package)
    package_prepared_app "${2:?Missing staging directory}" "${3:?Missing release version}" "${4:?Missing output directory}"
    ;;
  *)
    source_app="${1:?Usage: package-ios-deb.sh APP VERSION OUTPUT_DIR}"
    version="${2:?Missing release version}"
    output="${3:?Missing output directory}"
    prepared="$(mktemp -d "${TMPDIR:-/tmp}/memos-deb-app.XXXXXX")"
    trap 'rm -rf -- "$prepared"' EXIT
    prepare_app "$source_app" "$prepared"
    package_prepared_app "$prepared" "$version" "$output"
    ;;
esac
