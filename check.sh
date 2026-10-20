#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build_dir="${MICA_BUILD_DIR:-$PWD/build}"
scratch_dir="${MICA_SCRATCH_PATH:-$build_dir/swift}"
export CLANG_MODULE_CACHE_PATH="$build_dir/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$build_dir/module-cache"
swift test --scratch-path "$scratch_dir" -c release --disable-sandbox
print 'For the native UI + PTY check, launch Mica.app with --smoke-test.'
print 'Its isolated report is written to /tmp/mica-smoke.json (or MICA_SMOKE_OUTPUT).'
