#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
web="$repo/flutter_app"
out="$repo/fnos/dist"
version="$(awk '/^version:/{split($2, fields, "+"); print fields[1]}' "$web/pubspec.yaml")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]]
manifest_version="${version%%-*}"
for command in go fnpack; do command -v "$command" >/dev/null; done

case "${1:-}" in
  "")
    for command in flutter dart; do command -v "$command" >/dev/null; done
    (
      cd "$web"
      flutter pub get --enforce-lockfile
      dart run sqflite_common_ffi_web:setup --force
      flutter build web --release --no-pub --no-web-resources-cdn --no-wasm-dry-run \
        --base-href=/app/moememos/ --dart-define=FNOS_GATEWAY=true
    )
    ;;
  --reuse-web) ;;
  *) echo "Usage: build-fpk.sh [--reuse-web]" >&2; exit 1 ;;
esac

for asset in index.html main.dart.js sqlite3.wasm sqflite_sw.js; do
  test -s "$web/build/web/$asset"
done
grep -Fq '<base href="/app/moememos/">' "$web/build/web/index.html"

stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$out"
for arch in amd64 arm64; do
  case "$arch" in amd64) platform=x86;; arm64) platform=arm;; esac
  pkg="$stage/$arch/moememos"
  mkdir -p "$pkg"
  cp -R "$repo/fnos/package/." "$pkg/"
  cp "$repo/LICENSE" "$pkg/LICENSE"
  cp -R "$web/build/web" "$pkg/app/web"
  sed -i -e "s/^version=.*/version=$manifest_version/" \
    -e "s/^platform=.*/platform=$platform/" "$pkg/manifest"
  chmod 0755 "$pkg"/cmd/*
  mkdir -p "$pkg/app/bin"
  GOOS=linux GOARCH="$arch" CGO_ENABLED=0 go build -trimpath -ldflags='-s -w' \
    -o "$pkg/app/bin/moememos" "$repo/fnos/server/main.go"
  (
    cd "$pkg"
    fnpack build
    packages=(*.fpk)
    [[ "${#packages[@]}" -eq 1 && -s "${packages[0]}" ]]
    cp "${packages[0]}" "$out/MoeMemos-$version-fnos-$platform.fpk"
  )
done

(
  cd "$out"
  sha256sum "MoeMemos-$version-fnos-x86.fpk" "MoeMemos-$version-fnos-arm.fpk" > SHA256SUMS.txt
  sha256sum -c SHA256SUMS.txt
)
