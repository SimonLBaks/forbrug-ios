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
  xcrun lipo "$app/Forbrug" -verify_arch arm64
  (cd "$work" && /usr/bin/zip -qrX Forbrug-unsigned.ipa Payload)
  python3 - "$work/Forbrug-unsigned.ipa" "$build" <<'PY'
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as ipa:
    info = plistlib.loads(ipa.read("Payload/Forbrug.app/Info.plist"))
    if info["CFBundleVersion"] != sys.argv[2] or info["DTPlatformName"] != "iphoneos":
        raise SystemExit("Incorrect build number or platform")
    if "fetch" not in info.get("UIBackgroundModes", []) or info.get("BGTaskSchedulerPermittedIdentifiers") != ["dk.personal.forbrug.ios.refresh"]:
        raise SystemExit("Bank refresh is missing from this build")
    if not info.get("NSFaceIDUsageDescription") or not info.get("NSMotionUsageDescription"):
        raise SystemExit("Missing privacy purpose strings")
    documents = info.get("CFBundleDocumentTypes", [])
    if (len(documents) != 1 or documents[0].get("LSItemContentTypes") != ["com.adobe.pdf"]
        or documents[0].get("CFBundleTypeRole") != "Viewer"
        or documents[0].get("LSHandlerRank") != "Alternate"
        or not info.get("LSSupportsOpeningDocumentsInPlace") or info.get("UIFileSharingEnabled")):
        raise SystemExit("Unexpected PDF import configuration")
    if ipa.testzip() is not None:
        raise SystemExit("Invalid device archive")
PY
  mv "$work/Forbrug-unsigned.ipa" dist/
  (cd dist && shasum -a 256 Forbrug-unsigned.ipa > SHA256SUMS)
  printf '%s\n' "${GITHUB_SHA:-local}" > dist/revision.txt
else
  xcodebuild -project Forbrug.xcodeproj -scheme Forbrug -configuration Debug \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
fi
