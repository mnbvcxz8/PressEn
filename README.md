<div align="center">

<img src="logos/v2/pressEn-fold.png" width="128" alt="PressEn icon">

# PressEn

**Type Chinese. Press a shortcut. Send English.**

A macOS menu bar app that translates Chinese into English right inside the text box you are typing in, using a model that runs on your Mac.

[![Release](https://img.shields.io/github/v/release/mnbvcxz8/PressEn?color=d0342c)](https://github.com/mnbvcxz8/PressEn/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-black)
![Swift](https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**English** · [简体中文](README.zh-CN.md)

[**Download**](https://github.com/mnbvcxz8/PressEn/releases/latest) · [Usage](#usage) · [How it works](#how-it-works) · [FAQ](#faq)

</div>

---

| You type | PressEn sends |
|---|---|
| 做，先不要发布 | Do it, but don't publish yet |
| 看一下 ~/.zshrc 第 3 行，别动 .env | Check line 3 of ~/.zshrc, but don't touch .env |
| 如果测试没通过就不要合并 | Do not merge if the tests fail |

## Features

- **Translates in place.** No pop-up window and no copy and paste. The English replaces your Chinese in the same text box.
- **Runs on your Mac.** Translation uses a local Qwen model, so your text is not uploaded for translation.
- **Sends for you, or waits.** Translate and send with one key press, or review the English first.
- **Works in terminal AI tools.** Connects to Claude Code, Codex and Antigravity CLI.
- **Keeps code intact.** File names, paths, commands, URLs and code blocks stay as you typed them. If one goes missing, PressEn retries, and stops if it still can't get it right.
- **Your shortcut.** Use a key combination, or a single tap of the right ⌘ or ⌥ key.
- **Your glossary.** Set fixed translations for names, places and products.
- **Frees memory when idle.** The model unloads after 2 minutes by default.

<div align="center">
<img src="docs/translate.png" width="440" alt="The test page in PressEn, with Chinese on top and the English translation below">
</div>

## Installation

**Requirements:** a Mac with Apple silicon, macOS 14 or later, and about 5 GB of free disk space.

1. Download the `.dmg` from [Releases](https://github.com/mnbvcxz8/PressEn/releases/latest) and drag **PressEn** to **Applications**.
2. Open PressEn, click **去允许** (Allow) and turn on PressEn under Accessibility.
3. Click **下载** (Download) to get the translation model. This is about 2.7 GB and happens once.

The app is signed with an Apple Developer ID and notarized by Apple. Its interface is currently in Chinese only.

## Usage

Type Chinese in a text box and press <kbd>⌥</kbd> + <kbd>Return</kbd>.

To change the shortcut, sending mode, apps, model or glossary, open the menu bar icon and choose **设置…** (Settings).

<div align="center">
<img src="docs/settings.png" width="440" alt="PressEn settings: shortcut, sending mode and the list of apps">
</div>

### Where it works

| Where | What it does |
|---|---|
| Chat apps, such as Claude and ChatGPT | Translates the text box, then sends |
| Chat websites in a browser | Translates the text box, then sends |
| Mail and documents, such as Mail, Outlook on the web and Google Docs | Translates selected text only, never sends |
| Other websites | Translates the text box, never sends |
| Claude Code, Codex and Antigravity CLI in Terminal or Motty | Translates the prompt, then sends |

You can add other apps in Settings. Newly added apps translate without sending until you change that.

### Terminal AI tools

1. In Settings, find **终端里的 AI 工具** (Terminal AI tools) and click **连接** (Connect).
2. Open a **new** terminal window so the change takes effect.

Connecting edits the tool's own settings files and, for Codex, `~/.zshrc`. PressEn saves a copy of each existing file first, ending in `.before-pressen`.

### Models

| Model | Memory in use | Download |
|---|---|---|
| Qwen 4B (default) | about 3.6 GB | 2.7 GB |
| Qwen 9B | about 6.8 GB | larger, slower |

## How it works

```mermaid
flowchart LR
    A[Chinese in a text box] -->|shortcut| B[PressEn]
    B -->|localhost only| C[llama-server + Qwen]
    C --> D{Checks pass?}
    D -->|yes| E[Fill in English and send]
    D -->|needs a look| F[Fill in, you review]
    D -->|no| G[Keep the Chinese, don't send]
```

- **Apps:** PressEn uses the macOS Accessibility permission to read and replace the text in the active text box.
- **Terminals:** a terminal has no text box that other apps can read, so PressEn acts as the tool's external editor.
- **Checks:** PressEn looks for missing file names or commands, leftover Chinese, wrong line counts and unusual length before it sends anything.

## Privacy

- Translation happens on your Mac, through a server that only listens on `127.0.0.1`.
- PressEn connects to the internet to download a model, from ModelScope with Hugging Face as a backup.
- Logs record results and errors, not your text. The Chinese originals in the menu are cleared when you quit.

Once a message is sent, the app or website you sent it to handles it under its own policy.

## Building from source

You need the Xcode Command Line Tools. The `llama-server` binary is not in this repository, so copy it from an installed release:

```sh
git clone https://github.com/mnbvcxz8/PressEn.git
cd PressEn
cp /Applications/PressEn.app/Contents/Helpers/llama-server vendor/
./build.sh        # creates build/PressEn.app
```

Without the author's certificate, the build is signed for local use only, and macOS asks for the Accessibility permission again after each rebuild. See the [development notes](开发说明.md) (in Chinese) for more.

## FAQ

<details>
<summary><b>Codex says "Cannot open external editor: set $VISUAL or $EDITOR"</b></summary>

The terminal window was opened before you connected Codex. Open a new window, or run `source ~/.zshrc`, then start Codex again.
</details>

<details>
<summary><b>Does it work over SSH?</b></summary>

No. A tool running on another computer can't reach the translator on your Mac.
</details>

<details>
<summary><b>How accurate is it?</b></summary>

Good for everyday instructions and messages, but the model is small and makes mistakes. Review anything important before sending. You can also turn on **重要操作先让我检查**, which holds messages that mention deleting, paying or publishing.
</details>

<details>
<summary><b>How do I uninstall it?</b></summary>

The steps are in `安装说明.txt`, inside the `.dmg`.
</details>

## Contributing

Bug reports and ideas are welcome in [Issues](https://github.com/mnbvcxz8/PressEn/issues). For a wrong translation, please include the Chinese text and the English you got, with private details removed.

## Acknowledgments

- [llama.cpp](https://github.com/ggml-org/llama.cpp) runs the model. It is included under the [MIT License](vendor/llama.cpp-LICENSE.txt).
- [Qwen](https://github.com/QwenLM) provides the models, which are downloaded separately under their own licenses.

## License

[MIT](LICENSE). The bundled llama.cpp and the Qwen models keep their own licenses.
