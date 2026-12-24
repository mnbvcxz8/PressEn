import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

func log(_ s: String) { // 只记结果，不记内容
    let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ZhEn.log")
    let line = "\(Date().formatted(.iso8601)) \(s)\n"
    if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    else { try? line.write(to: u, atomically: true, encoding: .utf8) }
}
func ms(_ n: Int) async { try? await Task.sleep(for: .milliseconds(n)) }

// MARK: 按键与剪贴板
func press(_ key: Int, _ flags: CGEventFlags = []) {
    let src = CGEventSource(stateID: .privateState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }
}

@MainActor struct Clipboard {
    let items: [[NSPasteboard.PasteboardType: Data]]
    static var pb: NSPasteboard { .general }
    init() {
        items = (Self.pb.pasteboardItems ?? []).map { i in
            Dictionary(i.types.compactMap { t in i.data(forType: t).map { (t, $0) } }, uniquingKeysWith: { a, _ in a })
        }
    }
    func restore() {
        Self.pb.clearContents()
        Self.pb.writeObjects(items.map { d in
            let i = NSPasteboardItem(); d.forEach { i.setData($1, forType: $0) }; return i
        })
    }
    static func put(_ s: String) {
        pb.clearContents()
        let i = NSPasteboardItem()
        i.setString(s, forType: .string)
        i.setData(Data(), forType: .init("org.nspasteboard.TransientType")) // 剪贴板历史工具会忽略
        i.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        pb.writeObjects([i])
    }
}

// MARK: 界面
@MainActor final class HUD {
    private var panel: NSPanel?
    private var seq = 0
    func show(_ s: String, seconds: Double = 2.5) {
        hide()
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: 14, weight: .medium); l.textColor = .labelColor; l.alignment = .center
        l.preferredMaxLayoutWidth = 420
        let sz = l.fittingSize
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: sz.width + 40, height: sz.height + 24), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let v = NSVisualEffectView(frame: p.contentLayoutRect); v.material = .hudWindow; v.state = .active; v.wantsLayer = true; v.layer?.cornerRadius = 12
        l.frame = NSRect(x: 20, y: 12, width: sz.width, height: sz.height); v.addSubview(l)
        p.contentView = v; p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar; p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let f = NSScreen.main?.visibleFrame { p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.minY + 120)) }
        p.orderFrontRegardless(); panel = p
        seq += 1; let n = seq
        Task { await ms(Int(seconds * 1000)); if n == self.seq { self.hide() } }
    }
    func hide() { panel?.orderOut(nil); panel = nil }
}

// MARK: 主流程
struct Stop: Error { let msg: String }

@MainActor final class Engine {
    let hud = HUD()
    var busy = false
    /// 只存在内存里，退出就清空
    var history: [(zh: String, en: String)] = []

