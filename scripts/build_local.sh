#!/bin/sh
# 本地（macOS）构建：./scripts/build_local.sh
set -e
cd "$(dirname "$0")/.."
UTM_IPA_URL=${UTM_IPA_URL:-https://github.com/utmapp/UTM/releases/download/v5.0.9-2/UTM.ipa}
mkdir -p cache build
[ -f cache/UTM.ipa ] || curl -L -o cache/UTM.ipa "$UTM_IPA_URL"
rm -rf cache/utm && mkdir -p cache/utm && unzip -q cache/UTM.ipa -d cache/utm
APP_DIR="$(ls -d cache/utm/Payload/*.app | head -1)"
python3 scripts/collect_frameworks.py "$APP_DIR" build/Frameworks qemu-aarch64-softmmu
mkdir -p build/qemu && find "$APP_DIR/qemu" -maxdepth 1 -type f -size -2M -exec cp {} build/qemu/ \;
python3 scripts/make_rootfs.py
xcodegen generate
xcodebuild -project IOSCodeEditor.xcodeproj -scheme IOSCodeEditor -configuration Release \
  -sdk iphoneos -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build
APP_PATH="build/dd/Build/Products/Release-iphoneos/IOSCodeEditor.app"
mkdir -p "$APP_PATH/Frameworks" "$APP_PATH/Kernel" "$APP_PATH/qemu"
cp -R build/Frameworks/. "$APP_PATH/Frameworks/"
cp build/kernel/vmlinuz build/kernel/initramfs.cpio.gz "$APP_PATH/Kernel/"
cp build/qemu/* "$APP_PATH/qemu/" 2>/dev/null || true
for FW in "$APP_PATH"/Frameworks/*.framework; do
  NAME="$(basename "$FW" .framework)"
  [ -f "$FW/$NAME" ] && ldid -S "$FW/$NAME"
done
ldid -S"Sources/IOSCodeEditor.entitlements" "$APP_PATH/IOSCodeEditor"
rm -rf build/Payload && mkdir -p build/Payload && cp -R "$APP_PATH" build/Payload/
(cd build && rm -f IOSCodeEditor.ipa && zip -qry IOSCodeEditor.ipa Payload)
echo "done: build/IOSCodeEditor.ipa"
