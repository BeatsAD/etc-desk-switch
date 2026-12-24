#!/bin/zsh
emulate -L zsh
set -eu

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
BUILD_DIR="${PROJECT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/ETC 桌面开关.app"
OUT_BIN="${APP_BUNDLE}/Contents/MacOS/ETCDeskSwitch"
RES_DIR="${PROJECT_DIR}/Resources"

SOURCES=(
  "${PROJECT_DIR}/Sources/Models/"*.swift
  "${PROJECT_DIR}/Sources/Services/"*.swift
  "${PROJECT_DIR}/Sources/UI/"*.swift
  "${PROJECT_DIR}/Sources/CLI/"*.swift
)

mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${RES_DIR}/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
if [[ -f "${RES_DIR}/AppIcon.icns" ]]; then
  cp "${RES_DIR}/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi

echo "正在编译 ETCDeskSwitch (${#SOURCES} 个源文件)..."
/usr/bin/swiftc -swift-version 5 -O \
  -framework AppKit \
  -framework SwiftUI \
  -framework CoreBluetooth \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework UserNotifications \
  -framework UniformTypeIdentifiers \
  "${SOURCES[@]}" \
  -o "${OUT_BIN}"

/usr/bin/codesign --force --deep --sign - "${APP_BUNDLE}"
/usr/bin/codesign --verify --strict "${APP_BUNDLE}"
echo "构建与签名完成: ${APP_BUNDLE}"
