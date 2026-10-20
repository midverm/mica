#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app_path="${MICA_APP_PATH:-$PWD/../Mica.app}"
dmg_path="${MICA_DMG_PATH:-$PWD/../Mica-macOS-AppleSilicon.dmg}"
build_dir="${MICA_BUILD_DIR:-$PWD/build}"
[[ -d "$app_path/Contents" ]] || { print -u2 'Build Mica.app with ./build.sh first.'; exit 1; }
codesign --verify --strict "$app_path"
mkdir -p "$build_dir"
staging_dir=$(mktemp -d "$build_dir/dmg.XXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
ditto "$app_path" "$staging_dir/Mica.app"
ln -s /Applications "$staging_dir/Applications"
hdiutil create -volname Mica -srcfolder "$staging_dir" -format UDZO -fs HFS+ -ov "$dmg_path"
hdiutil verify "$dmg_path"
print "Created: $dmg_path"
