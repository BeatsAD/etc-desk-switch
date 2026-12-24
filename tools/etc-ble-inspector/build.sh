#!/bin/sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BUILD_DIR="${SCRIPT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/ETC 连通与信息读取.app"
OUT_BIN="${APP_BUNDLE}/Contents/MacOS/ETCInspector"

mkdir -p "${APP_BUNDLE}/Contents/MacOS"
cp "${SCRIPT_DIR}/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

echo "正在编译 ETCInspector..."
/usr/bin/swiftc -swift-version 5 -O \
  -framework AppKit \
  -framework CoreBluetooth \
  "${SCRIPT_DIR}/ETCInspector.swift" \
  -o "${OUT_BIN}"

/usr/bin/codesign --force --deep --sign - "${APP_BUNDLE}"
/usr/bin/codesign --verify --strict "${APP_BUNDLE}"
echo "构建与签名完成: ${APP_BUNDLE}"
