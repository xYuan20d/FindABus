#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ -n "${FLUTTER_ROOT:-}" ]]; then
  export PATH="$FLUTTER_ROOT/bin:$PATH"
elif ! command -v flutter >/dev/null && [[ -f android/local.properties ]]; then
  sdk=$(sed -n 's/^flutter\.sdk=//p' android/local.properties | head -1)
  if [[ -n "$sdk" && -x "$sdk/bin/flutter" ]]; then
    export PATH="$sdk/bin:$PATH"
  fi
fi
if ! command -v flutter >/dev/null; then
  echo '请将 Flutter 加入 PATH 或指定 FLUTTER_ROOT。' >&2
  exit 1
fi
echo '正在回放模拟轨迹，不需要手机、定位权限或车来了密钥。'
if [[ ! -f .dart_tool/package_config.json ]]; then flutter pub get; fi
flutter test --no-pub --reporter expanded test/ride_test.dart
echo '下车提醒回放测试全部通过。'
