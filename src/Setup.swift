import AppKit
import CryptoKit
import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser
let runtimeDir = home.appendingPathComponent(".local/share/zh-en")

/// 首次安装与每次启动时的自检：补齐缺的，不动已有的设置
enum Setup {
    static let loginPlist = home.appendingPathComponent("Library/LaunchAgents/work.gistory.zhen.plist")
    static var exec: String { Bundle.main.bundlePath + "/Contents/MacOS/PressEn" }
    static var helper: String { Bundle.main.bundlePath + "/Contents/Helpers/llama-server" }
    /// 在磁盘映像里直接打开，或被系统放到临时位置运行
    static var notInstalled: Bool { Bundle.main.bundlePath.hasPrefix("/Volumes/") || Bundle.main.bundlePath.contains("/AppTranslocation/") }
    static var installed: Bool { ["/Applications/", home.path + "/Applications/"].contains { Bundle.main.bundlePath.hasPrefix($0) } }

    static func readPlist(_ u: URL) -> [String: Any]? { (try? Data(contentsOf: u)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } }
    @discardableResult static func writePlist(_ p: [String: Any], _ u: URL) -> Bool {
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0) else { return false }
        return (try? d.write(to: u, options: .atomic)) != nil
    }

    /// 必须在第一次翻译之前调用
    static func prepareFiles() {
        let fm = FileManager.default
        try? fm.createDirectory(at: ModelChoice.dir, withIntermediateDirectories: true)
        let key = runtimeDir.appendingPathComponent("server.key")
        if !fm.fileExists(atPath: key.path) {
            let hex = SymmetricKey(size: .bits192).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
            fm.createFile(atPath: key.path, contents: Data((hex + "\n").utf8), attributes: [.posixPermissions: 0o600])
        }
        guard installed else { return }
        // 登录时启动。只写文件，下次登录生效
        if (readPlist(loginPlist)?["ProgramArguments"] as? [String]) != [exec] {
            var p = readPlist(loginPlist) ?? ["Label": "work.gistory.zhen", "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "LimitLoadToSessionType": "Aqua"]
            p["ProgramArguments"] = [exec]; writePlist(p, loginPlist)
        }
        if ClaudeLink.state == .connected { ClaudeLink.installScripts() }
    }
    /// 模型服务没登记，或还在用别处的程序时，换成 App 自带的
    static func prepareModel() async {
        guard installed else { return }
        let a = ModelService.args()
        let current = ModelService.value("-m").map { ($0 as NSString).lastPathComponent }
        guard let m = ModelChoice.all.first(where: { $0.id == current && $0.installed }) ?? ModelChoice.all.first(where: \.installed) else { return }
        if a.first != helper || m.id != current {
            log("model service \(await ModelService.apply(model: m.id, idle: ModelService.value("--sleep-idle-seconds").flatMap(Int.init) ?? 120) ? "ok" : "failed")")
        }
    }
}

/// 让终端里的 Claude Code 也能就地翻译
enum ClaudeLink {
    enum State { case connected, available, noClaude }
    static let dir = home.appendingPathComponent(".claude")
    static let settings = dir.appendingPathComponent("settings.json"), keys = dir.appendingPathComponent("keybindings.json")
    static let editor = runtimeDir.appendingPathComponent("zhen-editor"), cli = runtimeDir.appendingPathComponent("zhen-cli")

