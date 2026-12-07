// EditorCommand.swift
// 定义与 keyshorts/spec 一致的全部 33 个 IDEA 风格编辑器命令、分组、能力门槛与默认 macOS 快捷键

import Carbon.HIToolbox
import Foundation

// 命令分组（通用控制单独渲染在顶部，其余 5 组按固定顺序展示）
enum EditorCommandGroup: String, CaseIterable, Identifiable {
    case general = "通用控制"
    case navigation = "光标与词导航"
    case lineEditing = "行编辑"
    case multiCursor = "多光标"
    case astAndBrackets = "AST 与括号"
    case searchAndReplace = "查找与替换"

    var id: String { rawValue }

    // 侧边栏与配置列表的常规分组顺序
    static let bodyGroups: [EditorCommandGroup] = [
        .navigation,
        .lineEditing,
        .multiCursor,
        .astAndBrackets,
        .searchAndReplace,
    ]
}

// 全部 33 个可绑定编辑器命令枚举（与 keyshorts/spec 一一对应）
enum EditorCommand: String, CaseIterable, Codable, Identifiable {
    // 通用控制（1）
    case collapseToSingleCursor

    // 光标与词导航（7）
    case moveToLineStart
    case moveToLineEnd
    case moveToFileStart
    case moveToFileEnd
    case moveWordLeft
    case moveWordRight
    case gotoLine

    // 行编辑（10）
    case deleteLine
    case duplicateLine
    case splitLine
    case joinLines
    case insertLineBelow
    case insertLineAbove
    case moveLineUp
    case moveLineDown
    case toggleLineComment
    case formatCode

    // 多光标（5）
    case cloneCaretBelow
    case cloneCaretAbove
    case selectNextOccurrence
    case unselectOccurrence
    case selectAllOccurrences

    // AST 与括号（8）
    case expandSelection
    case shrinkSelection
    case jumpToEnclosingOpenBracket
    case jumpToInnerBracket
    case jumpToMatchingBracket
    case showOutline
    case prevOutlineItem
    case nextOutlineItem

    // 查找与替换（2）
    case openFind
    case openReplace

    var id: String { rawValue }

    // 所属分组
    var group: EditorCommandGroup {
        switch self {
        case .collapseToSingleCursor:
            .general
        case .moveToLineStart, .moveToLineEnd, .moveToFileStart, .moveToFileEnd, .moveWordLeft, .moveWordRight, .gotoLine:
            .navigation
        case .deleteLine, .duplicateLine, .splitLine, .joinLines, .insertLineBelow, .insertLineAbove, .moveLineUp, .moveLineDown, .toggleLineComment, .formatCode:
            .lineEditing
        case .cloneCaretBelow, .cloneCaretAbove, .selectNextOccurrence, .unselectOccurrence, .selectAllOccurrences:
            .multiCursor
        case .expandSelection, .shrinkSelection, .jumpToEnclosingOpenBracket, .jumpToInnerBracket, .jumpToMatchingBracket, .showOutline, .prevOutlineItem, .nextOutlineItem:
            .astAndBrackets
        case .openFind, .openReplace:
            .searchAndReplace
        }
    }

