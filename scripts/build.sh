#!/bin/bash
# build.sh — Build DocCompressor: tests, release build, app bundle, ad-hoc signature.
# Run from the repository root: ./scripts/build.sh [options]
#
# Options:
#   --no-test      Skip the test run
#   --single-arch  Build for the host architecture only (quick local build;
#                  the default is a universal arm64 + x86_64 binary)
#   --install      Copy the app to /Applications after building
#   --open         Launch the app after building
#   --clean        Clean the build folder before building
#   --help         Show this help

set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="DocCompressor"
APP_BUNDLE="dist/$APP_NAME.app"

RUN_TESTS=true
UNIVERSAL=true
INSTALL=false
OPEN=false
CLEAN=false
ARCH_FLAGS=(--arch arm64 --arch x86_64)

while [[ $# -gt 0 ]]; do
	case "$1" in
		--no-test)     RUN_TESTS=false; shift ;;
		--single-arch) UNIVERSAL=false; ARCH_FLAGS=(); shift ;;
		--install)     INSTALL=true; shift ;;
		--open)        OPEN=true; shift ;;
		--clean)       CLEAN=true; shift ;;
		--help|-h)
			sed -n '2,11p' "$0"
			exit 0
			;;
		*) echo "Unknown option: $1 (try --help)" >&2; exit 1 ;;
	esac
done

if $CLEAN; then
	rm -rf .build dist
	swift package clean
	echo "Cleaned build directory"
fi

if $RUN_TESTS; then
	echo "== Running tests"
	swift test
fi

echo "== Building release (${UNIVERSAL:+universal arm64 + x86_64})"
# -Osize measured ~16 KB smaller than -O on the stripped binary with no
# noticeable difference in compression throughput.
swift build -c release -Xswiftc -Osize "${ARCH_FLAGS[@]}"

echo "== Locating the built binary"
# Multi-arch builds land in a toolchain-specific products directory (e.g.
# .build/apple/Products/Release on Xcode toolchains, .build/release on
# others). Ask SwiftPM first, then fall back to the known candidates.
BIN_DIR=""
if bin_dir=$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path 2>/dev/null); then
	BIN_DIR="$bin_dir"
fi
BINARY="$BIN_DIR/$APP_NAME"
if [[ ! -f "$BINARY" ]]; then
	for candidate in ".build/release/$APP_NAME" ".build/apple/Products/Release/$APP_NAME" ".build/out/Products/Release/$APP_NAME"; do
		if [[ -f "$candidate" ]]; then
			BINARY="$candidate"
			break
		fi
	done
fi
if [[ ! -f "$BINARY" ]]; then
	echo "Build failed — $APP_NAME binary not found (looked in '$BIN_DIR' and the usual products directories)" >&2
	exit 1
fi
echo "Binary: $BINARY"

echo "== Architecture check"
HOST_ARCH=$(uname -m)
if $UNIVERSAL; then
	expected="arm64 x86_64"
else
	expected="$HOST_ARCH"
fi
# Normalise "Architectures in the fat file: X are: a b" (or the thin-file
# variant "Non-fat file: X is architecture: a") to "a b" in sorted order.
normalize_archs() {
	sed -E 's/.*(are|is architecture): //' | tr ' ' '\n' | sed '/^$/d' | sort | tr '\n' ' ' | sed 's/ $//'
}
actual=$(lipo -info "$BINARY" | normalize_archs)
expected=$(printf '%s' "$expected" | normalize_archs)
if [[ "$actual" != "$expected" ]]; then
	echo "Unexpected architecture set: got [$actual], expected [$expected]" >&2
	exit 1
fi
echo "Architectures: $actual"

echo "== Assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BINARY" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
# Drop the symbol table before signing; roughly halves the executable size.
strip "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"

# Resources/AppIcon.icns is generated from Resources/AppIcon.svg and stays out
# of the repo, so regenerate it when missing.
if [[ ! -f Resources/AppIcon.icns ]]; then
	scripts/make-icon-from-svg.sh
fi
cp Resources/AppIcon.icns "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

echo "== Signing (ad-hoc)"
codesign --force --sign - "$APP_BUNDLE"

echo "== Bundle checks"
codesign --verify --deep "$APP_BUNDLE"
plutil -lint "$APP_BUNDLE/Contents/Info.plist"

echo "Done: $APP_BUNDLE ($(du -sk "$APP_BUNDLE" | cut -f1) KB)"

if $INSTALL; then
	cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
	/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$APP_NAME.app"
	echo "Installed to /Applications/$APP_NAME.app"
fi

if $OPEN; then
	open "$APP_BUNDLE"
fi