    static func focused(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &v) == .success, let v else { return nil }
        return (v as! AXUIElement)
    }
    static func attr(_ e: AXUIElement, _ a: String) -> String? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v as? String : nil
    }
    static func isInput(_ e: AXUIElement) -> Bool {
        if attr(e, kAXSubroleAttribute) == kAXSecureTextFieldSubrole { return false }
        return [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(attr(e, kAXRoleAttribute) ?? "")
    }
    func input(_ pid: pid_t) async throws -> AXUIElement {
        if let e = Self.focused(pid), Self.isInput(e) { return e }
        // Electron 默认不开放输入框信息，第一次用时打开
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
        for _ in 0..<15 {
            await ms(100)
            if let e = Self.focused(pid), Self.isInput(e) { return e }
        }
        let e = Self.focused(pid)
        log("no input: \(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?") role=\(e.flatMap { Self.attr($0, kAXRoleAttribute) } ?? "nil")")
        throw Stop(msg: "没有找到输入框，请先点一下输入框再按")
    }
    /// 当前网页的域名。只用来判断用法，不记录
    static func host(_ pid: pid_t) -> String? {
        var e = focused(pid), found: String?, n = 0
        while let x = e, n < 60 {
            var v: CFTypeRef?
            if attr(x, kAXRoleAttribute) == "AXWebArea", AXUIElementCopyAttributeValue(x, kAXURLAttribute as CFString, &v) == .success, let h = (v as? URL)?.host { found = h }
            var p: CFTypeRef?
            e = AXUIElementCopyAttributeValue(x, kAXParentAttribute as CFString, &p) == .success ? (p as! AXUIElement) : nil; n += 1
        }
        return found
    }
    func waitKeysUp() async {
        for _ in 0..<60 {
            if CGEventSource.flagsState(.combinedSessionState).intersection([.maskAlternate, .maskCommand, .maskShift, .maskControl]).isEmpty { return }
            await ms(25)
        }
    }
    func front(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

    func readAll() async -> String? {
        let pb = NSPasteboard.general
        pb.clearContents(); let c = pb.changeCount
        press(kVK_ANSI_A, .maskCommand); await ms(60); press(kVK_ANSI_C, .maskCommand)
        for _ in 0..<40 { await ms(20); if pb.changeCount != c, let s = pb.string(forType: .string) { return s } }
        return nil
    }
    static func squash(_ s: String) -> String { String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    func translate(_ s: String) async throws -> (text: String, check: Bool) {
        do { return try await translateDetailed(s) }
        catch let e as URLError where e.code == .cannotConnectToHost { throw Stop(msg: ModelChoice.all.contains(where: \.installed) ? "本机翻译模型没有运行，没有发送" : "翻译模型还没下载，请从菜单栏打开“设置…”") }
        catch { throw Stop(msg: "翻译失败，没有发送：\(error.localizedDescription)") }
    }

    func runInput(pid: pid_t, reviewOnly: Bool) async -> String {
        guard !busy else { return "busy" }
        busy = true; defer { busy = false }
        let saved = Clipboard()
        defer { saved.restore() }
        let t0 = Date()
        do {
            guard AXIsProcessTrusted() else { throw Stop(msg: "还没有辅助功能权限，请从菜单栏打开“设置…”") }
            await waitKeysUp()
            let el = try await input(pid)
            guard let text = await readAll(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Stop(msg: "输入框是空的") }
            guard text.count <= 8000 else { press(kVK_RightArrow); throw Stop(msg: "内容超过 8000 字，没有处理") }
            var send = !reviewOnly, translated = false, check = false
            if hasHan(text) {
                hud.show("翻译中…", seconds: 30)
                let en: String
                do { (en, check) = try await translate(text) } catch { if front(pid) { press(kVK_RightArrow) }; throw error }
                func same() -> Bool { front(pid) && Self.focused(pid).map { CFEqual($0, el) } == true }
                guard same() else { throw Stop(msg: "你切换了窗口或输入框，没有发送") }
                guard await readAll() == text, same() else { throw Stop(msg: "翻译期间内容有改动，没有发送") }
                history = Array(([(text, en)] + history).prefix(10)); translated = true
                send = !reviewOnly && !check && Config.load().sendsNow(text)
                Clipboard.put(en); press(kVK_ANSI_V, .maskCommand); await ms(250)
                guard same() else { throw Stop(msg: "你切换了窗口，译文没有发送") }
                guard let now = await readAll(), Self.squash(now) == Self.squash(en) else { throw Stop(msg: "译文没有正确填进去，没有发送。中文原文在菜单栏“最近的中文原文”里") }
                guard same() else { throw Stop(msg: "你切换了窗口，译文没有发送") }
            }
            press(kVK_RightArrow); await ms(80)
            if send { press(kVK_Return); await ms(80) }
            if translated && !send { hud.show(check ? "有几个词没译出来，请检查" : reviewOnly ? "已翻译，请检查" : "已翻译，检查后按回车发送", seconds: check ? 5 : 3) } else { hud.hide() }
            log("\(send ? "ok" : "filled") input \(Int(Date().timeIntervalSince(t0) * 1000))ms")
            return "ok"
        } catch {
            let m = (error as? Stop)?.msg ?? error.localizedDescription
            hud.show(m, seconds: 4); log("stop: \(m)")
            return m
        }
    }

    /// 只翻译选中的文字，适合邮件、文档
    func runSelection(pid: pid_t) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let saved = Clipboard()
        defer { saved.restore() }
        let pb = NSPasteboard.general
        func copy() async -> String? {
            pb.clearContents(); let c = pb.changeCount
            press(kVK_ANSI_C, .maskCommand)
            for _ in 0..<25 { await ms(20); if pb.changeCount != c, let s = pb.string(forType: .string) { return s } }
            return nil
        }
        do {
            guard AXIsProcessTrusted() else { throw Stop(msg: "还没有辅助功能权限，请从菜单栏打开“设置…”") }
            await waitKeysUp()
            let el = Self.focused(pid), role = el.flatMap { Self.attr($0, kAXRoleAttribute) } ?? "nil"
            log("selection role=\(role)")
            // 在邮件列表、文件列表上粘贴会复制条目，必须排除
            if [kAXTableRole, kAXOutlineRole, kAXRowRole, kAXCellRole, kAXListRole, kAXBrowserRole, kAXButtonRole, "AXLink"].contains(role) || el.flatMap({ Self.attr($0, kAXSubroleAttribute) }) == kAXSecureTextFieldSubrole { throw Stop(msg: "请先在正文里选中要翻译的文字") }
            func same() -> Bool {
                guard front(pid) else { return false }
                guard let el else { return Self.focused(pid) == nil }
                return Self.focused(pid).map { CFEqual($0, el) } == true
            }
            guard let text = await copy(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Stop(msg: "请先选中要翻译的文字") }
            guard hasHan(text) else { throw Stop(msg: "选中的内容里没有中文") }
            guard text.count <= 8000 else { throw Stop(msg: "内容超过 8000 字，没有处理") }
            hud.show("翻译中…", seconds: 30)
            let (en, check) = try await translate(text)
            guard same(), await copy() == text, same() else { throw Stop(msg: "翻译期间换了窗口或选中的内容，没有改动") }
            history = Array(([(text, en)] + history).prefix(10))
            Clipboard.put(en); press(kVK_ANSI_V, .maskCommand); await ms(300)
            if front(pid), await copy() == text { throw Stop(msg: "这里不能编辑，没有改动") }
            hud.show(check ? "已翻译，有几个词没译出来，请检查" : "已翻译选中的文字，按 ⌘Z 可撤销", seconds: check ? 5 : 3); log("ok selection")
        } catch {
            let m = (error as? Stop)?.msg ?? error.localizedDescription
            hud.show(m, seconds: 4); log("stop selection: \(m)")
        }
    }

    /// 终端里由 Claude Code 就地翻译。系统“终端”默认传不了 ⌥回车，改发它自带的 ⌃G
    func forwardToTerminal(pid: pid_t, id: String) async {
        guard AXIsProcessTrusted() else { hud.show("还没有辅助功能权限，请从菜单栏打开“设置…”", seconds: 4); return }
        await waitKeysUp()
        guard front(pid) else { return }
        if id == "com.apple.Terminal" { press(kVK_ANSI_G, .maskControl) } else { press(kVK_Return, .maskAlternate) }
        log("forward \(id)")
    }
}

// MARK: 应用
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let engine = Engine()
    let store = Store()
    var status: NSStatusItem!
    var hotKey: EventHotKeyRef?
    var hotKeyFor: Shortcut?
    var tapMonitor: Any?
    var tap = TapDetector()
    var window: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        if Setup.notInstalled {
            let a = NSAlert(); a.messageText = "请先安装 PressEn"; a.informativeText = "把 PressEn 拖到“应用程序”文件夹，再从那里打开。"; a.addButton(withTitle: "好")
            NSApp.activate(ignoringOtherApps: true); a.runModal(); exit(0)
        }
        Config.writeDefaults(); Setup.prepareFiles(); store.reload()
        Task.detached { await Setup.prepareModel() }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let icon = NSImage(named: "PressEnTemplate") {
            icon.isTemplate = true
            icon.size = NSSize(width: 18, height: 18)
            status.button?.image = icon
        } else {
            status.button?.title = "译"
        }
        status.button?.toolTip = "PressEn"
        status.button?.setAccessibilityLabel("PressEn")
        let m = NSMenu(); m.delegate = self; m.autoenablesItems = false; status.menu = m

        let main = NSMenu()
        let app = NSMenuItem(), am = NSMenu()
        am.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        am.addItem(withTitle: "退出 PressEn", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = am; main.addItem(app)
        let e = NSMenuItem(), em = NSMenu(title: "编辑")
        em.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        em.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        em.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        em.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        em.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        e.submenu = em; main.addItem(e); NSApp.mainMenu = main

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, p in
            let d = Unmanaged<AppDelegate>.fromOpaque(p!).takeUnretainedValue()
            MainActor.assumeIsolated { d.fire() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHotKey() }
        }
        store.onChange = { [weak self] in self?.updateHotKey(); self?.refreshIcon() }
        updateHotKey(); refreshIcon()
        if !AXIsProcessTrusted() || !store.hasModel { openSettings() }
        log("start 2.8 icon=\(status.button?.image != nil) ax=\(AXIsProcessTrusted())")
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows f: Bool) -> Bool { openSettings(); return false }

    func refreshIcon() { status.button?.appearsDisabled = store.config.paused }

    /// 只在名单里的 App 占用快捷键，别的 App 不受影响
    func updateHotKey() {
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let c = Config.load()
        let input = c.apps.contains { $0.id == id && $0.on }
        // Motty 本来就能把 ⌥回车 传给 Claude Code，不用经手
        let terminal = c.terminals.contains(id) && (c.shortcut != .standard || id == "com.apple.Terminal")
        let on = !c.paused && (input || terminal), want = on && !c.shortcut.isTap
        updateTap(on && c.shortcut.isTap && AXIsProcessTrusted() ? c.shortcut.keyCode : nil)
        if let h = hotKey, !want || hotKeyFor != c.shortcut { UnregisterEventHotKey(h); hotKey = nil }
        if want, hotKey == nil {
            let r = RegisterEventHotKey(UInt32(c.shortcut.keyCode), UInt32(c.shortcut.modifiers), EventHotKeyID(signature: 0x5A48454E, id: 1), GetApplicationEventTarget(), 0, &hotKey)
            hotKeyFor = c.shortcut
            if r != noErr { log("hotkey failed \(r)") }
        }
    }
    /// 只旁听，不拦截按键
    private func updateTap(_ key: Int?) {
        if let t = tapMonitor { NSEvent.removeMonitor(t); tapMonitor = nil }
        tap.cancel()
        guard let key else { return }
        tapMonitor = NSEvent.addGlobalMonitorForEvents(matching: TapDetector.events) { [weak self] e in
            MainActor.assumeIsolated { if let self, self.tap.feed(e) == key { self.fire() } }
        }
    }
    func fire() {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return }
        let pid = app.processIdentifier
        let c = Config.load()
        if c.terminals.contains(id) { Task { await engine.forwardToTerminal(pid: pid, id: id) } }
        else {
            let a = c.apps.first { $0.id == id }
            let site = browsers.contains(id) ? siteKind(Engine.host(pid)) : nil
            if let site { log("site \(site)") }
            if a?.usesSelection == true || site == .document { Task { await engine.runSelection(pid: pid) } }
            else { Task { _ = await engine.runInput(pid: pid, reviewOnly: a?.reviewOnly == true || site == .other) } }
        }
    }

    // 每次打开菜单时重建，状态总是最新
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let c = store.config
        func add(_ t: String, _ a: Selector?, on: Bool = false, icon: String? = nil, to menu: NSMenu? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; i.isEnabled = a != nil; i.state = on ? .on : .off
            if let icon { i.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
            (menu ?? m).addItem(i); return i
        }
        if !AXIsProcessTrusted() { _ = add("需要允许辅助功能…", #selector(openSettings), icon: "exclamationmark.triangle") }
        else { _ = add(c.paused ? "已暂停" : "\(c.shortcut.label)：\(c.autoSend ? "翻译并发送" : "翻译，检查后发送")", nil) }
        m.addItem(.separator())
        _ = add("翻译后直接发送", #selector(setAuto), on: c.autoSend)
        _ = add("翻译后先检查", #selector(setReview), on: !c.autoSend)
        m.addItem(.separator())
        let h = add("最近的中文原文", engine.history.isEmpty ? nil : #selector(noop), icon: "clock"); 
        if !engine.history.isEmpty {
            let sub = NSMenu(); sub.autoenablesItems = false
            for (n, x) in engine.history.enumerated() {
                let one = x.zh.replacingOccurrences(of: "\n", with: " ")
                let i = add(one.count > 28 ? one.prefix(28) + "…" : one, #selector(copyHistory(_:)), to: sub); i.tag = n; i.toolTip = x.en
            }
            sub.addItem(.separator()); _ = add("点一下即可复制，退出后清空", nil, to: sub)
            h.submenu = sub
        }
        _ = add(c.paused ? "继续使用" : "暂停", #selector(togglePause), icon: c.paused ? "play" : "pause")
        let s = add("设置…", #selector(openSettings), icon: "gearshape"); s.keyEquivalent = ","
        m.addItem(.separator())
        let q = NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); m.addItem(q)
    }
    @objc func noop() {}
    @objc func setAuto() { store.config.autoSend = true }
    @objc func setReview() { store.config.autoSend = false }
    @objc func togglePause() { store.config.paused.toggle() }
    @objc func copyHistory(_ i: NSMenuItem) {
        guard engine.history.indices.contains(i.tag) else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(engine.history[i.tag].zh, forType: .string); engine.hud.show("已复制中文原文")
    }

    @objc func openSettings() {
        // 等菜单收起再开窗；窗口打开期间临时变成普通 App，否则系统可能不让它到最前面
        DispatchQueue.main.async { [self] in
            if window == nil {
                let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(m: store)))
                w.title = "PressEn"; w.styleMask = [.titled, .closable, .miniaturizable]; w.isReleasedWhenClosed = false
                w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]; w.delegate = self; w.center(); window = w
            }
            guard let w = window else { return }
            store.reload(); store.startPolling()
            NSApp.setActivationPolicy(.regular)
            if w.isMiniaturized { w.deminiaturize(nil) }
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(w.frame) }) { w.center() }
            w.makeKeyAndOrderFront(nil); w.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            log("settings visible=\(w.isVisible)")
        }
    }
    func windowWillClose(_ n: Notification) { store.stopPolling(); store.cancelRecording(); NSApp.setActivationPolicy(.accessory) }
}

/// 开发用：查看某个 App 当前输入框的类型，只记类型，不读内容
@MainActor func inspect(_ id: String, _ out: String) {
    var o = ["trusted \(AXIsProcessTrusted())"]
    if let p = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier { let h = Engine.host(p); o.append("host found=\(h != nil) kind=\(siteKind(h))") }
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
        let pid = app.processIdentifier, root = AXUIElementCreateApplication(pid)
        for flag in ["", "AXManualAccessibility", "AXEnhancedUserInterface"] {
            if flag == "AXEnhancedUserInterface" { break }
            if !flag.isEmpty { o.append("set \(flag) \(AXUIElementSetAttributeValue(root, flag as CFString, kCFBooleanTrue).rawValue)"); usleep(800_000) }
            var v: CFTypeRef?
            let r = AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &v); o.append("focused err=\(r.rawValue)")
            var e = v.map { $0 as! AXUIElement }, depth = 0
            while let x = e, depth < 14 {
                var names: CFArray?; AXUIElementCopyAttributeNames(x, &names)
                let set = ((names as? [String]) ?? []).filter { n in var b: DarwinBoolean = false; return AXUIElementIsAttributeSettable(x, n as CFString, &b) == .success && b.boolValue }
                o.append("\(depth) \(Engine.attr(x, kAXRoleAttribute) ?? "-")/\(Engine.attr(x, kAXSubroleAttribute) ?? "-") settable=\(depth < 2 ? set : [])")
                var p: CFTypeRef?; e = AXUIElementCopyAttributeValue(x, kAXParentAttribute as CFString, &p) == .success ? (p as! AXUIElement) : nil; depth += 1
            }
        }
    } else { o.append("not running") }
    try? o.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
}

