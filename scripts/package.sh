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
ditto "$products/cobo_swift.app" "$stage/Payload/cobo_swift.app"
ditto -c -k --norsrc --keepParent "$stage/Payload" "$stage/cobo_swift-unsigned.ipa"
ditto -c -k --norsrc --keepParent "$products/cobo_swift.app.dSYM" "$stage/cobo_swift.dSYM.zip"
(
  cd "$stage"
  unzip -tq cobo_swift-unsigned.ipa
  unzip -tq cobo_swift.dSYM.zip
  shasum -a 256 cobo_swift-unsigned.ipa cobo_swift.dSYM.zip > SHA256SUMS
  mv cobo_swift-unsigned.ipa cobo_swift.dSYM.zip SHA256SUMS "$root/dist/"
)
printf 'Release files: %s/dist/\n' "$root"
