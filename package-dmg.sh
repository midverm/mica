#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app_path="${MICA_APP_PATH:-$PWD/../Mica.app}"
dmg_path="${MICA_DMG_PATH:-$PWD/../Mica-macOS-AppleSilicon.dmg}"
build_dir="${MICA_BUILD_DIR:-$PWD/build}"
[[ -d "$app_path/Contents" ]] || { print -u2 'Build Mica.app with ./build.sh first.'; exit 1; }
codesign --verify --strict "$app_path"
if [[ -n "${MICA_NOTARY_PROFILE:-}" ]]; then
    [[ -n "${MICA_SIGNING_IDENTITY:-}" ]] || { print -u2 'Set MICA_SIGNING_IDENTITY to a Developer ID Application identity.'; exit 1; }
    app_signature=$(codesign --display --verbose=2 "$app_path" 2>&1)
    [[ "$app_signature" == *"Authority=Developer ID Application:"* ]] || {
        print -u2 'Rebuild Mica.app with MICA_SIGNING_IDENTITY before notarizing.'
        exit 1
    }
fi
mkdir -p "$build_dir"
staging_dir=$(mktemp -d "$build_dir/dmg.XXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
ditto "$app_path" "$staging_dir/Mica.app"
ln -s /Applications "$staging_dir/Applications"
hdiutil create -volname Mica -srcfolder "$staging_dir" -format UDZO -fs HFS+ -ov "$dmg_path"
if [[ -n "${MICA_SIGNING_IDENTITY:-}" ]]; then
    codesign --force --timestamp --sign "$MICA_SIGNING_IDENTITY" "$dmg_path"
fi
hdiutil verify "$dmg_path"
if [[ -n "${MICA_NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$dmg_path" --keychain-profile "$MICA_NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg_path"
    xcrun stapler validate "$dmg_path"
fi
print "Created: $dmg_path"
