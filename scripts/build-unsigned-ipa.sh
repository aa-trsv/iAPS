#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

out="$PWD/unsigned-output"
mkdir -p "$out"
work=$(mktemp -d "${TMPDIR:-/tmp}/iaps-unsigned.XXXXXX")
trap 'rm -rf "$work"' EXIT

xcodebuild -workspace FreeAPS.xcworkspace \
  -scheme FreeAPSWorkspace -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$work/dd" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" build 2>&1 | tee "$out/build.log"

app="$work/dd/Build/Products/Release-iphoneos/FreeAPS.app"
test -x "$app/FreeAPS"
for kit in AidexKit AidexKitUI AidexPlugin \
           OttaiKit OttaiKitUI OttaiPlugin; do
  test -s "$app/Frameworks/$kit.framework/$kit" || {
    echo "Missing framework: $kit" >&2
    exit 1
  }
done
mkdir "$work/Payload"
ditto "$app" "$work/Payload/FreeAPS.app"
(cd "$work" && zip -qry iAPS-unsigned.ipa Payload)
mv "$work/iAPS-unsigned.ipa" "$out/iAPS-unsigned.ipa"