    /// 文件不存在返回空字典；内容读不懂返回 nil，绝不覆盖
    static func json(_ u: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: u.path) else { return [:] }
        return (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    static func chatKey(_ k: [String: Any]) -> String? {
        ((k["bindings"] as? [[String: Any]]) ?? []).filter { $0["context"] as? String == "Chat" }.compactMap { ($0["bindings"] as? [String: Any])?["alt+enter"] as? String }.last
    }
    static var state: State {
        guard FileManager.default.fileExists(atPath: dir.path) else { return .noClaude }
        let v = (json(settings)?["env"] as? [String: Any])?["VISUAL"] as? String
        return v == editor.path && chatKey(json(keys) ?? [:]) == "chat:externalEditor" ? .connected : .available
    }
    static func installScripts() {
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: cli.path)) != Setup.exec {
            try? fm.removeItem(at: cli); try? fm.createSymbolicLink(atPath: cli.path, withDestinationPath: Setup.exec)
        }
        guard let src = Bundle.main.url(forResource: "zhen-editor", withExtension: nil), let d = try? Data(contentsOf: src) else { return }
        if (try? Data(contentsOf: editor)) != d { try? d.write(to: editor, options: .atomic) }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: editor.path)
    }
    /// 返回空字符串表示成功
    static func connect() -> String {
        guard var s = json(settings), var k = json(keys) else { return "Claude Code 的设置文件格式不对，没有改动" }
        var env = s["env"] as? [String: Any] ?? [:]
        if let v = env["VISUAL"] as? String, v != editor.path { return "你已经给 Claude Code 设了别的编辑器，没有改动" }
        if let c = chatKey(k), c != "chat:externalEditor" { return "⌥ + 回车 在 Claude Code 里已有别的用途，没有改动" }
        installScripts()
        env["VISUAL"] = editor.path; s["env"] = env
        var b = k["bindings"] as? [[String: Any]] ?? []
        if let i = b.firstIndex(where: { $0["context"] as? String == "Chat" }) {
            var x = b[i]["bindings"] as? [String: Any] ?? [:]; x["alt+enter"] = "chat:externalEditor"; b[i]["bindings"] = x
        } else { b.append(["context": "Chat", "bindings": ["alt+enter": "chat:externalEditor"]]) }
        k["bindings"] = b
        do {
            for (u, o) in [(settings, s), (keys, k)] {
                if FileManager.default.fileExists(atPath: u.path) { // 留一份原件
                    let bak = u.appendingPathExtension("before-pressen")
                    if !FileManager.default.fileExists(atPath: bak.path) { try FileManager.default.copyItem(at: u, to: bak) }
                }
                try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]).write(to: u, options: .atomic)
            }
        } catch { return "没有写入成功：\(error.localizedDescription)" }
        return ""
    }
}

/// 替用户在同一个终端里按一次回车：等编辑器退出、Claude Code 收回终端后再按
func submitInTerminal(editor pid: pid_t) -> Int32 {
    signal(SIGHUP, SIG_IGN)
    let fd = open("/dev/tty", O_RDWR); guard fd >= 0 else { return 1 }
    func busy() -> Bool { var t = termios(); tcgetattr(fd, &t); return kill(pid, 0) == 0 || t.c_lflag & tcflag_t(ICANON) != 0 }
    let end = Date().addingTimeInterval(5)
    while Date() < end, busy() { usleep(20_000) }
    if busy() { return 1 }
    usleep(250_000)
    var c: CChar = 13
    return ioctl(fd, 0x8001_7472 /* TIOCSTI */, &c) == 0 ? 0 : 1
}

/// 下载模型：先用国内源，断了续传；不行再换备用源；校验通过才启用
final class ModelDownload: NSObject, URLSessionDownloadDelegate {
    private var cont: CheckedContinuation<URL, Error>?
    private var onProgress: ((Double) -> Void)?
    private let stage = ModelChoice.dir.appendingPathComponent("download.part")

    func fetch(_ m: ModelChoice, progress: @escaping (Double) -> Void) async throws {
        onProgress = progress
        let free = (try? ModelChoice.dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard free > m.bytes + 2_000_000_000 else { throw TranslateFailure(errorDescription: "硬盘空间不够，需要约 \(m.bytes / 1_000_000_000 + 2) GB") }
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil); defer { s.invalidateAndCancel() }
        var last: Error?
        for u in m.urls {
            var resume: Data?
            for _ in 0..<5 {
                do {
                    let r = resume
                    let f: URL = try await withCheckedThrowingContinuation { c in cont = c; (r.map { s.downloadTask(withResumeData: $0) } ?? s.downloadTask(with: u)).resume() }
                    guard try Self.sha256(f) == m.sha256 else { try? FileManager.default.removeItem(at: f); throw TranslateFailure(errorDescription: "下载的文件校验不通过") }
                    let to = ModelChoice.dir.appendingPathComponent(m.id)
                    try? FileManager.default.removeItem(at: to); try FileManager.default.moveItem(at: f, to: to); return
                } catch {
                    last = error; resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                    if !(error is URLError) { break }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
        throw last ?? TranslateFailure(errorDescription: "下载失败")
    }
    static func sha256(_ u: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
        var s = SHA256()
        while try autoreleasepool(invoking: { guard let d = try h.read(upToCount: 8 << 20), !d.isEmpty else { return false }; s.update(data: d); return true }) {}
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) { if e > 0 { onProgress?(Double(w) / Double(e)) } }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo l: URL) {
        let c = cont; cont = nil
        if let code = (t.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) { c?.resume(throwing: TranslateFailure(errorDescription: "下载源返回错误 \(code)")); return }
        do { try? FileManager.default.removeItem(at: stage); try FileManager.default.moveItem(at: l, to: stage); c?.resume(returning: stage) } catch { c?.resume(throwing: error) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if let e { let c = cont; cont = nil; c?.resume(throwing: e) } }
}
