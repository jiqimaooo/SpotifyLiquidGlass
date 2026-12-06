#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_FILE="$ROOT_DIR/src/SpotifyLiquidGlass.m"
OUT_DIR="$ROOT_DIR/build"
OUT_FILE="$OUT_DIR/SpotifyLiquidGlass.dylib"

mkdir -p "$OUT_DIR"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "[构建] 使用 iOS SDK: $SDK"
echo "[构建] 源码路径: $SRC_FILE"

xcrun --sdk iphoneos clang \
  -arch arm64 \
  -isysroot "$SDK" \
  -miphoneos-version-min=16.0 \
  -dynamiclib \
  -fobjc-arc \
  -O2 \
  -Wall -Wextra -Wno-unused-parameter \
  -install_name "@rpath/SpotifyLiquidGlass.dylib" \
  -framework Foundation \
  -framework UIKit \
  -framework QuartzCore \
  -framework CoreGraphics \
  "$SRC_FILE" \
  -o "$OUT_FILE"

codesign --force --sign - "$OUT_FILE"

echo "[构建] 构建完成："
file "$OUT_FILE"
otool -L "$OUT_FILE"
ls -lh "$OUT_FILE"
