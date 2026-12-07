// KeymapModels.swift
// 基于物理 keyCode + 修饰键定义快捷键模型，避免 macOS Option 组合键改写字符导致的匹配失效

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

    // 从一次真实的 NSEvent.keyDown 录制生成 KeyBinding；纯修饰键或空键不生成
    static func from(event: NSEvent) -> KeyBinding? {
        // 过滤纯修饰键自身的 keyDown（例如单独按下 Shift/Command）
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
        case kVK_Return, kVK_ANSI_KeypadEnter:
            return "↩"
        case kVK_Escape:
            return "⎋"
        case kVK_Tab:
            return "⇥"
        case kVK_Space:
            return "Space"
        case kVK_Delete:
            return "⌫"
        case kVK_ForwardDelete:
            return "⌦"
        case kVK_LeftArrow:
            return "←"
        case kVK_RightArrow:
            return "→"
        case kVK_UpArrow:
            return "↑"
        case kVK_DownArrow:
            return "↓"
        case kVK_Home:
            return "↖"
        case kVK_End:
            return "↘"
        case kVK_PageUp:
            return "⇞"
        case kVK_PageDown:
            return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default:
            let raw = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !raw.isEmpty {
                return raw.uppercased()
            }
            return "Key(\(event.keyCode))"
        }
    }
}

// 四个标准修饰键
enum KeyModifier: String, CaseIterable, Codable, Hashable {
    case control
    case option
    case shift
    case command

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

    // 排序权重
    var sortOrder: Int {
        switch self {
        case .control: 0
        case .option: 1
        case .shift: 2
        case .command: 3
        }
    }

    // 只提取关心的主修饰键，屏蔽 CapsLock/NumericPad 等干扰位
    static func normalize(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection([.control, .option, .shift, .command])
    }

    // 从 NSEvent.ModifierFlags 解析出排序后的修饰键数组
    static func from(flags: NSEvent.ModifierFlags) -> [KeyModifier] {
        let normalized = normalize(flags)
        return KeyModifier.allCases.filter { normalized.contains($0.nsFlag) }
    }
}
