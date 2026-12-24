import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ModelChoice: Identifiable {
    let id: String, name: String, note: String, repo: String, file: String, sha256: String, bytes: Int64
    var urls: [URL] { ["https://modelscope.cn/models/\(repo)/resolve/master/\(file)", "https://huggingface.co/\(repo)/resolve/main/\(file)"].map { URL(string: $0)! } }
    var size: String { String(format: "%.1f GB", Double(bytes) / 1e9) }
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/zh-en/models")
    static let all = [
        ModelChoice(id: "qwen3.5-4b-q4_k_m.gguf", name: "标准（千问 4B）", note: "使用时约 3.6 GB 内存，更快", repo: "unsloth/Qwen3.5-4B-GGUF", file: "Qwen3.5-4B-Q4_K_M.gguf", sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4", bytes: 2_740_937_888),
        ModelChoice(id: "qwen3.5-9b-q4_k_m.gguf", name: "更大（千问 9B）", note: "使用时约 6.8 GB 内存，稍慢", repo: "unsloth/Qwen3.5-9B-GGUF", file: "Qwen3.5-9B-Q4_K_M.gguf", sha256: "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8", bytes: 5_680_000_000),
    ]
    var installed: Bool { FileManager.default.fileExists(atPath: Self.dir.appendingPathComponent(id).path) }
}

/// 翻译模型的后台服务（launchd）
enum ModelService {
    static let label = "work.gistory.zhen-model"
    static let plist = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    static func args() -> [String] {
        guard let d = try? Data(contentsOf: plist), let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else { return [] }
        return p["ProgramArguments"] as? [String] ?? []
    }
    static func value(_ flag: String) -> String? {
        let a = args(); guard let i = a.firstIndex(of: flag), i + 1 < a.count else { return nil }; return a[i + 1]
    }
    @discardableResult static func run(_ tool: String, _ a: [String]) -> (Int32, String) {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = a; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (-1, "") }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }
    static func apply(model: String, idle: Int) async -> Bool {
        // 没从“应用程序”运行时（开发、测试）沿用原来的程序
        let program = Setup.installed ? Setup.helper : args().first ?? Setup.helper
        let p: [String: Any] = ["Label": label, "RunAtLoad": true, "KeepAlive": true, "ThrottleInterval": 20,
            "StandardErrorPath": home.appendingPathComponent("Library/Logs/ZhEn-model.log").path, "StandardOutPath": "/dev/null",
            "ProgramArguments": [program, "-m", ModelChoice.dir.appendingPathComponent(model).path, "--host", "127.0.0.1", "--port", "18431",
                "--api-key-file", runtimeDir.appendingPathComponent("server.key").path, "-c", "16384", "-ub", "256", "-np", "1", "-ngl", "99",
                "--reasoning-budget", "0", "--cache-ram", "0", "--sleep-idle-seconds", String(idle), "--no-ui", "--offline"]]
        guard Setup.writePlist(p, plist) else { return false }
        let dom = "gui/\(getuid())"
        run("/bin/launchctl", ["bootout", "\(dom)/\(label)"])
        for _ in 0..<40 { // 旧进程退出前不能重新登记
            if run("/bin/launchctl", ["bootstrap", dom, plist.path]).0 == 0 { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        for _ in 0..<120 { if await serverReady() { return true }; try? await Task.sleep(for: .milliseconds(250)) }
        return false
    }
    static func memoryGB() -> Double? {
        let l = run("/bin/ps", ["-axo", "rss=,command="]).1.split(separator: "\n").first { $0.contains("llama-server") && $0.contains("18431") }
        return l?.split(separator: " ").first.flatMap { Double($0) }.map { $0 / 1_048_576 }
    }
}

struct Term: Identifiable, Equatable { let id = UUID(); var zh: String; var en: String }

@MainActor final class Store: ObservableObject {
    @Published var config = Config.load() { didSet { if config != oldValue { if !preview { config.save() }; onChange?() } } }
    @Published var tab = 0
    @Published var ax = AXIsProcessTrusted()
    @Published var ready = false
    @Published var memory: Double?
    @Published var model = ""
    @Published var idle = 120
    @Published var switching = false
    @Published var modelError = ""
    @Published var recording = false
    @Published var hasModel = true
    @Published var downloading: String?
    @Published var progress = 0.0
    @Published var downloadError = ""
    @Published var tools = Dictionary(uniqueKeysWithValues: CLITool.allCases.map { ($0, $0.state) })
    @Published var toolMessage = ""
    @Published var toolFailed = false
    @Published var shortcutError = ""
    @Published var terms: [Term] = []
    @Published var newZh = ""
    @Published var newEn = ""
    @Published var termError = ""
    @Published var appMessage = ""
    @Published var appOK = true
    @Published var tryText = ""
    @Published var tryResult = ""
    @Published var trying = false
    var onChange: (() -> Void)?
    var preview = false
    private var monitor: Any?
    private var poll: Task<Void, Never>?

    func reload() {
        config = Config.load()
        model = ModelService.value("-m").map { ($0 as NSString).lastPathComponent } ?? ""
        hasModel = ModelChoice.all.contains(where: \.installed); refreshTools()
        idle = ModelService.value("--sleep-idle-seconds").flatMap(Int.init) ?? 120
        terms = loadGlossary().map { Term(zh: $0.0, en: $0.1) }
    }
    func startPolling() {
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                let r = await serverReady(); let g = await Task.detached { ModelService.memoryGB() }.value
                guard let self, !Task.isCancelled else { return }
                let now = AXIsProcessTrusted(); if now != self.ax { log("access ax=\(now)"); self.ax = now }
                self.ready = r; self.memory = g
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    func stopPolling() { poll?.cancel(); poll = nil }

    // 模型
    func apply(model m: String, idle i: Int) {
        guard !switching else { return }
        let (om, oi) = (model, idle)
        guard m != om || i != oi else { return }
        model = m; idle = i; switching = true; modelError = ""
        Task {
            if !(await Task.detached { await ModelService.apply(model: m, idle: i) }.value) {
                modelError = "没有切换成功，已换回原来的设置"; model = om; idle = oi
                _ = await Task.detached { await ModelService.apply(model: om, idle: oi) }.value
            }
            switching = false; log("model \(model) idle=\(idle) \(modelError.isEmpty ? "ok" : "failed")")
        }
    }

    func download(_ c: ModelChoice) {
        guard downloading == nil else { return }
        downloading = c.id; progress = 0; downloadError = ""
        Task {
            do {
                try await ModelDownload().fetch(c) { p in Task { @MainActor in self.progress = p } }
                log("download \(c.id) ok"); downloading = nil; hasModel = true
                if !ModelChoice.all.contains(where: { $0.id == model && $0.installed }) { model = ""; apply(model: c.id, idle: idle) }
            } catch { downloading = nil; downloadError = "没有下载成功：\(error.localizedDescription)"; log("download failed") }
        }
    }
    func refreshTools() { let t = Dictionary(uniqueKeysWithValues: CLITool.allCases.map { ($0, $0.state) }); if t != tools { tools = t } }
    func connect(_ t: CLITool) {
        let e = t.connect(); toolFailed = !e.isEmpty; toolMessage = e.isEmpty ? "\(t.name) 已连接，重新打开终端窗口后生效" : e; refreshTools()
        log("connect \(t.rawValue) \(e.isEmpty ? "ok" : "failed")")
    }

    // 快捷键
    static func check(code: Int, mods: Int, chars: String) -> (Shortcut?, String) {
        let names: [Int: String] = [kVK_Return: "回车", kVK_ANSI_KeypadEnter: "小键盘回车", kVK_Space: "空格", kVK_Tab: "Tab", kVK_Delete: "删除", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        let name = names[code] ?? chars.uppercased()
        let fkey = name.hasPrefix("F") && name.count > 1
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (nil, "这个键不能用，请换一个") }
        if mods & (cmdKey | optionKey | controlKey) == 0 && !fkey { return (nil, "请同时按住 ⌘、⌥ 或 ⌃") }
        if mods & (cmdKey | optionKey | controlKey) == cmdKey, mods & shiftKey == 0, "ACVXZQWSTNRFHMP,".contains(name) || [kVK_Tab, kVK_Space, kVK_Delete, kVK_LeftArrow, kVK_RightArrow].contains(code) { return (nil, "⌘ + \(name) 是常用快捷键，请换一个") }
        if mods == controlKey, "ACDZ".contains(name) { return (nil, "⌃ + \(name) 在终端里另有用途，请换一个") }
        let m = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].filter { mods & $0.0 != 0 }.map(\.1)
        return (Shortcut(keyCode: code, modifiers: mods, label: (m + [name]).joined(separator: " + ")), "")
    }
    func record() {
        if recording { cancelRecording(); return }
        recording = true; shortcutError = ""
        var tap = TapDetector()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            let tapped = tap.feed(e)
            if e.type == .flagsChanged {
                MainActor.assumeIsolated {
                    guard let self, let k = tapped else { return }
                    if let s = Shortcut.tap(k) { self.config.shortcut = s; self.shortcutError = ""; self.cancelRecording() }
                    else { self.shortcutError = "这个键不能单独用。请单按右侧的 ⌘ 或 ⌥，或者再加一个键" }
                }
                return e
            }
            MainActor.assumeIsolated {
                guard let self else { return }
                let f = e.modifierFlags
                if e.keyCode == kVK_Escape { self.cancelRecording(); return }
                let mods = (f.contains(.command) ? cmdKey : 0) | (f.contains(.option) ? optionKey : 0) | (f.contains(.control) ? controlKey : 0) | (f.contains(.shift) ? shiftKey : 0)
                let (s, err) = Self.check(code: Int(e.keyCode), mods: mods, chars: e.characters(byApplyingModifiers: []) ?? "")
                self.shortcutError = err
                if let s { self.config.shortcut = s; self.cancelRecording() }
            }
            return nil
        }
    }
    func cancelRecording() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil; recording = false }

    // 词表
    func addTerm() {
        let z = newZh.trimmingCharacters(in: .whitespaces), e = newEn.trimmingCharacters(in: .whitespaces)
        guard !z.isEmpty, !e.isEmpty else { termError = "中文和英文都要填"; return }
        guard !z.contains("="), !z.hasPrefix("#") else { termError = "中文里不能有 =，也不能以 # 开头"; return }
        store(terms.filter { $0.zh != z } + [Term(zh: z, en: e)]); if termError.isEmpty { newZh = ""; newEn = "" }
    }
    func removeTerm(_ t: Term) { store(terms.filter { $0.id != t.id }) }
    private func store(_ t: [Term]) {
        do { try saveGlossary(t.map { ($0.zh, $0.en) }); terms = t; termError = "" } catch { termError = "没有保存成功：\(error.localizedDescription)" }
    }

    // App
    func addApp() {
        let p = NSOpenPanel(); p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.application]; p.prompt = "添加"
        guard p.runModal() == .OK, let u = p.url else { return }
        add(id: Bundle(url: u)?.bundleIdentifier, name: AppLabel.name(u))
    }
    func add(id: String?, name: String) {
        appOK = false
        guard let id else { appMessage = "“\(name)”不是标准的 App，不能添加"; return }
        if id == Bundle.main.bundleIdentifier { appMessage = "不用添加“PressEn”自己"; return }
        if config.terminals.contains(id) { appMessage = "“\(name)”已经在列表里，在里面的 AI 工具中可用"; return }
        if otherTerminals.contains(id) { appMessage = "不支持“\(name)”：这个终端里读不到正在输入的内容"; return }
        if let i = config.apps.firstIndex(where: { $0.id == id }) {
            appMessage = config.apps[i].on ? "“\(name)”已经在列表里" : "“\(name)”已经在列表里，已帮你打开"; config.apps[i].on = true; appOK = true; return
        }
        config.apps.append(AppItem(id: id, reviewOnly: true)); appOK = true
        appMessage = documentApps.contains(id) ? "已添加“\(name)”。先选中文字，再按快捷键，只翻译选中的部分。" : "已添加“\(name)”，先设为只翻译、不发送。试过没问题，再改成“按设置发送”。"
    }
    func removeApp(_ id: String) { config.apps.removeAll { $0.id == id }; appMessage = "" }

    func tryIt() {
        let t = tryText; guard !trying, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        trying = true; tryResult = ""
        Task { do { tryResult = try await translateText(t) } catch { tryResult = "没有译出来：\(error.localizedDescription)" }; trying = false }
    }
}

