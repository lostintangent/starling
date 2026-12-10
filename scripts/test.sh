#!/bin/sh
# Builds StarlingTests alone, without the benchmarks, and runs them through Swift Testing's helper directly, which
# starts in a twentieth of a second where `swift test` takes a second and a half. `--skip-build` runs what's built,
# by SwiftPM's Swift Build or, as CI builds them, by its native build system.
# Other arguments go to Swift Testing, such as `--filter ListTests`. SCRATCH_PATH picks the build folder, and
# SWIFT_BUILD_FLAGS adds to the build's.
set -eu
cd "$(dirname "$0")/.."
scratch=${SCRATCH_PATH:-.build}
developer=${DEVELOPER_DIR:-$(xcode-select -p)}
if [ "${1:-}" = --skip-build ]; then
    shift
else
    # shellcheck disable=SC2086
    swift build --target StarlingTests --scratch-path "$scratch" --quiet ${SWIFT_BUILD_FLAGS:-}
fi

helper=$developer/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper
tests=$scratch/out/Products/Debug/StarlingTests.xctest/Contents/MacOS/StarlingTests
native=$scratch/debug/StarlingPackageTests.xctest/Contents/MacOS/StarlingPackageTests
if [ ! -f "$tests" ] && [ -f "$native" ]; then tests=$native; fi
platform=$developer/Platforms/MacOSX.platform/Developer
# Where a toolchain keeps either somewhere else, `swift test` finds them itself.
if [ ! -x "$helper" ] || [ ! -f "$tests" ]; then
    exec swift test --skip-build --scratch-path "$scratch" "$@"
fi
DYLD_FRAMEWORK_PATH=$platform/Library/Frameworks DYLD_LIBRARY_PATH=$platform/usr/lib \
    exec "$helper" --test-bundle-path "$tests" --testing-library swift-testing "$@"
