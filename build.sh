#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ $(uname -m) == arm64 ]] || { echo 'Build on an Apple Silicon Mac.' >&2; exit 1; }
# 1 requests notarization. The preview uses an explicit ad-hoc identity.
release=${GKSDUD_RELEASE:-0}
case "$release" in
    0|1) ;;
    preview) GKSDUD_SIGN_IDENTITY=- ;;
    *) echo 'Expected GKSDUD_RELEASE=0, 1 or preview' >&2; exit 1 ;;
esac
if [[ "$release" == 1 ]]; then
    : "${GKSDUD_SIGN_IDENTITY:?Set a Developer ID Application identity for release}"
    : "${GKSDUD_NOTARY_PROFILE:?Set a notarytool keychain profile for release}"
    security find-identity -v -p codesigning | grep 'Developer ID Application:' | grep -F -- "$GKSDUD_SIGN_IDENTITY" >/dev/null || {
        echo 'Release requires a valid Developer ID Application identity.' >&2; exit 1;
    }
fi
output_dir=${GKSDUD_OUTPUT_DIR:-"$PWD/outputs"}
if [[ "$release" == preview ]]; then output_dir="$output_dir/preview"; fi
mkdir -p "$output_dir"
stage=$(mktemp -d /private/tmp/gksdud-capslock.XXXXXX)
app="$stage/gksdud.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS" "$app/Contents/Helpers"
identity=${GKSDUD_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n -E 's/^ *[0-9]+\) ([0-9A-F]{40}) "Apple (Development|Distribution|Developer ID).*$/\1/p' | head -1)}
[[ -n "$identity" ]] || { echo 'Set GKSDUD_SIGN_IDENTITY to a persistent signing identity. Ad-hoc builds cannot reliably retain keyboard permissions.' >&2; exit 1; }
sign() {
    local timestamp=--timestamp=none
    if [[ "$release" == 1 ]]; then timestamp=--timestamp; fi
    codesign --force --sign "$identity" "$timestamp" --options runtime --identifier "$2" "$1"
}
common=(-swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$stage/modules" -import-objc-header Bridge.h)
core=(Sources/InputHotKey.swift Sources/KeyboardMapping.swift Sources/HIDKeyboard.swift Sources/InputShortcut.swift Sources/InputSources.swift Sources/SourceSelection.swift Sources/SwitchEngine.swift Sources/PermissionWindow.swift Sources/LegacyCleanup.swift)
swiftc "${common[@]}" -O Helper/main.swift -framework Carbon -o "$app/Contents/Helpers/SwitchSource"
sign "$app/Contents/Helpers/SwitchSource" io.gksdud.inputswitch.source
swiftc "${common[@]}" -Onone "${core[@]}" Tests/main.swift -framework AppKit -framework Carbon -framework IOKit -o "$stage/tests"
"$stage/tests" "$app/Contents/Helpers/SwitchSource" "$stage/previews"
swiftc "${common[@]}" -O "${core[@]}" Sources/AppDelegate.swift Sources/main.swift -framework AppKit -framework Carbon -framework IOKit -framework ServiceManagement -o "$app/Contents/MacOS/gksdud"
xcrun actool "$PWD/AppIcon.icon" --compile "$resources" --platform macosx --minimum-deployment-target 13.0 --app-icon AppIcon --output-partial-info-plist "$stage/icon-info.plist"
cp Info.plist "$app/Contents/Info.plist"
cp LICENSE "$resources/LICENSE"
sign "$app" io.gksdud.inputswitch
codesign --verify --deep --strict "$app"
[[ $(lipo -archs "$app/Contents/MacOS/gksdud") == arm64 ]]
[[ $(lipo -archs "$app/Contents/Helpers/SwitchSource") == arm64 ]]
if [[ "$release" == 1 ]]; then
    ditto -c -k --keepParent "$app" "$stage/notarize.zip"
    xcrun notarytool submit "$stage/notarize.zip" --keychain-profile "$GKSDUD_NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    spctl --assess --type execute --verbose=2 "$app"
fi
# The installer keeps Finder's normal drag-to-Applications interaction.
swiftc -module-cache-path "$stage/modules" DiskImage.swift -o "$stage/disk-image"
mkdir "$stage/image"
ditto "$app" "$stage/image/gksdud.app"
ln -s /Applications "$stage/image/Applications"
"$stage/disk-image" background "$stage/image/.background.tiff"
cp "$resources/AppIcon.icns" "$stage/image/.VolumeIcon.icns"
chflags hidden "$stage/image/.background.tiff" "$stage/image/.VolumeIcon.icns"
image="$stage/layout.dmg"
hdiutil create -quiet -ov -volname gksdud -srcfolder "$stage/image" -fs HFS+ -format UDRW -size 32m "$image"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$stage/volume" "$image"
trap 'hdiutil detach -quiet "$stage/volume" || true' EXIT
"$stage/disk-image" layout "$stage/volume"
hdiutil detach -quiet "$stage/volume"
trap - EXIT
hdiutil convert -quiet -ov "$image" -format UDZO -o "$stage/gksdud-apple-silicon.dmg"
sign "$stage/gksdud-apple-silicon.dmg" io.gksdud.inputswitch.dmg
if [[ "$release" == 1 ]]; then
    xcrun notarytool submit "$stage/gksdud-apple-silicon.dmg" --keychain-profile "$GKSDUD_NOTARY_PROFILE" --wait
    xcrun stapler staple "$stage/gksdud-apple-silicon.dmg"
    xcrun stapler validate "$stage/gksdud-apple-silicon.dmg"
fi
hdiutil verify "$stage/gksdud-apple-silicon.dmg"
cp "$stage/gksdud-apple-silicon.dmg" "$output_dir/"
cp "$stage/previews/"*.png "$output_dir/"
echo "Built app: $app"
echo "Installer: $output_dir/gksdud-apple-silicon.dmg"
