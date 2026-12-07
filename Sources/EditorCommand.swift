// EditorCommand.swift
// 定义全部 IDEA 风格编辑器命令、分类与出厂默认快捷键

import Carbon.HIToolbox
import Foundation

// 命令分组，供快捷键设置面板分类展示
enum EditorCommandGroup: String, CaseIterable, Identifiable {
    case navigation = "光标与词导航"
    case lineEditing = "行编辑"
    case multiCursor = "多光标"
    case astAndBrackets = "AST 与括号"
    case searchAndPanel = "查找与设置"

    var id: String {
        rawValue
    }
}

// 全部支持自定义录制的编辑器动作枚举
enum EditorCommand: String, CaseIterable, Codable, Identifiable {
    // 导航类
    case moveToLineStart
    case moveToLineEnd
    case moveToFileStart
    case moveToFileEnd
    case moveWordLeft
    case moveWordRight

    // 行编辑类
    case deleteLine
    case duplicateLine
    case splitLine
    case joinLines
    case insertLineBelow
    case insertLineAbove
    case moveLineUp
    case moveLineDown

    // IDEA 风格多光标类
    case cloneCaretBelow
    case cloneCaretAbove
    case collapseToSingleCursor

    // AST 与括号跳转类
    case expandSelection
    case shrinkSelection
    case jumpToEnclosingOpenBracket
    case jumpToMatchingBracket

    // 查找、替换与快捷键面板
    case openFind
    case openReplace
    case openKeymap

    var id: String {
        rawValue
    }

    // 所属分组
    var group: EditorCommandGroup {
        switch self {
        case .moveToLineStart, .moveToLineEnd, .moveToFileStart, .moveToFileEnd, .moveWordLeft, .moveWordRight:
            .navigation
        case .deleteLine, .duplicateLine, .splitLine, .joinLines, .insertLineBelow, .insertLineAbove, .moveLineUp, .moveLineDown:
            .lineEditing
        case .cloneCaretBelow, .cloneCaretAbove, .collapseToSingleCursor:
            .multiCursor
        case .expandSelection, .shrinkSelection, .jumpToEnclosingOpenBracket, .jumpToMatchingBracket:
            .astAndBrackets
        case .openFind, .openReplace, .openKeymap:
            .searchAndPanel
        }
    }

    // 界面展示用的中文命令名称
    var title: String {
        switch self {
        case .moveToLineStart:
            "跳到行首"
        case .moveToLineEnd:
            "跳到行尾"
        case .moveToFileStart:
            "跳到文件头"
        case .moveToFileEnd:
            "跳到文件尾"
        case .moveWordLeft:
            "前跳一个词"
        case .moveWordRight:
            "后跳一个词"
        case .deleteLine:
            "删除当前行"
        case .duplicateLine:
            "复制行到下方"
        case .splitLine:
            "光标处拆成两行"
        case .joinLines:
            "合并相邻两行"
        case .insertLineBelow:
            "下方插入新行"
        case .insertLineAbove:
            "上方插入新行"
        case .moveLineUp:
            "向上移动行"
        case .moveLineDown:
            "向下移动行"
        case .cloneCaretBelow:
            "向下增/收列光标"
        case .cloneCaretAbove:
            "向上增/收列光标"
        case .collapseToSingleCursor:
            "收起多光标"
        case .expandSelection:
            "AST 扩大选区"
        case .shrinkSelection:
            "AST 缩小选区"
        case .jumpToEnclosingOpenBracket:
            "跳到外层左括号"
        case .jumpToMatchingBracket:
            "跳到匹配括号"
        case .openFind:
            "查找"
        case .openReplace:
            "替换"
        case .openKeymap:
            "快捷键设置"
        }
    }

    // 出厂默认的 IDEA Classic macOS 风格快捷键
    var defaultShortcut: KeyBinding? {
        switch self {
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
        case .deleteLine:
            KeyBinding(keyCode: UInt16(kVK_ANSI_Y), keyLabel: "Y", modifiers: [.command])
        case .duplicateLine:
            KeyBinding(keyCode: UInt16(kVK_ANSI_D), keyLabel: "D", modifiers: [.command])
        case .splitLine:
            KeyBinding(keyCode: UInt16(kVK_Return), keyLabel: "↩", modifiers: [.command])
        case .joinLines:
            KeyBinding(keyCode: UInt16(kVK_ANSI_J), keyLabel: "J", modifiers: [.control, .shift])
        case .insertLineBelow:
            KeyBinding(keyCode: UInt16(kVK_Return), keyLabel: "↩", modifiers: [.shift])
        case .insertLineAbove:
            KeyBinding(keyCode: UInt16(kVK_Return), keyLabel: "↩", modifiers: [.command, .option])
        case .moveLineUp:
            KeyBinding(keyCode: UInt16(kVK_UpArrow), keyLabel: "↑", modifiers: [.option, .shift])
        case .moveLineDown:
            KeyBinding(keyCode: UInt16(kVK_DownArrow), keyLabel: "↓", modifiers: [.option, .shift])
        case .cloneCaretBelow:
            KeyBinding(keyCode: UInt16(kVK_DownArrow), keyLabel: "↓", modifiers: [.control, .option])
        case .cloneCaretAbove:
            KeyBinding(keyCode: UInt16(kVK_UpArrow), keyLabel: "↑", modifiers: [.control, .option])
        case .collapseToSingleCursor:
            KeyBinding(keyCode: UInt16(kVK_Escape), keyLabel: "⎋", modifiers: [])
        case .expandSelection:
            KeyBinding(keyCode: UInt16(kVK_UpArrow), keyLabel: "↑", modifiers: [.option])
        case .shrinkSelection:
            KeyBinding(keyCode: UInt16(kVK_DownArrow), keyLabel: "↓", modifiers: [.option])
        case .jumpToEnclosingOpenBracket:
            KeyBinding(keyCode: UInt16(kVK_ANSI_LeftBracket), keyLabel: "[", modifiers: [.control])
        case .jumpToMatchingBracket:
            KeyBinding(keyCode: UInt16(kVK_ANSI_M), keyLabel: "M", modifiers: [.control])
        case .openFind:
            KeyBinding(keyCode: UInt16(kVK_ANSI_F), keyLabel: "F", modifiers: [.command])
        case .openReplace:
            KeyBinding(keyCode: UInt16(kVK_ANSI_R), keyLabel: "R", modifiers: [.command])
        case .openKeymap:
            KeyBinding(keyCode: UInt16(kVK_ANSI_Comma), keyLabel: ",", modifiers: [.command])
        }
    }
}
