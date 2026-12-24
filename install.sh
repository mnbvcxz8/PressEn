#!/bin/zsh
# 编译、签名并更新 /Applications/PressEn.app 及 ~/.local/share/zh-en 运行时脚本
set -e
cd "${0:A:h}"
RUNTIME="${ZHEN_RUNTIME_DIR:-$HOME/.local/share/zh-en}"
./build.sh
mkdir -p "$RUNTIME"
L=gui/$(id -u)
agent="$HOME/Library/LaunchAgents/work.gistory.zhen.plist"
app="/Applications/PressEn.app"
old="/Applications/中译英.app"
codesign --verify --strict build/PressEn.app
for target in "$app" "$old"; do
    if [[ -e "$target" ]]; then
        codesign --verify -R='identifier "work.gistory.zhen"' "$target"
    fi
done
plutil -lint "$agent"
backup=$(mktemp -d "$RUNTIME/backup.XXXXXXXX")
cp "$agent" "$backup/agent.plist"
launchctl bootout "$L/work.gistory.zhen" 2>/dev/null || true
sleep 1
[[ ! -e "$old" ]] || mv "$old" "$backup/previous-zh"
[[ ! -e "$app" ]] || mv "$app" "$backup/previous"
ditto build/PressEn.app "$app"
codesign --verify --strict "$app"
/usr/libexec/PlistBuddy -c "Set :ProgramArguments:0 $app/Contents/MacOS/PressEn" "$agent"
launchctl bootstrap "$L" "$agent"
sleep 2
tail -2 "$HOME/Library/Logs/ZhEn.log"
