// KeymapModels.swift
// 基于物理 keyCode + 修饰键定义快捷键模型，支持精确匹配与剥离“跳转选中修饰键”匹配

import AppKit
import Carbon.HIToolbox
import Foundation

// 单个按键绑定，用物理 keyCode + 可读字符标签 + 修饰键表示
struct KeyBinding: Codable, Equatable, Hashable {
    let keyCode: UInt16
    let keyLabel: String
    let modifiers: [KeyModifier]

    // 按苹果标准顺序 ⌃⌥⇧⌘ 拼接展示文本
    var displayName: String {
        let prefix = modifiers
            .sorted(by: { $0.sortOrder < $1.sortOrder })
            .map(\.symbol)
            .joined()
        return prefix + keyLabel
    }

    // 组合后的 NSEvent 修饰键标志位
    var nsModifiers: NSEvent.ModifierFlags {
        modifiers.reduce(into: NSEvent.ModifierFlags()) { partial, item in
            partial.insert(item.nsFlag)
        }
    }

    // 判断当前键盘事件是否精确命中此绑定
    func matches(_ event: NSEvent) -> Bool {
        let eventMods = KeyModifier.normalize(event.modifierFlags)
        return event.keyCode == keyCode && eventMods == nsModifiers
    }

    // 剥离额外的“跳转时同时选中”修饰键后判断是否命中光标跳转绑定
    func matches(_ event: NSEvent, withExtraModifier extraModifier: KeyModifier) -> Bool {
        guard event.keyCode == keyCode else {
            return false
        }
        // 若命令本身已包含该修饰键，则不作为额外扩选触发，避免与 ⇧⌘[ 等组合冲突
        guard !modifiers.contains(extraModifier) else {
            return false
        }
        let eventMods = KeyModifier.normalize(event.modifierFlags)
        guard eventMods.contains(extraModifier.nsFlag) else {
            return false
        }
        let stripped = eventMods.subtracting(extraModifier.nsFlag)
        return stripped == nsModifiers
    }

    // 从一次真实的 NSEvent.keyDown 录制生成 KeyBinding；纯修饰键或空键不生成
    static func from(event: NSEvent) -> KeyBinding? {
        // 过滤纯修饰键自身的 keyDown（例如单独按下 Shift/Command/Fn）
        let pureModifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        guard !pureModifierKeyCodes.contains(event.keyCode) else {
            return nil
        }

        let mods = KeyModifier.from(flags: event.modifierFlags)
        let label = readableKeyLabel(for: event)
        return KeyBinding(keyCode: event.keyCode, keyLabel: label, modifiers: mods)
    }

    // 把物理 keyCode 或 charactersIgnoringModifiers 转成直观按键名称
    private static func readableKeyLabel(for event: NSEvent) -> String {
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: "↩"
        case kVK_Escape: "⎋"
        case kVK_Tab: "⇥"
        case kVK_Space: "Space"
        case kVK_Delete: "⌫"
        case kVK_ForwardDelete: "⌦"
        case kVK_LeftArrow: "←"
        case kVK_RightArrow: "→"
        case kVK_UpArrow: "↑"
        case kVK_DownArrow: "↓"
        case kVK_Home: "↖"
        case kVK_End: "↘"
        case kVK_PageUp: "⇞"
        case kVK_PageDown: "⇟"
        case kVK_ANSI_LeftBracket: "["
        case kVK_ANSI_RightBracket: "]"
        case kVK_ANSI_Slash: "/"
        case kVK_ANSI_Backslash: "\\"
        case kVK_ANSI_Comma: ","
        case kVK_ANSI_Period: "."
        case kVK_ANSI_Semicolon: ";"
        case kVK_ANSI_Quote: "'"
        case kVK_ANSI_Minus: "-"
        case kVK_ANSI_Equal: "="
        case kVK_ANSI_Grave: "`"
        case kVK_F1: "F1"
        case kVK_F2: "F2"
        case kVK_F3: "F3"
        case kVK_F4: "F4"
        case kVK_F5: "F5"
        case kVK_F6: "F6"
        case kVK_F7: "F7"
        case kVK_F8: "F8"
        case kVK_F9: "F9"
        case kVK_F10: "F10"
        case kVK_F11: "F11"
        case kVK_F12: "F12"
        default:
            {
                let raw = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !raw.isEmpty {
                    return raw.uppercased()
                }
                return "Key(\(event.keyCode))"
            }()
        }
    }
}

// 四个标准修饰键
enum KeyModifier: String, CaseIterable, Codable, Hashable, Identifiable {
    case control
    case option
    case shift
    case command

    var id: String { rawValue }

    // 转成 AppKit NSEvent.ModifierFlags
    var nsFlag: NSEvent.ModifierFlags {
        switch self {
        case .control: .control
        case .option: .option
        case .shift: .shift
        case .command: .command
        }
    }

    // 对应的展示符号
    var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }

    // 下拉选择框展示用的完整名称
    var dropdownLabel: String {
        switch self {
        case .shift: "⇧ Shift"
        case .control: "⌃ Control"
        case .option: "⌥ Option"
        case .command: "⌘ Command"
        }
    }

    // 排序权重
    var sortOrder: Int {
        switch self {
        case .control: 0
        case .option: 1
        case .shift: 2
        case .command: 3
        }
    }

    // 只提取关心的主修饰键，屏蔽 CapsLock/NumericPad/Function 等干扰位
    static func normalize(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection([.control, .option, .shift, .command])
    }

    // 从 NSEvent.ModifierFlags 解析出排序后的修饰键数组
    static func from(flags: NSEvent.ModifierFlags) -> [KeyModifier] {
        let normalized = normalize(flags)
        return KeyModifier.allCases
            .filter { normalized.contains($0.nsFlag) }
            .sorted { $0.sortOrder < $1.sortOrder }
    }
}

// 全局“取消选区/多光标”快捷预设（供侧边栏快速切换）
enum CancelKeyPreset: String, CaseIterable, Identifiable {
    case escape
    case ctrlEscape
    case altEscape
    case shiftEscape

    var id: String { rawValue }

    var binding: KeyBinding {
        switch self {
        case .escape:
            KeyBinding(keyCode: UInt16(kVK_Escape), keyLabel: "⎋", modifiers: [])
        case .ctrlEscape:
            KeyBinding(keyCode: UInt16(kVK_Escape), keyLabel: "⎋", modifiers: [.control])
        case .altEscape:
            KeyBinding(keyCode: UInt16(kVK_Escape), keyLabel: "⎋", modifiers: [.option])
        case .shiftEscape:
            KeyBinding(keyCode: UInt16(kVK_Escape), keyLabel: "⎋", modifiers: [.shift])
        }
    }

    var label: String {
        switch self {
        case .escape: "⎋ Esc"
        default: binding.displayName
        }
    }
}
