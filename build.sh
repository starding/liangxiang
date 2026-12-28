#!/bin/zsh
# 编译并打包成 build/Liangxiang.app
set -e
cd "${0:A:h}"
A="build/Liangxiang.app/Contents"
rm -rf build && mkdir -p "$A/MacOS" "$A/Resources"
swiftc -O -wmo -swift-version 5 -target $(uname -m)-apple-macos14.0 Sources/*.swift -o "$A/MacOS/Liangxiang"
cp intros.json intros.en.json acts.json "$A/Resources/"
# 图标的源文件是 icon/AppIcon.icon，用 Icon Composer 改。改完要重新编译另外两个（需要完整的 Xcode 26 或更新）：
#   xcrun actool icon/AppIcon.icon --compile icon --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon --standalone-icon-behavior all --output-partial-info-plist /dev/null
cp icon/AppIcon.icns icon/Assets.car "$A/Resources/"
cat > "$A/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.liangxiang</string>
<key>CFBundleName</key><string>Liangxiang</string>
<key>CFBundleDisplayName</key><string>Liangxiang</string>
<key>CFBundleExecutable</key><string>Liangxiang</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIconName</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>LSHasLocalizedDisplayName</key><true/>
<key>LSUIElement</key><true/>
</dict></plist>
P
mkdir -p "$A/Resources/en.lproj" "$A/Resources/zh-Hans.lproj"
echo 'CFBundleDisplayName = "Liangxiang"; CFBundleName = "Liangxiang";' > "$A/Resources/en.lproj/InfoPlist.strings"
echo 'CFBundleDisplayName = "亮相"; CFBundleName = "亮相";' > "$A/Resources/zh-Hans.lproj/InfoPlist.strings"
# 有固定的本地证书就用它签名，更新后系统仍认得是同一个应用
if [ -f signing/local.keychain ]; then
  security unlock-keychain -p "$(cat signing/password)" "$PWD/signing/local.keychain"
  codesign --force --keychain "$PWD/signing/local.keychain" --sign "$(cat signing/hash)" "build/Liangxiang.app"
else
  codesign --force --sign - "build/Liangxiang.app"
fi
echo "build/Liangxiang.app"
