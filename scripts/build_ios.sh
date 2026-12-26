#!/bin/bash
# 在 macOS（Xcode）上手动编译 TripBook.app 并打未签名 IPA，不依赖 .xcodeproj
# 用法：bash scripts/build_ios.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="TripBook"
BUILD="$ROOT/build"
APP="$BUILD/$APP_NAME.app"
DIST="$ROOT/dist"
WWW="$ROOT/www"
ICON_DIR="$ROOT/Resources/Assets.xcassets/AppIcon.appiconset"

rm -rf "$BUILD" "$DIST"
mkdir -p "$APP" "$DIST"

# 1) 网页资源（./www：index.html + img/ + video/）
if [ ! -f "$WWW/index.html" ]; then
  bash scripts/fetch_www.sh
fi

# 2) 图标（1024 PNG 不入库，构建时生成）
mkdir -p "$ICON_DIR"
python3 scripts/make_icon.py "$ICON_DIR/AppIcon.png"
ls -la "$ICON_DIR/AppIcon.png"

# 3) 编译 Swift → arm64 可执行文件（iOS 15+）
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "SDK: $SDK"
xcrun --sdk iphoneos swiftc \
  -target arm64-apple-ios15.0 \
  -sdk "$SDK" \
  -module-name "$APP_NAME" \
  -swift-version 5 \
  -O -whole-module-optimization \
  -parse-as-library \
  -framework UIKit -framework WebKit -framework UserNotifications -framework Network \
  Sources/AppDelegate.swift \
  Sources/SceneDelegate.swift \
  Sources/WebViewController.swift \
  Sources/AssetHTTPServer.swift \
  Sources/TripNotify.swift \
  -o "$APP/$APP_NAME"
echo "compiled:"
ls -la "$APP/$APP_NAME"

# 4) Info.plist / PkgInfo / www
cp Resources/Info.plist "$APP/Info.plist"
printf 'APPL????' > "$APP/PkgInfo"
cp -R "$WWW" "$APP/www"

# 5) 编译资源目录（AppIcon、启动底色）
xcrun actool Resources/Assets.xcassets \
  --compile "$APP" \
  --platform iphoneos \
  --minimum-deployment-target 15.0 \
  --target-device iphone \
  --app-icon AppIcon \
  --output-partial-info-plist "$BUILD/assetcatalog_info.plist" \
  --output-format human-readable-text
if [ -f "$BUILD/assetcatalog_info.plist" ]; then
  /usr/libexec/PlistBuddy -c "Merge '$BUILD/assetcatalog_info.plist'" "$APP/Info.plist" || true
fi
ls -la "$APP"

# 6) ad-hoc 签名（无开发证书；安装时由 Sideloadly / 爱思助手 用你自己的 Apple ID 重签）
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP" || true

# 7) 打包 Payload → IPA
rm -rf "$BUILD/Payload"
mkdir -p "$BUILD/Payload"
cp -R "$APP" "$BUILD/Payload/"
rm -f "$DIST/TripBook-unsigned.ipa"
(cd "$BUILD" && zip -qry "$DIST/TripBook-unsigned.ipa" Payload)

echo "=== IPA ==="
ls -la "$DIST/TripBook-unsigned.ipa"
shasum -a 256 "$DIST/TripBook-unsigned.ipa"
