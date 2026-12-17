#!/bin/bash
# Builds IOSCodeEditor.app without Xcode project files: swiftc + sips + codesign,
# everything the runner's Xcode already provides.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP="$ROOT/build/app/IOSCodeEditor.app"
OUT_IPA="$ROOT/build/IOSCodeEditor.ipa"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
MIN="15.0"
TARGET="arm64-apple-ios${MIN}"
ICON_SRC="$ROOT/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

echo "== SDK: $SDK"

rm -rf "$ROOT/build/app" "$OUT_IPA"
mkdir -p "$APP/Frameworks" "$APP/Kernel" "$APP/qemu"

echo "== 图标"
if [ -f "$ICON_SRC" ]; then
  for spec in "AppIcon60x60@2x.png 120" "AppIcon60x60@3x.png 180" \
              "AppIcon76x76@2x.png 152" "AppIcon83.5x83.5@2x.png 167" \
              "AppIcon40x40@2x.png 80" "AppIcon40x40@3x.png 120" \
              "AppIcon29x29@2x.png 58" "AppIcon29x29@3x.png 87" \
              "AppIcon20x20@2x.png 40" "AppIcon20x20@3x.png 60"; do
    set -- $spec
    sips -z "$2" "$2" "$ICON_SRC" --out "$APP/$1" >/dev/null
  done
  echo "   生成 $(ls "$APP"/AppIcon*.png | wc -l | tr -d ' ') 个尺寸"
else
  echo "   缺少源图标"
fi

echo "== 编译 Swift + ObjC"
SRC_LIST=()
while IFS= read -r f; do SRC_LIST+=("$f"); done < <(ls Sources/*.swift Sources/*.m | sort)

xcrun -sdk iphoneos swiftc \
  -target "$TARGET" \
  -sdk "$SDK" \
  -parse-as-library \
  -O \
  -import-objc-header Sources/Bridging-Header.h \
  -Xcc -I -Xcc "$ROOT/Sources" \
  -Xcc -fobjc-arc \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  -framework UIKit -framework SwiftUI -framework Foundation \
  "${SRC_LIST[@]}" \
  -o "$APP/IOSCodeEditor"

echo "== Info.plist"
cp Sources/Info.plist "$APP/Info.plist"
plutil -replace DTPlatformVersion -string "$(xcrun --sdk iphoneos --show-sdk-version)" "$APP/Info.plist" || true
plutil -replace DTSDKName -string "iphoneos$(xcrun --sdk iphoneos --show-sdk-version)" "$APP/Info.plist" || true

echo "== 引擎与内核"
cp -R "$ROOT/build/Frameworks/." "$APP/Frameworks/"
cp "$ROOT/build/kernel/vmlinuz" "$APP/Kernel/vmlinuz"
cp "$ROOT/build/kernel/initramfs.cpio.gz" "$APP/Kernel/initramfs.cpio.gz"
if [ -d "$ROOT/build/qemu" ]; then cp "$ROOT"/build/qemu/* "$APP/qemu/" 2>/dev/null || true; fi

echo "== 签名 (ad-hoc)"
for FW in "$APP"/Frameworks/*.framework; do
  NAME="$(basename "$FW" .framework)"
  [ -f "$FW/$NAME" ] && codesign -f -s - "$FW/$NAME" 2>/dev/null || true
done
codesign -f -s - --entitlements Sources/IOSCodeEditor.entitlements "$APP" 2>/dev/null || \
  codesign -f -s - "$APP" 2>/dev/null || echo "   ad-hoc 签名跳过（安装时会重签）"

echo "== 打包 IPA"
mkdir -p "$ROOT/build/Payload"
rm -rf "$ROOT/build/Payload/IOSCodeEditor.app"
cp -R "$APP" "$ROOT/build/Payload/"
(cd "$ROOT/build" && rm -f IOSCodeEditor.ipa && zip -qry IOSCodeEditor.ipa Payload)

ls -lh "$OUT_IPA"
du -sh "$APP"
echo "== 完成"
