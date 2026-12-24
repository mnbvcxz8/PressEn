#!/bin/zsh
# 生成可分发的安装包 dist/PressEn-<版本>.dmg；有 Developer ID 和公证凭据时自动公证
set -e
cd "${0:A:h}"; ./build.sh
V=$(plutil -extract CFBundleShortVersionString raw build/PressEn.app/Contents/Info.plist)
K="$HOME/.local/share/zh-en/signing/zhen.keychain-db"; P=(--keychain-profile pressen-notary --keychain "$K")
ID=$(security find-identity "$K" | awk '/Developer ID Application/{print $2; exit}')
OLD=(${(f)"$(security list-keychains -d user | sed 's/^ *"//;s/"$//')"}); trap 'security list-keychains -d user -s "${OLD[@]}"' EXIT
security list-keychains -d user -s "${OLD[@]}" "$K"
mkdir -p dist; D="dist/PressEn-$V.dmg"; S=$(mktemp -d)
notarize() { xcrun notarytool submit "$1" $P --wait --timeout 30m | tee "$S/log"; grep -q 'status: Accepted' "$S/log" || { xcrun notarytool log "$(awk '/id:/{print $2; exit}' "$S/log")" $P; exit 1; }; }
if [[ -n "$ID" ]]; then ditto -c -k --keepParent build/PressEn.app "$S/app.zip"; notarize "$S/app.zip"; xcrun stapler staple build/PressEn.app; fi
mkdir "$S/dmg"; ditto build/PressEn.app "$S/dmg/PressEn.app"; ln -s /Applications "$S/dmg/Applications"; cp 安装说明.txt "$S/dmg/"
hdiutil create -quiet -ov -volname PressEn -srcfolder "$S/dmg" -format UDZO "$D"
if [[ -n "$ID" ]]; then
  codesign -s "$ID" --keychain "$K" --timestamp "$D"; notarize "$D"; xcrun stapler staple "$D"
  spctl -a -vv -t open --context context:primary-signature "$D"; spctl -a -vv build/PressEn.app
fi
ls -lh "$D"; shasum -a 256 "$D"
