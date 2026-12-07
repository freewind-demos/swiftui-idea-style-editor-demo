// TreeSitterEngine.swift
// 基于 SwiftTreeSitter + TreeSitterSwift 负责代码解析、语法着色、AST 扩选与感知字符串的括号匹配

import AppKit
import Foundation
import SwiftTreeSitter
import TreeSitterSwift

// 单条语法高亮区间
struct HighlightSpan {
    let range: NSRange
    let color: NSColor
}

// 括号匹配结果：包含左括号位置、右括号位置，以及本次跳转的目标位置
struct BracketMatchInfo {
    let openLocation: Int
    let closeLocation: Int
    let targetLocation: Int
}

@MainActor
final class TreeSitterEngine {
    private let parser: Parser
    private let language: Language
    private let highlightQuery: Query?
    private var currentTree: MutableTree?

    init() {
        let swiftLanguage = Language(language: tree_sitter_swift())
        self.language = swiftLanguage
        self.parser = Parser()
        try? self.parser.setLanguage(swiftLanguage)
        self.highlightQuery = Self.loadHighlightQuery(for: swiftLanguage)
    }

    // 解析整份源码并缓存最新 AST
    func parse(_ text: String) {
        currentTree = parser.parse(text)
    }

    // 返回光标处最小命名 AST 节点名称，用于在顶部栏实时展示当前语法上下文
    func currentNodeType(at selection: NSRange) -> String {
        guard let root = currentTree?.rootNode else {
            return "-"
        }

        let target = selection.byteRange
        var cursor = root.descendant(in: target)
        while let node = cursor {
            if node.isNamed, let type = node.nodeType {
                return type
            }
            cursor = node.parent
        }
        return root.nodeType ?? "source_file"
    }

    // 执行 highlights.scm 查询，生成语法着色颜色表
    func highlightSpans(in text: String) -> [HighlightSpan] {
        guard let tree = currentTree,
              let root = tree.rootNode,
              let query = highlightQuery
        else {
            return []
        }

        let fullLength = (text as NSString).length
        let cursor = query.execute(node: root, in: tree)
        var spans: [HighlightSpan] = []

        while let match = cursor.next() {
            for capture in match.captures {
                guard let name = capture.name,
                      let color = Self.color(forCaptureName: name)
                else {
                    continue
                }

                let range = capture.range
                if range.length > 0, range.location + range.length <= fullLength {
                    spans.append(HighlightSpan(range: range, color: color))
                }
            }
        }

        return spans
    }

    // 按 AST 逐层扩大选区：先尝试词边界，再沿 Tree-sitter 父节点链向外扩选
    func expandedRange(from current: NSRange, in text: String) -> NSRange {
        let nsText = text as NSString
        let clamped = TextEditingEngine.clamp(current, limit: nsText.length)
        var candidates: [NSRange] = []

        // 1. 若当前是折叠光标，先收集所在标识符/词范围，保证第一次扩选先选中单词
        if clamped.length == 0, let word = TextEditingEngine.wordRange(at: clamped.location, in: text) {
            candidates.append(word)
        }

        // 2. 沿 Tree-sitter AST 从叶子节点一路向上收集所有父节点 range
        if let root = currentTree?.rootNode {
            let startByte = UInt32(clamped.location * 2)
            let endByte = UInt32((clamped.location + clamped.length) * 2)
            var node = root.descendant(in: startByte..<endByte)

            while let currentNode = node {
                let range = currentNode.range
                if range.length > 0, range.location + range.length <= nsText.length {
                    candidates.append(range)

                    // 若是带花括号或圆括号包裹的代码块/参数列表，也把去掉首尾括号后的“内部内容”作为候选层
                    if range.length >= 2 {
                        let firstChar = nsText.substring(with: NSRange(location: range.location, length: 1))
                        let lastChar = nsText.substring(with: NSRange(location: range.location + range.length - 1, length: 1))
                        if (firstChar == "{" && lastChar == "}") ||
                            (firstChar == "(" && lastChar == ")") ||
                            (firstChar == "[" && lastChar == "]") ||
                            (firstChar == "\"" && lastChar == "\"")
                        {
                            let innerRange = NSRange(location: range.location + 1, length: range.length - 2)
                            if innerRange.length > 0 {
                                candidates.append(innerRange)
                            }
                        }
                    }
                }
                node = currentNode.parent
            }
        }

        // 3. 兜底整篇文档
        if nsText.length > 0 {
            candidates.append(NSRange(location: 0, length: nsText.length))
        }

        // 过滤出严格覆盖且长度大于当前选区的最小候选节点
        let currentUpper = clamped.location + clamped.length
        let strictlyLarger = candidates
            .filter {
                $0.location <= clamped.location &&
                ($0.location + $0.length) >= currentUpper &&
                !NSEqualRanges($0, clamped)
            }
            .sorted {
                if $0.length == $1.length {
                    return $0.location > $1.location
                }
                return $0.length < $1.length
            }

        return strictlyLarger.first ?? clamped
    }

