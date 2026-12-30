#!/bin/bash
# 构建“去数据化”发布包：Release 编译后从 .app 中移除真实 seed.json，再签名/打包。
# 源 Resources/seed.json 保留在本机（已被 .gitignore 忽略），仅不进入发布产物。
# 用法：tools/build_release.sh [--install]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

IDENTITY="${CODESIGN_IDENTITY:-Apple Development: iwinkers@icloud.com (6UDYWU594S)}"
APP_DISPLAY="少年先生的会计助手"
BUILD_APP="$ROOT/build/release/Build/Products/Release/KaipiaoLedger.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister"

echo "== xcodegen =="
/opt/homebrew/bin/xcodegen generate >/dev/null

echo "== Release build =="
xcodebuild \
  -project KaipiaoLedger.xcodeproj \
  -scheme KaipiaoLedger \
  -configuration Release \
  -derivedDataPath build/release \
  CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS=-disable-sandbox build 2>&1 \
  | grep -E "BUILD SUCCEEDED|BUILD FAILED|error:" || true

if [ ! -d "$BUILD_APP" ]; then
  echo "构建失败：未找到 $BUILD_APP" >&2
  exit 1
fi

echo "== 移除发布包内 seed.json =="
find "$BUILD_APP" -name "seed.json" -print -delete || true

echo "== 签名 =="
codesign --force --deep --sign "$IDENTITY" "$BUILD_APP"
codesign --verify --deep --strict "$BUILD_APP"

VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$BUILD_APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$BUILD_APP/Contents/Info.plist")"

if find "$BUILD_APP" -name "seed.json" | grep -q .; then
  echo "错误：发布包内仍存在 seed.json" >&2
  exit 1
fi

mkdir -p "$ROOT/dist"
ZIP="$ROOT/dist/${APP_DISPLAY}-${VER}.zip"
rm -f "$ZIP"
echo "== 打包 $ZIP =="
ditto -c -k --keepParent "$BUILD_APP" "$ZIP"

if [ "${1:-}" = "--install" ]; then
  echo "== 覆盖安装到 /Applications =="
  killall KaipiaoLedger 2>/dev/null || true
  sleep 1
  # 用 --delete 镜像同步，避免旧安装包里的 seed.json 等已删除文件残留
  mkdir -p "/Applications/${APP_DISPLAY}.app"
  rsync -a --delete "$BUILD_APP/" "/Applications/${APP_DISPLAY}.app/"
  codesign --verify --deep --strict "/Applications/${APP_DISPLAY}.app"
  "$LSREGISTER" -f "/Applications/${APP_DISPLAY}.app" >/dev/null 2>&1 || true
  touch "/Applications/${APP_DISPLAY}.app"
fi

echo "== 完成 ${VER} (${BUILD}) =="
ls -lh "$ZIP"
shasum -a 256 "$ZIP"
