#!/usr/bin/env bash
set -euo pipefail

source_app="${1:?Usage: package-ios-deb.sh APP VERSION OUTPUT_DIR}"
version="${2:?Missing release version}"
output="${3:?Missing output directory}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]]; then
  echo "Invalid release version: $version" >&2
  exit 1
fi
# Debian sorts a tilde prerelease before the corresponding stable version.
deb_version="$version"
if [[ "$version" == *-* ]]; then
  deb_version="${version%%-*}~${version#*-}"
fi

plist="$source_app/Info.plist"
bundle_id="$(plutil -extract CFBundleIdentifier raw -o - "$plist")"
executable="$(plutil -extract CFBundleExecutable raw -o - "$plist")"
minimum_os="$(plutil -extract MinimumOSVersion raw -o - "$plist")"
[[ "$bundle_id" =~ ^[A-Za-z0-9]+(\.[A-Za-z0-9-]+)+$ ]]
[[ "$executable" =~ ^[A-Za-z0-9_-]+$ ]]
[[ "$minimum_os" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]
test -x "$source_app/$executable"
test ! -e "$source_app/embedded.mobileprovision"
lipo "$source_app/$executable" -verify_arch arm64

stage="$(mktemp -d "${TMPDIR:-/tmp}/moe-deb.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
signed_app="$stage/MoeMemos.app"
ditto "$source_app" "$signed_app"

# Use the bundle's own identifier for app-local Keychain storage.
entitlements="$stage/Entitlements.plist"
tool_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cp "$tool_dir/ios-deb-entitlements.plist" "$entitlements"
plutil -insert application-identifier -string "$bundle_id" "$entitlements"

if [[ -d "$signed_app/Frameworks" ]]; then
  find "$signed_app/Frameworks" -depth \
    \( -type d -name '*.framework' -o -type f -name '*.dylib' \) -print0 > "$stage/frameworks"
  while IFS= read -r -d '' dependency; do
    codesign --force --sign - --timestamp=none "$dependency"
  done < "$stage/frameworks"
fi
codesign --force --sign - --timestamp=none --generate-entitlement-der \
  --entitlements "$entitlements" "$signed_app"
codesign --verify --deep --strict "$signed_app"
# dpkg installs this copy as root, but iOS runs Moe Memos as mobile.
chmod -R a+rX "$signed_app"

package_deb() {
  local scheme="$1" arch="$2" prefix="$3"
  local root="$stage/$scheme"
  local app_path="$prefix/Applications/MoeMemos.app"
  local deb="$output/moe-memos-ios-$scheme.deb"
  mkdir -p "$root/DEBIAN" "$root$prefix/Applications"
  ditto "$signed_app" "$root$app_path"
  cat > "$root/DEBIAN/control" <<EOF
Package: me.mudkip.moememos
Name: Moe Memos
Version: $deb_version
Architecture: $arch
Maintainer: Moe Memos maintainers
Section: Applications
Priority: optional
Depends: firmware (>= $minimum_os), uikittools | uikittools-ng
Description: Personal notebook for local use and self-hosted Memos
Homepage: https://github.com/bluarry/MoeMemosAndroid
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
  dpkg-deb -c "$deb" > "$stage/$scheme.contents"
  grep -Fq ".$app_path/$executable" "$stage/$scheme.contents"
}

mkdir -p "$output"
package_deb rootless iphoneos-arm64 /var/jb
package_deb rootful iphoneos-arm ''
