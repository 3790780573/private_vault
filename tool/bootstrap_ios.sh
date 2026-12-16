#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter 不在 PATH 中" >&2
  exit 1
fi
TMP="$(mktemp -d "${TMPDIR:-/tmp}/private_vault_scaffold.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
flutter create --platforms=ios --org com.yourname --project-name private_vault "$TMP"
cd "$ROOT"
while IFS= read -r -d '' file; do
  relative="${file#"$TMP/ios/"}"
  if [ ! -e "ios/$relative" ]; then
    mkdir -p "ios/$(dirname "$relative")"
    cp "$file" "ios/$relative"
  fi
done < <(find "$TMP/ios" -type f -print0)
