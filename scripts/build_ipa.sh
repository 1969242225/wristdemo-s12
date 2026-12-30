#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "Requires macOS with Xcode; use the GitHub Actions workflow." >&2
  exit 2
fi
command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen" >&2; exit 2; }
xcodebuild -version
xcodebuild -showsdks
xcodegen generate --spec project.yml

rm -rf build dist
mkdir -p build dist
# Device build, not a Simulator binary. Do not request any Apple ID or certificates in CI.
xcodebuild \
  -project WristDemo.xcodeproj \
  -scheme WristDemo \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  clean build | tee build/xcodebuild.log

app="$PWD/build/DerivedData/Build/Products/Release-iphoneos/WristDemo.app"
watch="$app/Watch/WristDemoWatch.app"
if [[ ! -d "$app" ]]; then
  echo "iPhone app was not built: $app" >&2; exit 1
fi
if [[ ! -d "$watch" ]]; then
  echo "Watch companion missing from iPhone bundle; not creating an unusable IPA." >&2
  find "$app" -type d -name '*.app' -print >&2
  exit 1
fi
xcrun vtool -show-build "$app/WristDemo"
xcrun vtool -show-build "$watch/WristDemoWatch"
xcrun vtool -show-build "$watch/PlugIns/WristAIComplication.appex/WristAIComplication"
mkdir -p build/staging/Payload
ditto "$app" "build/staging/Payload/WristDemo.app"
ditto -c -k --norsrc --keepParent build/staging/Payload dist/WristDemo-unsigned.ipa
python3 scripts/verify_ipa.py --require-widget dist/WristDemo-unsigned.ipa | tee dist/validation.txt
(cd dist && shasum -a 256 WristDemo-unsigned.ipa > SHA256SUMS.txt)
echo "Created: dist/WristDemo-unsigned.ipa"
