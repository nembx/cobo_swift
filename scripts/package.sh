#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
derived="${DERIVED_DATA_PATH:-$root/build/native-release}"
products="$derived/Build/Products/Release-iphoneos"
number="${BUILD_NUMBER:-1}"
if ! [[ "$number" =~ ^[1-9][0-9]*$ ]]; then
  printf 'BUILD_NUMBER must be a positive integer\n' >&2
  exit 2
fi

xcodebuild -quiet -project "$root/CoboNative.xcodeproj" -scheme CoboNative \
  -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$number" DEBUG_INFORMATION_FORMAT=dwarf-with-dsym build
stage="$(mktemp -d "${TMPDIR:-/tmp}/cobo-ipa.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$root/dist" "$stage/Payload"
ditto "$products/CoboNative.app" "$stage/Payload/CoboNative.app"
ditto -c -k --norsrc --keepParent "$stage/Payload" "$stage/CoboNative-unsigned.ipa"
ditto -c -k --norsrc --keepParent "$products/CoboNative.app.dSYM" "$stage/CoboNative.dSYM.zip"
(
  cd "$stage"
  unzip -tq CoboNative-unsigned.ipa
  unzip -tq CoboNative.dSYM.zip
  shasum -a 256 CoboNative-unsigned.ipa CoboNative.dSYM.zip > SHA256SUMS
  mv CoboNative-unsigned.ipa CoboNative.dSYM.zip SHA256SUMS "$root/dist/"
)
printf 'Release files: %s/dist/\n' "$root"
