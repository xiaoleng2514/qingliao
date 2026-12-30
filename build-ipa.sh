#!/usr/bin/env bash
# 构建未签名 iOS IPA（供已安装 TrollStore / 巨魔的 iPhone / iPad 直接安装）
# 需要在 macOS 上运行（本地 Mac 或 GitHub Actions 的 macos runner）。
#
# 可用环境变量：
#   QL_START_URL   要加载的站点地址，默认 https://ql.2kyun.cn/
#   BUILD_NUMBER   构建号（写入 CFBundleVersion），默认 1
#   ARCH           架构，默认 arm64（iPhone 6s 及以上）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

APP_NAME="LSQingLiao"
VERSION="1.0.0"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
MIN_IOS="15.0"
START_URL="${QL_START_URL:-https://ql.2kyun.cn/}"
ARCH="${ARCH:-arm64}"

BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/Payload/$APP_NAME.app"
rm -rf "$BUILD_DIR"
mkdir -p "$APP_DIR"

echo "==> Xcode: $(xcodebuild -version | tr '\n' ' ')"
SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "==> 编译 Swift (target: $ARCH-apple-ios$MIN_IOS, sdk: $SDK_PATH)"

xcrun --sdk iphoneos swiftc \
  -target "$ARCH-apple-ios$MIN_IOS" \
  -sdk "$SDK_PATH" \
  -swift-version 5 \
  -module-name "$APP_NAME" \
  -parse-as-library \
  -O -whole-module-optimization \
  -framework UIKit -framework WebKit -framework Foundation \
  -Xlinker -rpath -Xlinker /usr/lib/swift \
  "$ROOT"/Sources/*.swift \
  -o "$APP_DIR/$APP_NAME"

echo "==> 组装 .app"
cp "$ROOT/Resources/Info.plist" "$APP_DIR/Info.plist"
PLIST="$APP_DIR/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :QLStartURL $START_URL" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :QLStartURL string $START_URL" "$PLIST"
for icon in "$ROOT"/Resources/icons/*.png; do
  cp "$icon" "$APP_DIR/$(basename "$icon")"
done
chmod 755 "$APP_DIR/$APP_NAME"
plutil -lint "$PLIST"

echo "==> ad-hoc 签名（未签名无法直接安装；ad-hoc 不依赖证书，TrollStore 安装时会重新签名并授予权限）"
codesign --force --sign - --timestamp=none "$APP_DIR"
codesign --verify --verbose=2 "$APP_DIR"

echo "==> 打包 IPA"
IPA_NAME="LSQingLiao-ios-${VERSION}-b${BUILD_NUMBER}.ipa"
(cd "$BUILD_DIR" && rm -f "$IPA_NAME" && zip -qry "$BUILD_DIR/$IPA_NAME" Payload)
ls -la "$BUILD_DIR/$IPA_NAME"

echo "==> 产物校验"
unzip -l "$BUILD_DIR/$IPA_NAME" | sed -n '1,25p'
file "$APP_DIR/$APP_NAME"
echo "IPA: $BUILD_DIR/$IPA_NAME"
