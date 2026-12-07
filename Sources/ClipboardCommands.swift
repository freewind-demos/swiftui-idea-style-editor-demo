// ClipboardCommands.swift
// 独立剪贴板命令层：物理识别 ⌘C / ⌘X、写出系统剪贴板，并承载撤销所需的文本+多光标快照

import AppKit
import Carbon.HIToolbox

// 一次剪贴板命令的种类（不进入 33 条可定制快捷键体系，键位固定为系统标准）
enum ClipboardCommandKind: Equatable {
    case copy
    case cut

    // 撤销栈里展示的动作名
    var undoActionName: String {
        switch self {
        case .copy: "复制"
        case .cut: "剪切"
        }
    }

    // 状态栏提示语前缀
    var statusPrefix: String {
        switch self {
        case .copy: "复制"
        case .cut: "剪切"
        }
    }
}

// 文本与多光标的一份快照：剪切后撤销/重做都要恢复到对应快照，单靠原生文本回放会丢多光标
struct ClipboardSnapshot: Equatable {
    let text: String
    let selections: [SelectionRange]
}

enum ClipboardCommands {
    // 只识别无附加修饰的 ⌘C / ⌘X；带 Shift / Option / Control 时交回系统，避免劫持其它组合
    static func kind(for event: NSEvent) -> ClipboardCommandKind? {
        guard KeyModifier.normalize(event.modifierFlags) == [.command] else {
            return nil
        }

        switch Int(event.keyCode) {
        case kVK_ANSI_C: return .copy
        case kVK_ANSI_X: return .cut
        default: return nil
        }
    }

    // 覆盖式写入纯文本：先清空再写，避免旧内容残留成其它可读类型
    static func writeToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