    // 完整中文展示标题
    var title: String {
        switch self {
        case .collapseToSingleCursor: "取消选区/多光标"
        case .moveToLineStart: "跳到行首"
        case .moveToLineEnd: "跳到行尾"
        case .moveToFileStart: "跳到文件头"
        case .moveToFileEnd: "跳到文件尾"
        case .moveWordLeft: "前跳一个词"
        case .moveWordRight: "后跳一个词"
        case .gotoLine: "跳转到指定行"
        case .deleteLine: "删除当前行"
        case .duplicateLine: "复制行到下方"
        case .splitLine: "折成两行但光标不变"
        case .joinLines: "合并相邻两行"
        case .insertLineBelow: "下方插入新行"
        case .insertLineAbove: "上方插入新行"
        case .moveLineUp: "向上移动行"
        case .moveLineDown: "向下移动行"
        case .toggleLineComment: "注释/取消注释"
        case .formatCode: "格式化代码"
        case .cloneCaretBelow: "向下增/收列光标"
        case .cloneCaretAbove: "向上增/收列光标"
        case .selectNextOccurrence: "选中下一个匹配"
        case .unselectOccurrence: "回退上一个匹配"
        case .selectAllOccurrences: "选中全部匹配"
        case .expandSelection: "AST 扩大选区"
        case .shrinkSelection: "AST 缩小选区"
        case .jumpToEnclosingOpenBracket: "跳到外层左括号"
        case .jumpToInnerBracket: "内收左括号"
        case .jumpToMatchingBracket: "跳到匹配括号"
        case .showOutline: "显示大纲"
        case .prevOutlineItem: "上一个大纲字段"
        case .nextOutlineItem: "下一个大纲字段"
        case .openFind: "查找"
        case .openReplace: "替换"
        }
    }

    // 纯文本模式下替换 AST 字眼的展示标题
    var plainTitle: String? {
        switch self {
        case .expandSelection: "扩大选区"
        case .shrinkSelection: "缩小选区"
        default: nil
        }
    }

    // 根据当前语言能力集返回最贴切的显示标题
    func displayTitle(capabilities: Set<EditorCapability>) -> String {
        if !capabilities.contains(.ast), let plainTitle {
            return plainTitle
        }
        return title
    }

    // 执行该命令所需的可选语言能力（nil 表示所有模式包括纯文本均支持）
    var requiredCapability: EditorCapability? {
        switch self {
        case .toggleLineComment: .comment
        case .formatCode: .format
        case .showOutline, .prevOutlineItem, .nextOutlineItem: .outline
        default: nil
        }
    }

    // 判断当前能力集合下是否启用此命令
    func isSupported(by capabilities: Set<EditorCapability>) -> Bool {
        guard let requiredCapability else { return true }
        return capabilities.contains(requiredCapability)
    }

    // 是否支持搭配“跳转时同时选中”修饰键同时拉出选区
    var supportsSelectionExtension: Bool {
        switch self {
        case .moveToLineStart,
             .moveToLineEnd,
             .moveToFileStart,
             .moveToFileEnd,
             .moveWordLeft,
             .moveWordRight,
             .jumpToEnclosingOpenBracket,
             .jumpToMatchingBracket:
            true
        default:
            false
        }
    }

    // 是否要求编辑器处于焦点内才拦截（面板级入口如查找/替换/跳转行/大纲在窗口任意焦点均可触发）
    var requiresEditorFocus: Bool {
        switch self {
        case .gotoLine, .showOutline, .openFind, .openReplace:
            false
        default:
            true
        }
    }

