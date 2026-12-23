#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
mkdir -p build
work=$(mktemp -d "$PWD/build/ipa.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
xcodebuild -project Occtax.xcodeproj -scheme Occtax -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/DerivedData" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
app=build/DerivedData/Build/Products/Release-iphoneos/Occtax.app
test "$(plutil -extract DTPlatformName raw "$app/Info.plist")" = iphoneos
test ! -f "$app/embedded.mobileprovision"
lipo -verify_arch arm64 "$app/Occtax"
mkdir "$work/Payload"
ditto "$app" "$work/Payload/Occtax.app"
(cd "$work" && COPYFILE_DISABLE=1 /usr/bin/zip -qry Occtax.ipa Payload)
unzip -tq "$work/Occtax.ipa"
mv "$work/Occtax.ipa" build/Occtax.ipa
shasum -a 256 build/Occtax.ipa
