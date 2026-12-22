#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -n "${FLUTTER_ROOT:-}" ]]; then
  export PATH="$FLUTTER_ROOT/bin:$PATH"
fi
if ! command -v flutter >/dev/null; then
  echo '请将 Flutter 加入 PATH，或指定 FLUTTER_ROOT。' >&2
  exit 1
fi
[[ -f secrets.json ]] || { echo '缺少本机 secrets.json 配置。' >&2; exit 1; }
if [[ "${1:-}" != --no-pub ]]; then flutter pub get; fi
root=$(python3 - <<'PY'
import json,pathlib,urllib.parse
p=next(p for p in json.load(open('.dart_tool/package_config.json'))['packages'] if p['name']=='flutter')
print(pathlib.Path(urllib.parse.unquote(urllib.parse.urlparse(p['rootUri']).path)).parents[1])
PY
)
plugin=$(python3 - <<'PY'
import json,urllib.parse
p=next(p for p in json.load(open('.dart_tool/package_config.json'))['packages'] if p['name']=='shared_preferences_foundation')
print(urllib.parse.unquote(urllib.parse.urlparse(p['rootUri']).path))
PY
)
engine="$root/bin/cache/artifacts/engine/darwin-x64/FlutterMacOS.xcframework/macos-arm64_x86_64"
if [[ ! -d "$engine" ]]; then flutter precache --macos; fi
stage="build/macos-preview"
mkdir -p "$stage"
bundleDir=$(mktemp -d "$stage/bundle.XXXXXX")
app="$bundleDir/随行公交.app"
out="$app/Contents"
mkdir -p "$out"/{MacOS,Frameworks,Resources} dist
flutter build bundle --debug --target-platform=darwin --no-pub --dart-define-from-file=secrets.json --asset-dir="$out/Resources/flutter_assets"
cp tool/mac/Info.plist "$out/"
ditto "$engine/FlutterMacOS.framework" "$out/Frameworks/FlutterMacOS.framework"
icons="$stage/AppIcon.iconset"
mkdir -p "$icons"
image=ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$image" --out "$icons/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size*2))" "$((size*2))" "$image" --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$out/Resources/AppIcon.icns"
geo=$(python3 - <<'GEO'
import json,urllib.parse
p=next(p for p in json.load(open('.dart_tool/package_config.json'))['packages'] if p['name']=='geolocator_apple')
print(urllib.parse.unquote(urllib.parse.urlparse(p['rootUri']).path))
GEO
)
geo="$geo/darwin/geolocator_apple/Sources/geolocator_apple"
mkdir -p "$stage/location"
objects=()
for source in "$geo"/*.m "$geo"/{Handlers,Constants,Utils}/*.m; do
  object="$stage/location/$(basename "$source" .m).o"
  xcrun clang -target "$(uname -m)-apple-macosx12.0" -fobjc-arc -fmodules -fmodules-cache-path="$stage/swift-cache" -F "$engine" -I "$geo/include" -c "$source" -o "$object"
  objects+=("$object")
done
package_path() {
  python3 - "$1" <<'PYTHON'
import sys,json,urllib.parse
p=next(p for p in json.load(open('.dart_tool/package_config.json'))['packages'] if p['name']==sys.argv[1])
print(urllib.parse.unquote(urllib.parse.urlparse(p['rootUri']).path))
PYTHON
}
launcher="$(package_path url_launcher_macos)/macos/url_launcher_macos/Sources/url_launcher_macos"
xcrun swiftc -swift-version 5 -module-cache-path "$stage/swift-cache" -target "$(uname -m)-apple-macosx12.0" -F "$engine" -emit-module -emit-library -static -module-name url_launcher_macos -emit-module-path "$stage/url_launcher_macos.swiftmodule" "$launcher"/*.swift -o "$stage/liburl_launcher_macos.a"
xcrun swiftc -swift-version 5 -module-cache-path "$stage/swift-cache" -target "$(uname -m)-apple-macosx12.0" -F "$engine" -framework FlutterMacOS -framework Cocoa -framework CoreLocation -import-objc-header "$geo/include/geolocator_apple/GeolocatorPlugin.h" "${objects[@]}" \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -I "$stage" -L "$stage" -lurl_launcher_macos tool/mac/main.swift "$plugin"/darwin/shared_preferences_foundation/Sources/shared_preferences_foundation/*.swift \
  -o "$out/MacOS/FindABus"
# Sign the nested engine before sealing the application bundle.
codesign --force --sign - "$out/Frameworks/FlutterMacOS.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
target="dist/随行公交.app"
if [[ -d "$target" ]]; then mv "$target" "$bundleDir/previous.app"; fi
if ! mv "$app" "$target"; then
  if [[ -d "$bundleDir/previous.app" ]]; then mv "$bundleDir/previous.app" "$target"; fi
  exit 1
fi
codesign --verify --deep --strict "$target"
