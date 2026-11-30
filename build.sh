#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ $(uname -m) == arm64 ]] || { echo 'Build on an Apple Silicon Mac.' >&2; exit 1; }
output_dir=${GKSDUD_OUTPUT_DIR:-"$PWD/outputs"}
mkdir -p "$output_dir"
stage=$(mktemp -d /private/tmp/gksdud-capslock.XXXXXX)
app="$stage/gksdud.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS" "$app/Contents/Helpers"
identity=${GKSDUD_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n -E 's/^ *[0-9]+\) ([0-9A-F]{40}) "Apple (Development|Distribution|Developer ID).*$/\1/p' | head -1)}
[[ -n "$identity" ]] || { echo 'Set GKSDUD_SIGN_IDENTITY to a persistent signing identity. Ad-hoc builds cannot reliably retain keyboard permissions.' >&2; exit 1; }
sign() { codesign --force --sign "$identity" --timestamp=none --options runtime --identifier "$2" "$1"; }
common=(-swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$stage/modules" -import-objc-header Bridge.h)
core=(Sources/KeyboardMapping.swift Sources/HIDKeyboard.swift Sources/InputShortcut.swift Sources/InputSources.swift Sources/SourceSelection.swift Sources/SwitchEngine.swift Sources/PermissionWindow.swift Sources/LegacyCleanup.swift)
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
hdiutil verify "$stage/gksdud-apple-silicon.dmg"
cp "$stage/gksdud-apple-silicon.dmg" "$output_dir/"
cp "$stage/previews/"*.png "$output_dir/"
echo "Built app: $app"
echo "Installer: $output_dir/gksdud-apple-silicon.dmg"
