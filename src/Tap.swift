import AppKit
import Carbon.HIToolbox

/// 识别“单独按一下修饰键”：快速按下并松开，中间没有按别的键、点鼠标或滚动
struct TapDetector {
    static let limit = 0.4
    /// 按键码 → 该键自己的标志位（能分左右）
    static let bits: [Int: UInt] = [kVK_Control: 0x1, kVK_Shift: 0x2, kVK_RightShift: 0x4, kVK_Command: 0x8, kVK_RightCommand: 0x10, kVK_Option: 0x20, kVK_RightOption: 0x40, kVK_RightControl: 0x2000, kVK_Function: 0x80_0000]
    static let all = bits.values.reduce(0, |)
    static let events: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
    private var down: (key: Int, at: TimeInterval)?

    /// 返回被单独按了一下的键
    mutating func modifier(_ key: Int, flags: UInt, at t: TimeInterval) -> Int? {
        guard let bit = Self.bits[key] else { down = nil; return nil }
        let held = flags & Self.all
        if held == bit { down = (key, t); return nil }
        defer { down = nil }
        guard held == 0, let d = down, d.key == key, t - d.at <= Self.limit else { return nil }
        return key
    }
    mutating func cancel() { down = nil }

    mutating func feed(_ e: NSEvent) -> Int? {
        guard e.type == .flagsChanged else { cancel(); return nil }
        let began = down?.at
        guard let k = modifier(Int(e.keyCode), flags: e.modifierFlags.rawValue, at: e.timestamp), let began else { return nil }
        // ⌘ + Tab 等被系统收走的组合看不到按键事件，用最近一次按键的时间再确认
        let now = ProcessInfo.processInfo.systemUptime
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) > now - began ? k : nil
    }
}
