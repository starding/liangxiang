#!/bin/zsh
# 编译并打包成 build/亮相.app
set -e
cd "${0:A:h}"
A="build/亮相.app/Contents"
rm -rf build && mkdir -p "$A/MacOS" "$A/Resources"
swiftc -O -swift-version 5 -target $(uname -m)-apple-macos14.0 Sources/*.swift -o "$A/MacOS/Liangxiang"
cp intros.json acts.json "$A/Resources/"
[ -f AppIcon.icns ] && cp AppIcon.icns "$A/Resources/"
cat > "$A/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.liangxiang</string>
<key>CFBundleName</key><string>亮相</string>
<key>CFBundleDisplayName</key><string>亮相</string>
<key>CFBundleExecutable</key><string>Liangxiang</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# 有固定的本地证书就用它签名，更新后系统仍认得是同一个应用
if [ -f signing/local.keychain ]; then
  security unlock-keychain -p "$(cat signing/password)" "$PWD/signing/local.keychain"
  codesign --force --keychain "$PWD/signing/local.keychain" --sign "$(cat signing/hash)" "build/亮相.app"
else
  codesign --force --sign - "build/亮相.app"
fi
echo "build/亮相.app"