    // 跳到当前光标前最近一个未被闭合的外层左括号位置
    func enclosingOpenBracketLocation(from offset: Int, in text: String) -> Int? {
        let ignoredRanges = nonCodeRanges(in: text)
        let nsText = text as NSString
        let limit = min(max(offset, 0), nsText.length)
        var depthRound = 0
        var depthSquare = 0
        var depthCurly = 0

        // 从光标左侧向文件头回扫，跳过字符串和注释区间
        var index = limit - 1
        while index >= 0 {
            if isOffset(index, inside: ignoredRanges) {
                index -= 1
                continue
            }

            let ch = nsText.character(at: index)
            switch ch {
            case 41: // ')'
                depthRound += 1
            case 40: // '('
                if depthRound == 0 { return index }
                depthRound -= 1
            case 93: // ']'
                depthSquare += 1
            case 91: // '['
                if depthSquare == 0 { return index }
                depthSquare -= 1
            case 125: // '}'
                depthCurly += 1
            case 123: // '{'
                if depthCurly == 0 { return index }
                depthCurly -= 1
            default:
                break
            }
            index -= 1
        }
        return nil
    }

    // 检测光标附近（当前位置或左侧一格）是否有括号，并计算配对括号位置与跳转目标
    func matchingBracket(around offset: Int, in text: String) -> BracketMatchInfo? {
        let nsText = text as NSString
        guard nsText.length > 0 else {
            return nil
        }

        let ignoredRanges = nonCodeRanges(in: text)
        let candidatePositions = [offset, offset - 1].filter { $0 >= 0 && $0 < nsText.length }

        for pos in candidatePositions {
            if isOffset(pos, inside: ignoredRanges) {
                continue
            }

            let ch = nsText.character(at: pos)
            if let pair = bracketPair(forOpen: ch) {
                if let closePos = findMatchingForward(from: pos, open: pair.open, close: pair.close, in: nsText, ignoring: ignoredRanges) {
                    return BracketMatchInfo(openLocation: pos, closeLocation: closePos, targetLocation: closePos)
                }
            } else if let pair = bracketPair(forClose: ch) {
                if let openPos = findMatchingBackward(from: pos, open: pair.open, close: pair.close, in: nsText, ignoring: ignoredRanges) {
                    return BracketMatchInfo(openLocation: openPos, closeLocation: pos, targetLocation: openPos)
                }
            }
        }

        return nil
    }

    // 利用 AST 收集所有注释和字符串内部字符区间，避免误匹配字符串里的括号
    private func nonCodeRanges(in text: String) -> [NSRange] {
        guard let root = currentTree?.rootNode else {
            return []
        }

        var result: [NSRange] = []
        collectNonCodeNodes(node: root, into: &result)
        return result
    }

    private func collectNonCodeNodes(node: Node, into result: inout [NSRange]) {
        if let type = node.nodeType {
            if type == "comment" || type == "multiline_comment" || type == "line_str_text" || type == "multi_line_str_text" {
                result.append(node.range)
                return
            }
        }

        for index in 0..<node.childCount {
            if let child = node.child(at: index) {
                collectNonCodeNodes(node: child, into: &result)
            }
        }
    }

