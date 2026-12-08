#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build_dir="${MICA_BUILD_DIR:-$PWD/build}"
scratch_dir="${MICA_SCRATCH_PATH:-$build_dir/swift}"
export CLANG_MODULE_CACHE_PATH="$build_dir/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$build_dir/module-cache"
export SWIFTTERM_BUILD_COMMIT=ba62617605c2354a371cdab7afaa86eb4908a006
export SWIFTTERM_BUILD_DIRTY=false
swift build --scratch-path "$scratch_dir" -c release --disable-sandbox
binary_dir=$(swift build --scratch-path "$scratch_dir" -c release --show-bin-path --disable-sandbox)
app_path="${MICA_APP_PATH:-$PWD/../Mica.app}"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$binary_dir/Mica" "$app_path/Contents/MacOS/Mica"
cp Resources/Info.plist "$app_path/Contents/Info.plist"
ditto "$binary_dir/Mica_Mica.bundle" "$app_path/Contents/Resources/Mica_Mica.bundle"
cp Vendor/SwiftTerm/LICENSE "$app_path/Contents/Resources/SwiftTerm-LICENSE.txt"
cp Vendor/SwiftTerm/UPSTREAM.md "$app_path/Contents/Resources/SwiftTerm-UPSTREAM.md"
mkdir -p "$build_dir/Mica.iconset"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        suffix=""
        if (( scale == 2 )); then suffix="@2x"; fi
        sips -z "$pixels" "$pixels" Resources/Mica.png --out "$build_dir/Mica.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$build_dir/Mica.iconset" -o "$app_path/Contents/Resources/Mica.icns"
if [[ -n "${MICA_SIGNING_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$MICA_SIGNING_IDENTITY" "$app_path"
else
    codesign --force --sign - "$app_path"
fi
print "Built: $app_path"
