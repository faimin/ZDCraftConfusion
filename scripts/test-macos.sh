#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
arch=${1:-$(uname -m)}
case "$arch" in
  arm64|x86_64) ;;
  *) echo "Unsupported macOS architecture: $arch" >&2; exit 64 ;;
esac

developer=$(xcode-select --print-path)
platform="$developer/Platforms/MacOSX.platform/Developer"
tools="$root/.build/macos-tests/$arch/tools"
mkdir -p "$tools"
runner="$tools/confution-test-runner"
xcrun --sdk macosx clang -Wall -Wextra -Werror -target "$arch-apple-macosx15.0" \
  "$root/scripts/macos-test-runner.c" -o "$runner"
codesign --force --sign - --identifier com.confution.tests.runner "$runner"
codesign --verify --strict "$runner"
lipo -verify_arch "$arch" "$runner"
python3 "$root/scripts/tests/test-macos-runner.py" "$runner" "$arch"

# Support both SwiftPM's combined test bundle and SwiftBuild's per-target
# bundles. An explicit build system is useful when reproducing another Xcode.
for package in "$root" "$root/app"; do
  scratch="$package/.build/macos-tests/$arch"
  options=(--package-path "$package" --arch "$arch" --scratch-path "$scratch"
    --cache-path "$package/.build/swift-cache" --disable-sandbox)
  if [[ -n "${SWIFT_BUILD_SYSTEM:-}" ]]; then
    options+=(--build-system "$SWIFT_BUILD_SYSTEM")
  fi
  echo "Building macOS tests: $package ($arch)"
  swift build --build-tests "${options[@]}"
  products=$(swift build --show-bin-path "${options[@]}")
  bundles=("$products"/*.xctest)
  if [[ ! -d "${bundles[0]}" ]]; then
    echo "No test bundles found in $products" >&2
    exit 1
  fi
  for bundle in "${bundles[@]}"; do
    executable="$bundle/Contents/MacOS/$(basename "$bundle" .xctest)"
    lipo -verify_arch "$arch" "$executable"
    echo "Running macOS tests: $executable ($arch)"
    # Test suites launch compilers, Git fixtures and CPU-heavy image operations.
    # Run independent tests serially so those workloads cannot consume one
    # another's process deadlines. Concurrency inside each test is preserved.
    env DYLD_FRAMEWORK_PATH="$platform/Library/Frameworks" \
      DYLD_LIBRARY_PATH="$platform/usr/lib" \
      "$runner" --test-bundle-path "$executable" \
        --testing-library swift-testing --no-parallel 2>&1 | tee "$scratch/$(basename "$bundle").log"
  done
done
