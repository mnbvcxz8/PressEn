import Foundation

/// 终端里能就地翻译的 AI 工具：都借用它们的“外部编辑器”，把输入的内容交给 PressEn
enum CLITool: String, CaseIterable, Identifiable {
    case claude, codex, gemini
    enum State { case connected, available, missing }
    var id: String { rawValue }
    var name: String { ["claude": "Claude Code", "codex": "Codex", "gemini": "Gemini（Antigravity CLI）"][rawValue]! }
    var state: State {
        switch self {
        case .claude: return [.connected: .connected, .available: .available, .noClaude: .missing][ClaudeLink.state]!
        case .codex: return CodexLink.state
        case .gemini: return GeminiLink.state
        }
    }
    /// 返回空字符串表示成功
    func connect() -> String {
        switch self {
        case .claude: return ClaudeLink.connect()
        case .codex: return CodexLink.connect()
        case .gemini: return GeminiLink.connect()
        }
    }
    static func installed(_ cmd: String) -> Bool {
        [".local/bin", ".npm-global/bin", ".bun/bin"].map { home.appendingPathComponent($0).path }.appending(["/opt/homebrew/bin", "/usr/local/bin"])
            .contains { FileManager.default.isExecutableFile(atPath: $0 + "/" + cmd) }
    }
    /// 改之前留一份原件；是快捷方式时改它指向的文件
    static func save(_ d: Data, to u: URL) throws {
        let fm = FileManager.default, u = u.resolvingSymlinksInPath()
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        var mode: Any = 0o600
        if fm.fileExists(atPath: u.path) {
            mode = (try? fm.attributesOfItem(atPath: u.path)[.posixPermissions]) ?? mode
            let bak = u.appendingPathExtension("before-pressen")
            if !fm.fileExists(atPath: bak.path) { try fm.copyItem(at: u, to: bak) }
        }
        try d.write(to: u, options: .atomic); try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: u.path)
    }
}
private extension Array { func appending(_ x: [Element]) -> [Element] { self + x } }

enum CodexLink {
    static let config = home.appendingPathComponent(".codex/config.toml"), rc = home.appendingPathComponent(".zshrc")
    static let mark = "# PressEn：让 Codex 能就地翻译"
    static let keys = """

    \(mark)
    [tui.keymap.global]
    open_external_editor = ["ctrl-g", "alt-enter"]

    [tui.keymap.editor]
    insert_newline = ["ctrl-j", "shift-enter"]

    """
    static let shell = """

    \(mark)
    function codex { ZHEN_REAL_EDITOR="${VISUAL:-${EDITOR:-vi}}" VISUAL="$HOME/.local/share/zh-en/zhen-editor" command codex "$@" }

    """
    /// 文件不存在返回空；读不懂返回 nil
    static func text(_ u: URL) -> String? { FileManager.default.fileExists(atPath: u.path) ? try? String(contentsOf: u, encoding: .utf8) : "" }
    static var state: CLITool.State {
        let c = text(config) ?? "", r = text(rc) ?? ""
        if c.contains(mark) && r.contains(mark) { return .connected }
        return CLITool.installed("codex") ? .available : .missing
    }
    static func connect() -> String {
        guard var c = text(config), var r = text(rc) else { return "Codex 的设置文件读不出来，没有改动" }
        if !c.contains(mark), c.range(of: #"(?m)^[^#\n]*keymap"#, options: .regularExpression) != nil { return "你已经改过 Codex 的快捷键，没有改动" }
        if !r.contains(mark), r.range(of: #"(?m)^\s*(alias\s+codex=|function\s+codex\b|codex\s*\(\))"#, options: .regularExpression) != nil { return "你的 ~/.zshrc 里已有自己的 codex 命令，没有改动" }
        ClaudeLink.installScripts()
        do {
            if !c.contains(mark) { c += (c.isEmpty || c.hasSuffix("\n") ? "" : "\n") + keys; try CLITool.save(Data(c.utf8), to: config) }
            if !r.contains(mark) { r += (r.isEmpty || r.hasSuffix("\n") ? "" : "\n") + shell; try CLITool.save(Data(r.utf8), to: rc) }
        } catch { return "没有写入成功：\(error.localizedDescription)" }
        return ""
    }
}

enum GeminiLink {
    static let dir = home.appendingPathComponent(".gemini/antigravity-cli")
    static let settings = dir.appendingPathComponent("settings.json"), keys = dir.appendingPathComponent("keybindings.json")
    static let action = "edit.open_editor", newline = "prompt.insert_newline"
    static var state: CLITool.State {
        if ClaudeLink.json(settings)?["editor"] as? String == ClaudeLink.editor.path, (ClaudeLink.json(keys)?[action] as? [String])?.contains("alt+enter") == true { return .connected }
        return CLITool.installed("agy") ? .available : .missing
    }
    static func connect() -> String {
        guard var s = ClaudeLink.json(settings), var k = ClaudeLink.json(keys) else { return "Antigravity CLI 的设置文件格式不对，没有改动" }
        if let e = s["editor"] as? String, !["", "auto", ClaudeLink.editor.path].contains(e) { return "你已经给 Antigravity CLI 设了别的编辑器，没有改动" }
        if k.contains(where: { $0.key != action && !$0.key.hasPrefix("vim.") && ($0.value as? [String])?.contains("alt+enter") == true }) { return "⌥ + 回车 在 Antigravity CLI 里已有别的用途，没有改动" }
        ClaudeLink.installScripts()
        s["editor"] = ClaudeLink.editor.path
        let old = k[action] as? [String] ?? ["ctrl+g"]
        k[action] = old.contains("alt+enter") ? old : old + ["alt+enter"]
        do {
            for (u, o) in [(settings, s), (keys, k)] {
                try CLITool.save(JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]), to: u)
            }
        } catch { return "没有写入成功：\(error.localizedDescription)" }
        return ""
    }
}
