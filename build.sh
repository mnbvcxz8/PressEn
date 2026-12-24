#!/bin/zsh
# 编译并生成 build/PressEn.app；用 install.sh 安装。用固定签名，更新后不用重新允许辅助功能。
set -e
cd "${0:A:h}"
RUNTIME="${ZHEN_RUNTIME_DIR:-$HOME/.local/share/zh-en}"
A="build/PressEn.app/Contents"; mkdir -p "$A/MacOS" "$A/Resources" "$A/Helpers"
[[ -e vendor/llama-server ]] || { echo "error: 缺少 vendor/llama-server，取得方法见 README"; exit 1; }
cp vendor/llama-server "$A/Helpers/"; cp vendor/llama.cpp-LICENSE.txt zhen-editor "$A/Resources/"; chmod 755 "$A/Resources/zhen-editor"
cp logos/v2/pressEn-fold.icns "$A/Resources/PressEn.icns"
cp logos/v2/pressEn-fold-Template.png "$A/Resources/PressEnTemplate.png"
cp logos/v2/pressEn-fold-Template@2x.png "$A/Resources/PressEnTemplate@2x.png"
swiftc -O -target arm64-apple-macos14.0 -swift-version 5 -parse-as-library src/*.swift -o "$A/MacOS/PressEn"
cat > "$A/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>work.gistory.zhen</string>
<key>CFBundleName</key><string>PressEn</string>
<key>CFBundleDisplayName</key><string>PressEn</string>
<key>CFBundleIconFile</key><string>PressEn.icns</string>
<key>CFBundleExecutable</key><string>PressEn</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>2.8</string><key>CFBundleVersion</key><string>280</string>
<key>LSUIElement</key><true/><key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
P
# 签名：优先用苹果的 Developer ID（可公证），没有就用本机签名
K="$RUNTIME/signing/zhen.keychain-db"
if [[ ! -e "$K" ]]; then # 没有作者的签名钥匙串：用临时签名，只能在自己的 Mac 上用
  echo "提示：没有签名钥匙串，用临时签名"
  codesign -f -s - "$A/Helpers/llama-server"; codesign -f -s - "build/PressEn.app"; exit 0
fi
security unlock-keychain -p "$(security find-generic-password -a zhen -s zhen-signing-keychain -w)" "$K"
ID=$(security find-identity "$K" | awk '/Developer ID Application/{print $2; exit}'); OPT=(--timestamp --options runtime)
[[ -n "$ID" ]] || { ID=$(security find-identity "$K" | awk '/ZhEn Local Signing/{print $2; exit}'); OPT=(--timestamp=none); echo "提示：没有 Developer ID，用本机签名"; }
[[ -n "$ID" ]] || { echo "error: 找不到签名"; exit 1; }
# 苹果证书链要从钥匙串搜索列表里找，签名时临时加入，结束后还原
OLD=(${(f)"$(security list-keychains -d user | sed 's/^ *"//;s/"$//')"}); trap 'security list-keychains -d user -s "${OLD[@]}"' EXIT
security list-keychains -d user -s "${OLD[@]}" "$K"
codesign -f -s "$ID" --keychain "$K" $OPT "$A/Helpers/llama-server"
codesign -f -s "$ID" --keychain "$K" $OPT "build/PressEn.app"
codesign --verify --strict --deep "build/PressEn.app"
