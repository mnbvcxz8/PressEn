<div align="center">

<img src="logos/v2/pressEn-fold.png" width="128" alt="PressEn 图标">

# PressEn

**打中文，按一下，发出去就是英文。**

一个 macOS 菜单栏小工具：在你正在打字的输入框里，直接把中文换成英文。翻译模型就在你的 Mac 上运行。

[![Release](https://img.shields.io/github/v/release/mnbvcxz8/PressEn?color=d0342c)](https://github.com/mnbvcxz8/PressEn/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-black)
![Swift](https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[English](README.en.md) · **简体中文**

[**下载**](https://github.com/mnbvcxz8/PressEn/releases/latest) · [使用方法](#使用方法) · [工作原理](#工作原理) · [常见问题](#常见问题)

</div>

---

| 你输入 | PressEn 发出 |
|---|---|
| 做，先不要发布 | Do it, but don't publish yet |
| 看一下 ~/.zshrc 第 3 行，别动 .env | Check line 3 of ~/.zshrc, but don't touch .env |
| 如果测试没通过就不要合并 | Do not merge if the tests fail |

## 特点

- **就地翻译**：不弹窗，不用复制粘贴，英文直接替换输入框里的中文。
- **在本机运行**：用本地的千问模型翻译，不会为了翻译上传你的文字。
- **可以直接发送**：按一下就翻译并发送，也可以先检查再发。
- **支持终端里的 AI 工具**：可以连接 Claude Code、Codex 和 Antigravity CLI。
- **不动代码**：文件名、路径、命令、网址和代码块保持原样。如果译文漏掉了，会自动重译，仍不对就停下。
- **快捷键随你定**：可以用组合键，也可以单独按一下右侧的 ⌘ 或 ⌥。
- **自定义词表**：给人名、地名、产品名指定固定译法。
- **不用时释放内存**：默认闲置 2 分钟后卸载模型。

<div align="center">
<img src="docs/translate.png" width="440" alt="PressEn 的试译页面，上面是中文，下面是英文译文">
</div>

## 安装

**需要：** Apple 芯片的 Mac，macOS 14 或更新，约 5 GB 可用硬盘空间。

1. 从 [Releases](https://github.com/mnbvcxz8/PressEn/releases/latest) 下载 `.dmg`，把 **PressEn** 拖到**应用程序**。
2. 打开 PressEn，点**去允许**，打开 PressEn 的辅助功能开关。
3. 点**下载**，下载翻译模型。约 2.7 GB，只需一次。

安装包已用 Apple Developer ID 签名，并通过苹果公证。

## 使用方法

在输入框里打完中文，按 <kbd>⌥</kbd> + <kbd>回车</kbd>。

快捷键、发送方式、可用的 App、模型和词表，都在菜单栏图标 →**设置…**里改。

<div align="center">
<img src="docs/settings.png" width="440" alt="PressEn 设置：快捷键、发送方式和 App 列表">
</div>

### 在哪里能用

| 位置 | 效果 |
|---|---|
| Claude、ChatGPT 等聊天 App | 翻译输入框，然后发送 |
| 浏览器里的聊天网页 | 翻译输入框，然后发送 |
| 邮件和文档，如“邮件”、网页版 Outlook、Google 文档 | 只翻译选中的文字，不发送 |
| 其他网页 | 翻译输入框，不发送 |
| “终端”或 Motty 里的 Claude Code、Codex、Antigravity CLI | 翻译输入的内容，然后发送 |

在设置里可以添加其他 App。新添加的 App 默认只翻译、不发送，可以自己改。

### 终端里的 AI 工具

1. 在设置里找到**终端里的 AI 工具**，点**连接**。
2. **新开**一个终端窗口，设置才会生效。

连接时会修改该工具自己的设置文件，Codex 还会修改 `~/.zshrc`。已有的文件会先备份，备份文件名以 `.before-pressen` 结尾。

### 模型

| 模型 | 使用时的内存 | 下载 |
|---|---|---|
| 千问 4B（默认） | 约 3.6 GB | 2.7 GB |
| 千问 9B | 约 6.8 GB | 更大，也稍慢 |

## 工作原理

```mermaid
flowchart LR
    A[输入框里的中文] -->|快捷键| B[PressEn]
    B -->|只在本机| C[llama-server + 千问]
    C --> D{检查译文}
    D -->|通过| E[填入英文并发送]
    D -->|需要看一眼| F[填入英文，由你检查]
    D -->|不通过| G[保留中文，不发送]
```

- **普通 App：** 用 macOS 的辅助功能权限，读取并替换当前输入框里的文字。
- **终端：** 终端没有可供其他 App 读取的输入框，所以 PressEn 充当这些工具的“外部编辑器”。
- **检查：** 发送前会检查有没有漏掉文件名或命令、有没有残留中文、行数对不对、长度是否正常。

## 隐私

- 翻译在你的 Mac 上完成，翻译服务只监听 `127.0.0.1`。
- PressEn 联网是为了下载模型，来源是 ModelScope，备用 Hugging Face。
- 日志只记录结果和错误，不记录你的文字。菜单里“最近的中文原文”在退出后清空。

消息发出去之后，由你所用的 App 或网站按它自己的政策处理。

## 自己编译

需要 Xcode Command Line Tools。仓库里没有放 `llama-server`，请从已安装的正式版里复制：

```sh
git clone https://github.com/mnbvcxz8/PressEn.git
cd PressEn
cp /Applications/PressEn.app/Contents/Helpers/llama-server vendor/
./build.sh        # 生成 build/PressEn.app
```

没有作者的证书时，编译结果只适合在自己的 Mac 上用，而且每次重新编译后都要重新允许辅助功能。更多细节见[开发说明](开发说明.md)。

## 常见问题

<details>
<summary><b>Codex 提示 “Cannot open external editor: set $VISUAL or $EDITOR”</b></summary>

这个终端窗口是在连接 Codex 之前打开的。新开一个窗口，或先运行 `source ~/.zshrc`，再启动 Codex。
</details>

<details>
<summary><b>通过 SSH 能用吗？</b></summary>

不能。在另一台电脑上运行的工具，用不到你这台 Mac 上的翻译。
</details>

<details>
<summary><b>翻译准不准？</b></summary>

日常的指令和消息够用，但模型较小，会出错。重要内容请先检查再发。也可以打开**重要操作先让我检查**，提到删除、付款、发布等字眼时就不会直接发送。
</details>

<details>
<summary><b>怎么卸载？</b></summary>

步骤写在 `.dmg` 里的 `安装说明.txt`。
</details>

## 参与

欢迎在 [Issues](https://github.com/mnbvcxz8/PressEn/issues) 里反馈问题和建议。如果是翻译错误，请附上中文原文和得到的英文，并先去掉私人信息。

## 致谢

- [llama.cpp](https://github.com/ggml-org/llama.cpp)：负责运行模型，按 [MIT 许可证](vendor/llama.cpp-LICENSE.txt)随 App 附带。
- [Qwen](https://github.com/QwenLM)：翻译模型，由用户另行下载，遵循各自的许可证。

## 许可证

[MIT](LICENSE)。随附的 llama.cpp 和千问模型遵循各自的许可证。
