#!/usr/bin/env bash
# 构建未签名 iOS IPA（供已安装 TrollStore / 巨魔的 iPhone 直接安装）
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
SDK_VERSION="$(xcrun --sdk iphoneos --show-sdk-version)"
SDK_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :ProductBuildVersion' "$SDK_PATH/SDKSettings.plist" 2>/dev/null || true)"
XCODE_VERSION="$(xcodebuild -version | awk 'NR==1 {print $2}')"
XCODE_BUILD="$(xcodebuild -version | awk '/Build version/ {print $3}')"
DTXCODE="$(printf '%s' "$XCODE_VERSION" | awk -F. '{printf "%d%d0", $1, $2}')"

# 先组装 Info.plist（与 Xcode 产物保持相同的标准字段），再把它嵌入可执行文件的 __TEXT,__info_plist 段
cp "$ROOT/Resources/Info.plist" "$APP_DIR/Info.plist"
PLIST="$APP_DIR/Info.plist"
set_plist() {
  local key="$1" value="$2"
  /usr/libexec/PlistBuddy -c "Set :$key $value" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :$key string $value" "$PLIST"
}
set_plist CFBundleShortVersionString "$VERSION"
set_plist CFBundleVersion "$BUILD_NUMBER"
set_plist QLStartURL "$START_URL"
set_plist DTPlatformVersion "$SDK_VERSION"
set_plist DTSDKName "iphoneos$SDK_VERSION"
if [ -n "$SDK_BUILD" ]; then set_plist DTSDKBuild "$SDK_BUILD"; fi
if [ -n "$XCODE_VERSION" ]; then set_plist DTXcode "$DTXCODE"; fi
if [ -n "$XCODE_BUILD" ]; then set_plist DTXcodeBuild "$XCODE_BUILD"; fi
plutil -lint "$PLIST"

echo "==> 编译 Swift (target: $ARCH-apple-ios$MIN_IOS, sdk: $SDK_PATH, xcode: $XCODE_VERSION)"
xcrun --sdk iphoneos swiftc \
  -target "$ARCH-apple-ios$MIN_IOS" \
  -sdk "$SDK_PATH" \
  -swift-version 5 \
  -module-name "$APP_NAME" \
  -parse-as-library \
  -O -whole-module-optimization \
  -framework UIKit -framework WebKit -framework Foundation \
  -Xlinker -rpath -Xlinker /usr/lib/swift \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$PLIST" \
  "$ROOT"/Sources/*.swift \
  -o "$APP_DIR/$APP_NAME"

echo "==> 复制图标"
for icon in "$ROOT"/Resources/icons/*.png; do
  cp "$icon" "$APP_DIR/$(basename "$icon")"
done
chmod 755 "$APP_DIR/$APP_NAME"

echo "==> ad-hoc 签名（未签名无法直接安装；ad-hoc 不依赖证书，TrollStore 安装时会重新签名并授予权限）"
# 必须带一份不含 get-task-allow 的 entitlements：二进制若完全没有 entitlements，
# 巨魔会套用含 get-task-allow=true 的默认权限，iOS 16+ 会因此要求开发者模式（安装后提示重启、未开启则闪退）
ENTITLEMENTS="$ROOT/Resources/Entitlements.plist"
plutil -lint "$ENTITLEMENTS"
codesign --force --sign - --entitlements "$ENTITLEMENTS" --timestamp=none "$APP_DIR"
codesign --verify --verbose=2 "$APP_DIR"

echo "==> 校验签名中的 entitlements（不得包含 get-task-allow）"
codesign -d --entitlements :- "$APP_DIR" 2>/dev/null || true
if codesign -d --entitlements :- "$APP_DIR" 2>/dev/null | grep -q "get-task-allow"; then
  echo "ERROR: entitlements 中包含 get-task-allow，会导致 iOS 16+ 要求开启开发者模式"
  exit 1
fi

echo "==> 校验嵌入的 Info.plist"
otool -l "$APP_DIR/$APP_NAME" | grep -A4 "__info_plist" | head -8 || true

echo "==> 打包 IPA"
IPA_NAME="LSQingLiao-ios-${VERSION}-b${BUILD_NUMBER}.ipa"
(cd "$BUILD_DIR" && rm -f "$IPA_NAME" && zip -qry "$BUILD_DIR/$IPA_NAME" Payload)
ls -la "$BUILD_DIR/$IPA_NAME"

echo "==> 产物校验"
unzip -l "$BUILD_DIR/$IPA_NAME" | sed -n '1,25p'
file "$APP_DIR/$APP_NAME"
echo "IPA: $BUILD_DIR/$IPA_NAME"