    private func isOffset(_ offset: Int, inside ranges: [NSRange]) -> Bool {
        ranges.contains { offset >= $0.location && offset < $0.location + $0.length }
    }

    private func bracketPair(forOpen ch: unichar) -> (open: unichar, close: unichar)? {
        switch ch {
        case 40: (40, 41)   // ( )
        case 91: (91, 93)   // [ ]
        case 123: (123, 125) // { }
        default: nil
        }
    }

    private func bracketPair(forClose ch: unichar) -> (open: unichar, close: unichar)? {
        switch ch {
        case 41: (40, 41)
        case 93: (91, 93)
        case 125: (123, 125)
        default: nil
        }
    }

    private func findMatchingForward(from start: Int, open: unichar, close: unichar, in text: NSString, ignoring: [NSRange]) -> Int? {
        var depth = 0
        var idx = start
        while idx < text.length {
            if !isOffset(idx, inside: ignoring) {
                let ch = text.character(at: idx)
                if ch == open {
                    depth += 1
                } else if ch == close {
                    depth -= 1
                    if depth == 0 {
                        return idx
                    }
                }
            }
            idx += 1
        }
        return nil
    }

    private func findMatchingBackward(from start: Int, open: unichar, close: unichar, in text: NSString, ignoring: [NSRange]) -> Int? {
        var depth = 0
        var idx = start
        while idx >= 0 {
            if !isOffset(idx, inside: ignoring) {
                let ch = text.character(at: idx)
                if ch == close {
                    depth += 1
                } else if ch == open {
                    depth -= 1
                    if depth == 0 {
                        return idx
                    }
                }
            }
            idx -= 1
        }
        return nil
    }

    // 加载 TreeSitterSwift Bundle 内置的 highlights.scm，找不到则回退内置精简查询
    private static func loadHighlightQuery(for language: Language) -> Query? {
        let allBundles = Bundle.allBundles + Bundle.allFrameworks
        for bundle in allBundles {
            if let url = bundle.url(forResource: "highlights", withExtension: "scm", subdirectory: "queries"),
               let query = try? Query(language: language, url: url)
            {
                return query
            }
        }

        if let resourceURL = Bundle.main.resourceURL,
           let enumerator = FileManager.default.enumerator(at: resourceURL, includingPropertiesForKeys: nil)
        {
            for case let fileURL as URL in enumerator where fileURL.lastPathComponent == "highlights.scm" {
                if let query = try? Query(language: language, url: fileURL) {
                    return query
                }
            }
        }

        if let data = fallbackQuerySource.data(using: .utf8) {
            return try? Query(language: language, data: data)
        }
        return nil
    }

    // 根据 Tree-sitter capture 名称映射适配浅色/深色模式的系统动态语法颜色
    private static func color(forCaptureName name: String) -> NSColor? {
        if name.hasPrefix("comment") {
            return .systemGray
        }
        if name.hasPrefix("string") {
            return .systemRed
        }
        if name.hasPrefix("keyword") || name.hasPrefix("include") || name.hasPrefix("boolean") {
            return .systemPink
        }
        if name.hasPrefix("type") {
            return .systemTeal
        }
        if name.hasPrefix("function") {
            return .systemBlue
        }
        if name.hasPrefix("number") || name.hasPrefix("float") {
            return .systemOrange
        }
        if name.hasPrefix("property") || name.hasPrefix("variable.builtin") {
            return .systemIndigo
        }
        return nil
    }

    // 兜底高亮查询，保证即使资源目录布局变化也能正常着色
    private static let fallbackQuerySource = """
    (comment) @comment
    (multiline_comment) @comment
    (line_string_literal) @string
    (multi_line_string_literal) @string
    (integer_literal) @number
    (real_literal) @number
    (boolean_literal) @boolean
    (type_identifier) @type
    (function_declaration (simple_identifier) @function)
    ["import" "struct" "class" "enum" "protocol" "func" "let" "var" "if" "else" "for" "in" "return" "init" "private" "final"] @keyword
    """
}
