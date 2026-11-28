#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
expected_build="${1:?Usage: bash scripts/release-notes.sh BUILD_NUMBER [PREVIOUS_COMMIT]}"
previous="${2:-}"
plist="$(mktemp)"
trap 'rm -f "$plist"' EXIT
unzip -p dist/cobo_swift-unsigned.ipa Payload/cobo_swift.app/Info.plist > "$plist"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
build=$(plutil -extract CFBundleVersion raw -o - "$plist")
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" == "$expected_build" ]]; then
  printf 'Unexpected IPA version: %s (Build %s); expected x.y.z (Build %s)\n' "$version" "$build" "$expected_build" >&2
  exit 1
fi

notes="docs/releases/$version.md"
if ! grep -q '[^[:space:]]' "$notes"; then
  printf 'Missing release notes for %s: %s\n' "$version" "$notes" >&2
  exit 1
fi
{
  cat "$notes"
  if [[ "$previous" =~ ^[0-9a-f]{40}$ ]] && git merge-base --is-ancestor "$previous" HEAD 2>/dev/null && [[ "$previous" != "$(git rev-parse HEAD)" ]]; then
    printf '\n## 本次推送的提交\n\n'
    git log --reverse --format='- %s (`%h`)' "$previous..HEAD"
  fi
  printf '\n---\n\niOS 17+ · 版本 %s · Build %s · 提交 `%s`\n\n' "$version" "$build" "$(git rev-parse --short HEAD)"
  printf '%s\n' 'IPA 未签名，需自行签名安装。dSYM 用于解析崩溃日志，SHA256SUMS 用于校验下载。'
} > dist/RELEASE_NOTES.md
printf '%s\n' "$version"