struct SettingsView: View {
    @ObservedObject var m: Store
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $m.tab) { Text("通用").tag(0); Text("模型").tag(1); Text("词表").tag(2); Text("试译").tag(3) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 320).padding(.top, 16).padding(.bottom, 4)
            Form {
                switch m.tab { case 0: general; case 1: models; case 2: glossary; default: tryout }
            }.formStyle(.grouped)
        }.frame(width: 560, height: m.preview ? 900 : 640)
    }

    @ViewBuilder var general: some View {
        if !m.ax {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.title2)
                    VStack(alignment: .leading, spacing: 2) { Text("还需要允许一次“辅助功能”").bold(); Text("在列表里打开“PressEn”，才能读取和填写输入框。").font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    Button("去允许") {
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        if !m.hasModel {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue).font(.title2)
                    VStack(alignment: .leading, spacing: 2) { Text("还需要下载翻译模型").bold(); Text("只需一次，约 \(ModelChoice.all[0].size)。之后翻译都在这台 Mac 上完成。").font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    if m.downloading == nil { Button("下载") { m.download(ModelChoice.all[0]) }.buttonStyle(.borderedProminent) }
                }
                downloadStatus
            }
        }
        Section {
            LabeledContent("快捷键") {
                HStack {
                    if m.config.shortcut != .standard && !m.recording { Button("恢复默认") { m.config.shortcut = .standard; m.shortcutError = "" }.buttonStyle(.link) }
                    Button(m.recording ? "请按新的快捷键…" : m.config.shortcut.label) { m.record() }.help("点一下，再按新的快捷键。按 Esc 取消")
                }
            }
            if m.recording && m.shortcutError.isEmpty { Text("可以按组合键，也可以单独按一下右侧的 ⌘ 或 ⌥。按 Esc 取消").font(.callout).foregroundStyle(.secondary) }
            if !m.shortcutError.isEmpty { Text(m.shortcutError).font(.callout).foregroundStyle(.red) }
            Toggle("暂停使用", isOn: $m.config.paused)
        }
        Section("按下快捷键后") {
            Picker("", selection: $m.config.autoSend) {
                Text("翻译并直接发送").tag(true)
                Text("只翻译，我检查后再发送").tag(false)
            }.pickerStyle(.radioGroup).labelsHidden()
            Toggle(isOn: $m.config.confirmRisky) {
                Text("重要操作先让我检查"); Text("提到删除、付款、发布等字眼时，不直接发送")
            }.disabled(!m.config.autoSend)
        }
        Section {
            ForEach(m.config.terminals, id: \.self) { id in
                if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
                    LabeledContent { Text("用于下面的终端 AI 工具").foregroundStyle(.secondary) } label: { AppLabel(id: id) }
                }
            }
            ForEach(m.config.apps) { a in
                HStack {
                    AppLabel(id: a.id); Spacer()
                    if documentApps.contains(a.id) { Text("只翻译选中的文字").foregroundStyle(.secondary) }
                    else {
                        Picker("", selection: Binding(get: { a.usesSelection ? 2 : a.reviewOnly == true ? 1 : 0 }, set: { v in edit(a.id) { $0.reviewOnly = v == 1; $0.selection = v == 2 } })) {
                            Text("按设置发送").tag(0); Text("只翻译，不发送").tag(1); Text("只翻译选中的文字").tag(2)
                        }.labelsHidden().fixedSize().disabled(!a.on)
                    }
                    if !Config().apps.contains(where: { $0.id == a.id }) { Button { m.removeApp(a.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("从列表里移除") }
                    Toggle("", isOn: Binding(get: { a.on }, set: { v in edit(a.id) { $0.on = v } })).labelsHidden()
                }
            }
            Button("添加 App…") { m.addApp() }
            if !m.appMessage.isEmpty { Label(m.appMessage, systemImage: m.appOK ? "checkmark.circle.fill" : "info.circle.fill").font(.callout).foregroundStyle(m.appOK ? .green : .orange) }
        } header: { Text("在这些 App 里使用") } footer: { Text("浏览器里：ChatGPT、Claude 等聊天网页按设置发送；网页邮件和文档只翻译选中的文字；其他网页只翻译，不发送。").font(.callout).foregroundStyle(.secondary) }
        Section {
            ForEach(CLITool.allCases) { t in
                LabeledContent(t.name) {
                    switch m.tools[t] ?? .missing {
                    case .connected: Text("已连接").foregroundStyle(.secondary)
                    case .available: Button("连接") { m.connect(t) }.help("在它的设置里加上翻译快捷键，原设置会先备份")
                    case .missing: Text("没有安装").foregroundStyle(.secondary)
                    }
                }
            }
            if !m.toolMessage.isEmpty { Label(m.toolMessage, systemImage: m.toolFailed ? "info.circle.fill" : "checkmark.circle.fill").font(.callout).foregroundStyle(m.toolFailed ? .orange : .green) }
        } header: { Text("终端里的 AI 工具") } footer: { Text("通过 SSH 连到别的电脑后，在那边运行的工具不支持。").font(.callout).foregroundStyle(.secondary) }
    }

    func edit(_ id: String, _ f: (inout AppItem) -> Void) { if let i = m.config.apps.firstIndex(where: { $0.id == id }) { f(&m.config.apps[i]) } }

    @ViewBuilder var models: some View {
        Section("翻译模型") {
            Picker("", selection: Binding(get: { m.model }, set: { m.apply(model: $0, idle: m.idle) })) {
                ForEach(ModelChoice.all) { c in
                    VStack(alignment: .leading, spacing: 1) { Text(c.name); Text(c.installed ? c.note : c.note + "，还没下载").font(.callout).foregroundStyle(.secondary) }
                        .padding(.vertical, 3).tag(c.id).disabled(!c.installed)
                }
            }.pickerStyle(.radioGroup).labelsHidden().disabled(m.switching)
            ForEach(ModelChoice.all.filter { !$0.installed && m.downloading == nil }) { c in Button("下载\(c.name)，\(c.size)") { m.download(c) } }
            downloadStatus
        }
        Section {
            Picker("不用时释放内存", selection: Binding(get: { m.idle }, set: { m.apply(model: m.model, idle: $0) })) {
                Text("2 分钟后").tag(120); Text("10 分钟后").tag(600); Text("30 分钟后").tag(1800); Text("从不").tag(-1)
            }.disabled(m.switching)
            LabeledContent("状态") {
                HStack(spacing: 6) {
                    if m.switching { ProgressView().controlSize(.small); Text("正在切换…") }
                    else { Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(m.ready ? .green : .orange); Text(m.ready ? ((m.memory ?? 0) < 1 ? "待命中" : "运行中") : "没有运行") }
                }
            }
            LabeledContent("当前内存") { Text(m.memory.map { String(format: "%.1f GB", $0) } ?? "–").monospacedDigit() }
            if !m.modelError.isEmpty { Text(m.modelError).foregroundStyle(.red) }
        } footer: { Text("翻译在这台 Mac 上完成，不联网。释放内存后，第一次翻译会多等一会儿。").font(.callout).foregroundStyle(.secondary) }
    }

    @ViewBuilder var downloadStatus: some View {
        if m.downloading != nil {
            ProgressView(value: m.progress) { Text(m.progress >= 1 ? "正在校验…" : "正在下载 \(Int(m.progress * 100))%").font(.callout).monospacedDigit() }
        }
        if !m.downloadError.isEmpty { Text(m.downloadError).font(.callout).foregroundStyle(.red) }
    }

    @ViewBuilder var glossary: some View {
        Section {
            HStack {
                TextField("", text: $m.newZh, prompt: Text("中文，如 长白山")).labelsHidden()
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField("", text: $m.newEn, prompt: Text("英文，如 Changbai Mountain")).labelsHidden().onSubmit { m.addTerm() }
                Button("添加") { m.addTerm() }
            }
            if !m.termError.isEmpty { Text(m.termError).font(.callout).foregroundStyle(.red) }
        } footer: { Text("人名、地名、酒店名写在这里，翻译时会照用。").font(.callout).foregroundStyle(.secondary) }
        Section("已有 \(m.terms.count) 个") {
            if m.terms.isEmpty { Text("还没有词条").foregroundStyle(.secondary) }
            ForEach(m.terms) { t in
                HStack {
                    Text(t.zh); Image(systemName: "arrow.right").foregroundStyle(.tertiary); Text(t.en); Spacer()
                    Button { m.removeTerm(t) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("删除“\(t.zh)”")
                }
            }
        }
    }

    @ViewBuilder var tryout: some View {
        Section("中文") {
            TextEditor(text: $m.tryText).font(.body).frame(height: 130).scrollContentBackground(.hidden)
            HStack { Text("只在这里显示，不会发送。").font(.callout).foregroundStyle(.secondary); Spacer(); Button("翻译") { m.tryIt() }.keyboardShortcut(.return, modifiers: .command).disabled(m.trying) }
        }
        Section("英文") {
            if m.trying { ProgressView().controlSize(.small) }
            else { ScrollView { Text(m.tryResult.isEmpty ? "译文会显示在这里" : m.tryResult).foregroundStyle(m.tryResult.isEmpty ? .secondary : .primary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 150) }
        }
    }
}

struct AppLabel: View {
    let id: String; var suffix = ""
    static func name(_ u: URL) -> String { FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "") }
    var body: some View {
        let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        HStack(spacing: 8) {
            Image(nsImage: u.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!).resizable().frame(width: 20, height: 20)
            Text((u.map(Self.name) ?? id) + (suffix.isEmpty ? "" : " " + suffix))
        }
    }
}

/// 开发用：把每一页画成图片检查排版
@MainActor func snapshot(_ dir: String) {
    let s = Store(); s.preview = true; s.reload(); s.ready = true; s.memory = 3.5
    s.ax = true; s.add(id: "com.tencent.xinWeChat", name: "微信"); s.add(id: "com.apple.mail", name: "邮件")
    s.tryText = "先不要发布，也不要删除任何文件"; s.tryResult = "Don't publish yet, and don't delete any files."
    for dark in [false, true] {
        for t in 0..<4 {
            s.tab = t
            let v = NSHostingView(rootView: SettingsView(m: s))
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = v; v.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            w.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: r) }
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(dark ? "dark" : "light")-\(t).png"))
        }
    }
}