    // 出厂默认的 macOS IDEA 快捷键（与 keyshorts/spec 完全对齐且零冲突）
    var defaultShortcut: KeyBinding {
        switch self {
        case .collapseToSingleCursor:
            KeyBinding(keyCode: UInt16(kVK_Escape), keyLabel: "⎋", modifiers: [])
        case .moveToLineStart:
            KeyBinding(keyCode: UInt16(kVK_LeftArrow), keyLabel: "←", modifiers: [.command])
        case .moveToLineEnd:
            KeyBinding(keyCode: UInt16(kVK_RightArrow), keyLabel: "→", modifiers: [.command])
        case .moveToFileStart:
            KeyBinding(keyCode: UInt16(kVK_UpArrow), keyLabel: "↑", modifiers: [.command])
        case .moveToFileEnd:
            KeyBinding(keyCode: UInt16(kVK_DownArrow), keyLabel: "↓", modifiers: [.command])
        case .moveWordLeft:
            KeyBinding(keyCode: UInt16(kVK_LeftArrow), keyLabel: "←", modifiers: [.option])
        case .moveWordRight:
            KeyBinding(keyCode: UInt16(kVK_RightArrow), keyLabel: "→", modifiers: [.option])
        case .gotoLine:
            KeyBinding(keyCode: UInt16(kVK_ANSI_G), keyLabel: "G", modifiers: [.command])
        case .deleteLine:
            KeyBinding(keyCode: UInt16(kVK_ANSI_Y), keyLabel: "Y", modifiers: [.command])
        case .duplicateLine:
            KeyBinding(keyCode: UInt16(kVK_ANSI_D), keyLabel: "D", modifiers: [.command])
        case .splitLine:
            KeyBinding(keyCode: UInt16(kVK_Return), keyLabel: "↩", modifiers: [.command])
        case .joinLines:
            KeyBinding(keyCode: UInt16(kVK_ANSI_J), keyLabel: "J", modifiers: [.shift, .command])
        case .insertLineBelow:
            KeyBinding(keyCode: UInt16(kVK_Return), keyLabel: "↩", modifiers: [.shift])
        case .insertLineAbove:
            KeyBinding(keyCode: UInt16(kVK_Return), keyLabel: "↩", modifiers: [.shift, .command])
        case .moveLineUp:
            KeyBinding(keyCode: UInt16(kVK_UpArrow), keyLabel: "↑", modifiers: [.option])
        case .moveLineDown:
            KeyBinding(keyCode: UInt16(kVK_DownArrow), keyLabel: "↓", modifiers: [.option])
        case .toggleLineComment:
            KeyBinding(keyCode: UInt16(kVK_ANSI_Slash), keyLabel: "/", modifiers: [.command])
        case .formatCode:
            KeyBinding(keyCode: UInt16(kVK_ANSI_L), keyLabel: "L", modifiers: [.option, .command])
        case .cloneCaretBelow:
            KeyBinding(keyCode: UInt16(kVK_DownArrow), keyLabel: "↓", modifiers: [.control, .shift])
        case .cloneCaretAbove:
            KeyBinding(keyCode: UInt16(kVK_UpArrow), keyLabel: "↑", modifiers: [.control, .shift])
        case .selectNextOccurrence:
            KeyBinding(keyCode: UInt16(kVK_ANSI_G), keyLabel: "G", modifiers: [.control])
        case .unselectOccurrence:
            KeyBinding(keyCode: UInt16(kVK_ANSI_G), keyLabel: "G", modifiers: [.control, .shift])
        case .selectAllOccurrences:
            KeyBinding(keyCode: UInt16(kVK_ANSI_G), keyLabel: "G", modifiers: [.control, .command])
        case .expandSelection:
            KeyBinding(keyCode: UInt16(kVK_ANSI_E), keyLabel: "E", modifiers: [.command])
        case .shrinkSelection:
            KeyBinding(keyCode: UInt16(kVK_ANSI_E), keyLabel: "E", modifiers: [.shift, .command])
        case .jumpToEnclosingOpenBracket:
            KeyBinding(keyCode: UInt16(kVK_ANSI_LeftBracket), keyLabel: "[", modifiers: [.command])
        case .jumpToInnerBracket:
            KeyBinding(keyCode: UInt16(kVK_ANSI_LeftBracket), keyLabel: "[", modifiers: [.shift, .command])
        case .jumpToMatchingBracket:
            KeyBinding(keyCode: UInt16(kVK_ANSI_RightBracket), keyLabel: "]", modifiers: [.command])
        case .showOutline:
            KeyBinding(keyCode: UInt16(kVK_F12), keyLabel: "F12", modifiers: [.command])
        case .prevOutlineItem:
            KeyBinding(keyCode: UInt16(kVK_UpArrow), keyLabel: "↑", modifiers: [.control])
        case .nextOutlineItem:
            KeyBinding(keyCode: UInt16(kVK_DownArrow), keyLabel: "↓", modifiers: [.control])
        case .openFind:
            KeyBinding(keyCode: UInt16(kVK_ANSI_F), keyLabel: "F", modifiers: [.command])
        case .openReplace:
            KeyBinding(keyCode: UInt16(kVK_ANSI_R), keyLabel: "R", modifiers: [.command])
        }
    }
}
