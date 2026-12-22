#!/bin/bash
# Run from a trusted checkout. Never print credentials or include them in git.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=xYuan20d/FindABus
store=android/app/findabus-release.keystore
for file in "$store" secrets.json amap.local.json; do
  test -s "$file" || { echo "缺少 $file" >&2; exit 1; }
  git check-ignore -q "$file" || { echo "$file 必须排除在 Git 之外" >&2; exit 1; }
done
python3 -c 'import json; cfg = {**json.load(open("secrets.json")), **json.load(open("amap.local.json"))}; assert all(cfg.get(k) for k in ("SIGN_KEY","DATA_KEY","AMAP_ANDROID_KEY")); print(json.dumps(cfg))' |
  gh secret set FINDABUS_CONFIG_JSON --repo "$repo"
base64 < "$store" | tr -d '\n' | gh secret set ANDROID_KEYSTORE_BASE64 --repo "$repo"
gh secret list --repo "$repo" --json name
