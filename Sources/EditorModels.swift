// EditorModels.swift
// 定义编辑器选区、可逆列光标、能力模型、大纲条目、语法高亮与浮层上下文等核心数据结构

import AppKit
import Foundation

// 带方向的字符选区（使用 UTF-16 偏移：anchor 为固定锚点，active 为活动光标端）
struct SelectionRange: Equatable, Hashable {
    var anchor: Int
    var active: Int

    // 是否为折叠光标（无选中文本）
    var isCollapsed: Bool {
        anchor == active
    }

    // 转为有序闭开区间 NSRange（location <= upperBound）
    var orderedNSRange: NSRange {
        let start = min(anchor, active)
        let end = max(anchor, active)
        return NSRange(location: start, length: end - start)
    }

    // 构造折叠光标
    static func collapsed(_ offset: Int) -> SelectionRange {
        SelectionRange(anchor: offset, active: offset)
    }

    // 从有序 NSRange 构造正向选区
    static func forward(_ range: NSRange) -> SelectionRange {
        SelectionRange(anchor: range.location, active: range.location + range.length)
    }
}

// 垂直扩展或移动方向
enum CaretExtendDirection {
    case up
    case down
}

// IDEA 风格可逆列光标锚点：记录起始行、当前活动行与目标列号
struct ColumnCaretAnchor: Equatable {
    let anchorLine: Int
    var headLine: Int
    let column: Int
}

// 文本编辑操作返回值：包含更新后全文与多光标选区列表
struct TextEditResult {
    let text: String
    let selections: [SelectionRange]
}

// 编辑器可选能力标记（纯文本模式下自动屏蔽未启用能力对应的命令与快捷键拦截）
enum EditorCapability: String, CaseIterable, Hashable, Identifiable {
    case ast
    case comment
    case outline
    case format

    var id: String { rawValue }

    // 状态栏展示用的简短中文能力标签
    var label: String {
        switch self {
        case .ast: "AST"
        case .comment: "注释"
        case .outline: "大纲"
        case .format: "格式化"
        }
    }
}

// 语法高亮统一语义类别
enum SyntaxTokenCategory: Hashable {
    case comment
    case string
    case keyword
    case type
    case function
    case number
    case property
    case `operator`

    // 适配 macOS 浅色/深色模式的动态语法颜色
    var nsColor: NSColor {
        switch self {
        case .comment: .systemGray
        case .string: .systemRed
        case .keyword: .systemPink
        case .type: .systemTeal
        case .function: .systemBlue
        case .number: .systemOrange
        case .property: .systemIndigo
        case .operator: .secondaryLabelColor
        }
    }
}

// 单条语法高亮区间
struct HighlightSpan {
    let range: NSRange
    let category: SyntaxTokenCategory
}

// 括号匹配结果：包含左括号位置、右括号位置及本次跳转目标位置
struct BracketMatchInfo: Equatable {
    let openLocation: Int
    let closeLocation: Int
    let targetLocation: Int
}

// 文件结构大纲符号类别
enum OutlineItemKind: String, Hashable {
    case interface
    case `class`
    case `struct`
    case `enum`
    case `protocol`
    case function
    case method
    case property
    case variable
    case heading

    // 列表左侧单字母徽章
    var badgeLetter: String {
        switch self {
        case .interface: "I"
        case .class: "C"
        case .struct: "S"
        case .enum: "E"
        case .protocol: "P"
        case .function: "F"
        case .method: "M"
        case .property: "P"
        case .variable: "V"
        case .heading: "H"
        }
    }

    // 徽章主题色
    var badgeColor: NSColor {
        switch self {
        case .interface, .protocol: .systemTeal
        case .class, .struct, .enum: .systemBlue
        case .function, .method: .systemPurple
        case .property: .systemIndigo
        case .variable: .systemOrange
        case .heading: .systemPink
        }
    }
}

// 单条大纲条目
struct OutlineItem: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: OutlineItemKind
    // 缩进层级（0 为顶层声明，1+ 为成员或子级标题）
    let depth: Int
    // 符号在全文中的 UTF-16 偏移
    let offset: Int
    // 1-based 行号
    let line: Int
}

// 当前激活的交互浮层（决定 Esc 优先关闭浮层还是折叠选区/多光标）
enum ActiveOverlay: Equatable {
    case none
    case find
    case replace
    case gotoLine
    case outline
}
