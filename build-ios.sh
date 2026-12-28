#!/bin/bash
# Run from a complete checkout on a Mac with Xcode selected.
set -euo pipefail
cd "$(dirname "$0")"
swift test
if [[ "${1:-}" == "--unsigned-ipa" ]]; then
  work="$(mktemp -d)"
  build="${GITHUB_RUN_NUMBER:-1}"
  [[ "$build" =~ ^[1-9][0-9]*$ ]]
  xcodebuild -project Forbrug.xcodeproj -scheme Forbrug -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$work/Build" \
    CURRENT_PROJECT_VERSION="$build" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
  mkdir -p "$work/Payload" dist
  ditto "$work/Build/Build/Products/Release-iphoneos/Forbrug.app" "$work/Payload/Forbrug.app"
  app="$work/Payload/Forbrug.app"
  test -x "$app/Forbrug"
  test -f "$app/Assets.car"
  test ! -e "$app/Connector.plist"
  test ! -e "$app/_CodeSignature"
  test ! -e "$app/embedded.mobileprovision"
  xcrun lipo -verify_arch arm64 "$app/Forbrug"
  test "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" = "$build"
  test "$(plutil -extract DTPlatformName raw "$app/Info.plist")" = iphoneos
  ditto -c -k --norsrc --keepParent "$work/Payload" "$work/Forbrug-unsigned.ipa"
  mv "$work/Forbrug-unsigned.ipa" dist/
  (cd dist && shasum -a 256 Forbrug-unsigned.ipa > SHA256SUMS)
  printf '%s\n' "${GITHUB_SHA:-local}" > dist/revision.txt
else
  xcodebuild -project Forbrug.xcodeproj -scheme Forbrug -configuration Debug \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
fi