@main struct Main {
    static func main() {
        let a = CommandLine.arguments
        func run(_ f: @escaping () async throws -> Int32) -> Never {
            Task { do { exit(try await f()) } catch { FileHandle.standardError.write(Data("ERR \(error.localizedDescription)\n".utf8)); exit(1) } }
            dispatchMain()
        }
        if a.count > 1, a[1] == "--translate" { run { for s in a.dropFirst(2) { print(try await translateText(s)) }; return 0 } }
        // 供 Claude Code 的外部编辑器用。返回 10 = 可以直接发送，0 = 不发送
        if a.count > 2, a[1] == "--editor" {
            run {
                let u = URL(fileURLWithPath: a[2]); let zh = try String(contentsOf: u, encoding: .utf8); let c = Config.load()
                if c.paused || zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return 0 }
                if !hasHan(zh) { return 10 }
                let r = try await translateDetailed(zh); try r.text.write(to: u, atomically: false, encoding: .utf8)
                return !r.check && c.sendsNow(zh) ? 10 : 0
            }
        }
        if a.count > 2, a[1] == "--connect", let t = CLITool(rawValue: a[2]) { let e = t.connect(); print(e.isEmpty ? "ok" : e, t.state); exit(e.isEmpty ? 0 : 1) }
        if a.count > 2, a[1] == "--submit", let p = pid_t(a[2]) { exit(submitInTerminal(editor: p)) }
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            if a.count > 3, a[1] == "--inspect" { inspect(a[2], a[3]); exit(0) }
            if a.count > 2, a[1] == "--snapshot" { snapshot(a[2]); exit(0) }
            let d = AppDelegate()
            app.delegate = d; app.setActivationPolicy(.accessory)
            withExtendedLifetime(d) { app.run() }
        }
    }
}
