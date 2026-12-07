// TreeSitterEngine.swift
// 基于 SwiftTreeSitter 与多官方语法包：实现 Swift/TypeScript/Python/Go/Markdown 实时解析、查询高亮、Markdown 代码注入、大纲提取与 AST 扩选

import AppKit
import Foundation
import SwiftTreeSitter
import TreeSitterBash
import TreeSitterGo
import TreeSitterJavaScript
import TreeSitterMarkdown
import TreeSitterMarkdownInline
import TreeSitterPython
import TreeSitterSwift
import TreeSitterTypeScript

// 受支持的 Tree-sitter 语言标识
enum TreeSitterLanguageID: String, CaseIterable {
    case swift
    case typescript
    case python
    case go
    case markdown
    case markdownInline = "markdown_inline"
    case bash

    // 对应的行注释前缀
    var commentPrefix: String {
        switch self {
        case .python, .bash: "#"
        case .swift, .typescript, .go, .markdown, .markdownInline: "//"
        }
    }

    // 根据 Markdown 围栏语言标识映射到内部语言
    static func fromFenceInfo(_ raw: String) -> TreeSitterLanguageID? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "swift": .swift
        case "ts", "typescript": .typescript
        case "py", "python": .python
        case "go", "golang": .go
        case "bash", "sh", "zsh", "shell": .bash
        default: nil
        }
    }
}

// 带层级的原始高亮片段，供扫描线算法压平消除重叠
private struct WeightedHighlightSpan {
    let start: Int
    let end: Int
    let category: SyntaxTokenCategory
    let order: Int
}

// Markdown 内部的注入子语法树（inline 或围栏代码块）
private struct InjectedSubTree {
    let langID: TreeSitterLanguageID
    let tree: MutableTree
}

// 全局缓存已初始化的 Language 与 Query，切换语言秒开无卡顿
@MainActor
private enum TreeSitterRuntime {
    struct LoadedGrammar {
        let language: Language
        let highlightQuery: Query?
    }

    private static var cache: [TreeSitterLanguageID: LoadedGrammar] = [:]

    static func grammar(for id: TreeSitterLanguageID) -> LoadedGrammar {
        if let existing = cache[id] {
            return existing
        }

        let language: Language
        switch id {
        case .swift:
            language = Language(language: tree_sitter_swift())
        case .typescript:
            language = Language(language: tree_sitter_typescript())
        case .python:
            language = Language(language: tree_sitter_python())
        case .go:
            language = Language(language: tree_sitter_go())
        case .markdown:
            language = Language(language: tree_sitter_markdown())
        case .markdownInline:
            language = Language(language: tree_sitter_markdown_inline())
        case .bash:
            language = Language(language: tree_sitter_bash())
        }

        let query = loadHighlightQuery(for: id, language: language)
        let entry = LoadedGrammar(language: language, highlightQuery: query)
        cache[id] = entry
        return entry
    }

    // 加载官方 .scm 高亮查询（TypeScript 需拼接 JavaScript + TypeScript 两份 queries）
    private static func loadHighlightQuery(for id: TreeSitterLanguageID, language: Language) -> Query? {
        let source: String
        switch id {
        case .swift:
            source = loadQueryFile(bundleName: "TreeSitterSwift_TreeSitterSwift") ?? swiftFallbackQuery
        case .typescript:
            let js = loadQueryFile(bundleName: "TreeSitterJavaScript_TreeSitterJavaScript") ?? ""
            let ts = loadQueryFile(bundleName: "TreeSitterTypeScript_TreeSitterTypeScript") ?? ""
            let combined = [js, ts].filter { !$0.isEmpty }.joined(separator: "\n")
            source = combined.isEmpty ? tsFallbackQuery : combined
        case .python:
            source = loadQueryFile(bundleName: "TreeSitterPython_TreeSitterPython") ?? ""
        case .go:
            source = loadQueryFile(bundleName: "TreeSitterGo_TreeSitterGo") ?? ""
        case .markdown:
            source = loadQueryFile(bundleName: "TreeSitterMarkdown_TreeSitterMarkdown") ?? ""
        case .markdownInline:
            source = loadQueryFile(bundleName: "TreeSitterMarkdown_TreeSitterMarkdownInline") ?? ""
        case .bash:
            source = loadQueryFile(bundleName: "TreeSitterBash_TreeSitterBash") ?? ""
        }

        guard !source.isEmpty, let data = source.data(using: .utf8) else {
            return nil
        }
        return try? Query(language: language, data: data)
    }

    // 精确按资源 Bundle 名称定位 queries/highlights.scm，避免子串误匹配
    private static func loadQueryFile(bundleName: String) -> String? {
        if let bundleURL = Bundle.main.url(forResource: bundleName, withExtension: "bundle"),
           let bundle = Bundle(url: bundleURL),
           let text = readHighlights(from: bundle)
        {
            return text
        }

        let targetFileName = "\(bundleName).bundle"
        for bundle in Bundle.allBundles + Bundle.allFrameworks where bundle.bundleURL.lastPathComponent == targetFileName {
            if let text = readHighlights(from: bundle) {
                return text
            }
        }

        return nil
    }

    private static func readHighlights(from bundle: Bundle) -> String? {
        if let url = bundle.url(forResource: "highlights", withExtension: "scm", subdirectory: "queries"),
           let text = try? String(contentsOf: url, encoding: .utf8)
        {
            return text
        }
        if let url = bundle.url(forResource: "highlights", withExtension: "scm"),
           let text = try? String(contentsOf: url, encoding: .utf8)
        {
            return text
        }
        return nil
    }

    private static let swiftFallbackQuery = """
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

    private static let tsFallbackQuery = """
    (comment) @comment
    (string) @string
    (template_string) @string
    (number) @number
    (type_identifier) @type
    (identifier) @variable
    ["export" "interface" "class" "const" "let" "return" "if" "else" "for" "of" "new" "private" "readonly"] @keyword
    """
}

@MainActor
final class TreeSitterAnalyzer: LanguageAnalyzer {
    let commentPrefix: String?
    private let langID: TreeSitterLanguageID
    private let parser: Parser
    private var source: String = ""
    private var currentTree: MutableTree?
    private var injectedTrees: [InjectedSubTree] = []
    private var cachedNonCodeRanges: [NSRange] = []

    init(language: TreeSitterLanguageID) {
        self.langID = language
        self.commentPrefix = language.commentPrefix
        self.parser = Parser()
        let grammar = TreeSitterRuntime.grammar(for: language)
        try? self.parser.setLanguage(grammar.language)
    }

    // 解析整份源码并缓存 AST 与非代码区间
    func parse(_ text: String) {
        if text == source, currentTree != nil {
            return
        }
        source = text
        injectedTrees.removeAll()
        cachedNonCodeRanges.removeAll()

        let grammar = TreeSitterRuntime.grammar(for: langID)
        parser.includedRanges = []
        try? parser.setLanguage(grammar.language)
        currentTree = parser.parse(text)

        guard let root = currentTree?.rootNode else {
            return
        }

        if langID == .markdown {
            parseMarkdownInjections(root: root, in: text)
        } else {
            collectNonCodeNodes(node: root, into: &cachedNonCodeRanges)
        }
    }

    // 返回光标处最小命名 AST 节点名称
    func currentNodeType(at selection: SelectionRange) -> String {
        let ordered = TextEditingEngine.clamp(selection.orderedNSRange, limit: (source as NSString).length)
        let byteRange = ordered.byteRange

        // Markdown 下优先检查内联/围栏注入子树，呈现最贴近光标的节点名
        for sub in injectedTrees.reversed() {
            if let root = sub.tree.rootNode {
                var cursor = root.descendant(in: byteRange)
                while let node = cursor {
                    if node.isNamed,
                       let type = node.nodeType,
                       type != "inline",
                       type != "program",
                       type != "module",
                       type != "source_file"
                    {
                        return type
                    }
                    cursor = node.parent
                }
            }
        }

        guard let root = currentTree?.rootNode else {
            return "-"
        }

        var cursor = root.descendant(in: byteRange)
        while let node = cursor {
            if node.isNamed, let type = node.nodeType {
                return type
            }
            cursor = node.parent
        }
        return root.nodeType ?? "source_file"
    }

    // 执行 highlights.scm 查询并用扫描线压平重叠片段
    func highlightSpans(in text: String) -> [HighlightSpan] {
        guard let tree = currentTree,
              let root = tree.rootNode
        else {
            return []
        }

        let mainGrammar = TreeSitterRuntime.grammar(for: langID)
        let context = Predicate.Context(string: text)
        var raw: [WeightedHighlightSpan] = []
        var orderSeq = 1

        if let query = mainGrammar.highlightQuery {
            for match in query.execute(node: root, in: tree).resolve(with: context) {
                for capture in match.captures {
                    guard let name = capture.name,
                          let category = Self.mapCaptureToCategory(name)
                    else {
                        continue
                    }
                    let range = capture.range
                    if range.length > 0 {
                        raw.append(WeightedHighlightSpan(
                            start: range.location,
                            end: range.upperBound,
                            category: category,
                            order: orderSeq
                        ))
                        orderSeq += 1
                    }
                }
            }
        }

        // 注入子树（Markdown 行内与围栏代码块）以更大序号优先覆盖外层规则
        orderSeq += 1000
        for sub in injectedTrees {
            guard let subRoot = sub.tree.rootNode,
                  let subQuery = TreeSitterRuntime.grammar(for: sub.langID).highlightQuery
            else {
                continue
            }
            for match in subQuery.execute(node: subRoot, in: sub.tree).resolve(with: context) {
                for capture in match.captures {
                    guard let name = capture.name,
                          let category = Self.mapCaptureToCategory(name)
                    else {
                        continue
                    }
                    let range = capture.range
                    if range.length > 0 {
                        raw.append(WeightedHighlightSpan(
                            start: range.location,
                            end: range.upperBound,
                            category: category,
                            order: orderSeq
                        ))
                        orderSeq += 1
                    }
                }
            }
        }

        return Self.flattenWeightedSpans(raw, maxLength: (text as NSString).length)
    }

    // 逐层扩大选区：先收集 AST/括号结构区间并过滤跨边界行候选，再融合词/行/括号内外与父节点链
    func expandedRange(from selection: SelectionRange, in text: String) -> SelectionRange {
        let nsText = text as NSString
        let ordered = TextEditingEngine.clamp(selection.orderedNSRange, limit: nsText.length)
        let byteRange = ordered.byteRange
        var astAndBracketCandidates: [NSRange] = []

        func collectNodeChain(from rootNode: Node) {
            var node = rootNode.descendant(in: byteRange)
            while let current = node {
                let range = current.range
                if range.length > 0, range.upperBound <= nsText.length {
                    // 跳过单字符匿名标点叶节点（如孤立的 { / } / ( / ) / [ / ]），避免紧贴括号时只选中单字符
                    let isSingleDelimiterLeaf = !current.isNamed &&
                        range.length == 1 &&
                        Self.singleCharDelimiters.contains(nsText.substring(with: range))

                    if !isSingleDelimiterLeaf {
                        astAndBracketCandidates.append(range)

                        if range.length >= 2 {
                            let firstChar = nsText.substring(with: NSRange(location: range.location, length: 1))
                            let lastChar = nsText.substring(with: NSRange(location: range.upperBound - 1, length: 1))
                            if (firstChar == "{" && lastChar == "}") ||
                                (firstChar == "(" && lastChar == ")") ||
                                (firstChar == "[" && lastChar == "]") ||
                                (firstChar == "\"" && lastChar == "\"") ||
                                (firstChar == "`" && lastChar == "`")
                            {
                                let inner = NSRange(location: range.location + 1, length: range.length - 2)
                                if inner.length > 0 {
                                    astAndBracketCandidates.append(inner)
                                }
                            }
                        }
                    }
                }
                node = current.parent
            }
        }

        for sub in injectedTrees {
            if let subRoot = sub.tree.rootNode {
                collectNodeChain(from: subRoot)
            }
        }
        if let root = currentTree?.rootNode {
            collectNodeChain(from: root)
        }

        let bracketRanges = TextEditingEngine.collectBracketPairRanges(in: text, ignoring: cachedNonCodeRanges)
        astAndBracketCandidates.append(contentsOf: bracketRanges)

        let textHierarchy = TextEditingEngine.collectTextHierarchyRanges(
            for: selection,
            in: text,
            structuralRanges: astAndBracketCandidates
        )
        let candidates = textHierarchy + astAndBracketCandidates
        return TextEditingEngine.pickExpandedCandidate(from: selection, candidates: candidates, textLength: nsText.length)
    }

    private static let singleCharDelimiters: Set<String> = [
        "{", "}", "(", ")", "[", "]", "<", ">", "\"", "'", "`", ",", ";", ":"
    ]

    // 跳过注释和字符串后查找最近未闭合的外层左括号
    func enclosingOpenBracketLocation(from offset: Int, in text: String) -> Int? {
        TextEditingEngine.findEnclosingOpenBracket(from: offset, in: text, ignoring: cachedNonCodeRanges)
    }

    // 跳过注释和字符串后查找光标附近的成对括号
    func matchingBracket(around offset: Int, in text: String) -> BracketMatchInfo? {
        TextEditingEngine.findMatchingBracket(around: offset, in: text, ignoring: cachedNonCodeRanges)
    }

    // 提取当前文件完整结构大纲条目
    func outlineItems(in text: String) -> [OutlineItem] {
        guard let root = currentTree?.rootNode else {
            return []
        }
        return extractOutline(from: root, in: text as NSString)
    }

    // MARK: - Markdown 双树与代码块注入

    private func parseMarkdownInjections(root: Node, in text: String) {
        var inlineNodes: [Node] = []
        var fenceGroups: [TreeSitterLanguageID: [Node]] = [:]

        func walk(_ node: Node) {
            let type = node.nodeType ?? ""
            if (type == "inline" || type == "pipe_table_cell") && node.byteRange.upperBound > node.byteRange.lowerBound {
                inlineNodes.append(node)
            } else if type == "fenced_code_block" {
                let children = namedChildren(of: node)
                let info = children.first { $0.nodeType == "info_string" }
                let langNode = info.flatMap { namedChildren(of: $0).first { $0.nodeType == "language" } }
                let content = children.first { $0.nodeType == "code_fence_content" }
                if let langNode,
                   let content,
                   content.byteRange.upperBound > content.byteRange.lowerBound
                {
                    let rawName = (text as NSString).substring(with: langNode.range)
                    if let targetID = TreeSitterLanguageID.fromFenceInfo(rawName) {
                        fenceGroups[targetID, default: []].append(content)
                    }
                }
            }

            for i in 0..<node.childCount {
                if let child = node.child(at: i) {
                    walk(child)
                }
            }
        }

        walk(root)

        if !inlineNodes.isEmpty {
            let inlineGrammar = TreeSitterRuntime.grammar(for: .markdownInline)
            try? parser.setLanguage(inlineGrammar.language)
            parser.includedRanges = inlineNodes.map(\.tsRange).sorted { $0.bytes.lowerBound < $1.bytes.lowerBound }
            if let subTree = parser.parse(text) {
                injectedTrees.append(InjectedSubTree(langID: .markdownInline, tree: subTree))
            }
        }

        for (subLangID, nodes) in fenceGroups {
            let subGrammar = TreeSitterRuntime.grammar(for: subLangID)
            try? parser.setLanguage(subGrammar.language)
            for contentNode in nodes {
                parser.includedRanges = [contentNode.tsRange]
                if let subTree = parser.parse(text) {
                    injectedTrees.append(InjectedSubTree(langID: subLangID, tree: subTree))
                    if let subRoot = subTree.rootNode {
                        collectNonCodeNodes(node: subRoot, into: &cachedNonCodeRanges)
                    }
                }
            }
        }

        parser.includedRanges = []
    }

    // MARK: - 非代码区间收集（注释与字符串主体，放行插值表达式）

    private func collectNonCodeNodes(node: Node, into result: inout [NSRange]) {
        guard let type = node.nodeType else {
            return
        }

        if type == "comment" || type == "multiline_comment" || type == "line_comment" || type == "block_comment" {
            result.append(node.range)
            return
        }

        if type == "line_str_text" ||
            type == "multi_line_str_text" ||
            type == "string_fragment" ||
            type == "string_content" ||
            type == "raw_string_literal" ||
            type == "regex_pattern"
        {
            result.append(node.range)
            return
        }

        if type == "string" || type == "template_string" || type == "interpreted_string_literal" {
            let hasInterpolation = namedChildren(of: node).contains { child in
                let ct = child.nodeType ?? ""
                return ct == "template_substitution" ||
                    ct == "interpolation" ||
                    ct == "string_content" ||
                    ct == "string_fragment"
            }
            if !hasInterpolation {
                result.append(node.range)
                return
            }
        }

        for idx in 0..<node.childCount {
            if let child = node.child(at: idx) {
                collectNonCodeNodes(node: child, into: &result)
            }
        }
    }

    // MARK: - 多语言大纲提取（Swift / TypeScript / Python / Go / Markdown）

    private func extractOutline(from root: Node, in nsText: NSString) -> [OutlineItem] {
        var items: [OutlineItem] = []
        var seq = 0

        func pushItem(_ nameNode: Node?, kind: OutlineItemKind, depth: Int) {
            guard let nameNode else { return }
            let range = nameNode.range
            guard range.length > 0, range.upperBound <= nsText.length else { return }
            let name = nsText.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            seq += 1
            items.append(OutlineItem(
                id: "\(langID.rawValue)-\(seq)",
                name: name,
                kind: kind,
                depth: depth,
                offset: range.location,
                line: Int(nameNode.pointRange.lowerBound.row) + 1
            ))
        }

        switch langID {
        case .swift:
            func visitSwift(_ node: Node, depth: Int) {
                let type = node.nodeType ?? ""
                switch type {
                case "protocol_declaration":
                    pushItem(node.child(byFieldName: "name"), kind: .protocol, depth: depth)
                    for child in namedChildren(of: node) {
                        if child.nodeType == "protocol_body" {
                            visitSwift(child, depth: depth + 1)
                        }
                    }
                case "class_declaration":
                    let kindToken = node.child(byFieldName: "declaration_kind").map { nsText.substring(with: $0.range) } ?? "class"
                    let itemKind: OutlineItemKind = switch kindToken {
                    case "struct": .struct
                    case "enum": .enum
                    default: .class
                    }
                    pushItem(node.child(byFieldName: "name"), kind: itemKind, depth: depth)
                    for child in namedChildren(of: node) {
                        if child.nodeType == "class_body" || child.nodeType == "enum_class_body" {
                            visitSwift(child, depth: depth + 1)
                        }
                    }
                case "init_declaration":
                    let initNode = node.child(byFieldName: "name") ?? node
                    pushItem(initNode, kind: .method, depth: depth)
                case "deinit_declaration":
                    pushItem(node, kind: .method, depth: depth)
                case "function_declaration", "protocol_function_declaration":
                    let isTop = depth == 0
                    pushItem(node.child(byFieldName: "name"), kind: isTop ? .function : .method, depth: depth)
                case "property_declaration", "protocol_property_declaration":
                    if depth <= 1 {
                        let pattern = node.child(byFieldName: "name") ?? namedChildren(of: node).first { $0.nodeType == "pattern" }
                        let nameNode = pattern.flatMap { namedChildren(of: $0).first } ?? pattern
                        pushItem(nameNode, kind: depth == 0 ? .variable : .property, depth: depth)
                    }
                default:
                    for child in namedChildren(of: node) {
                        visitSwift(child, depth: depth)
                    }
                }
            }
            visitSwift(root, depth: 0)

        case .typescript:
            func visitTS(_ node: Node, memberDepth: Int) {
                let type = node.nodeType ?? ""
                switch type {
                case "interface_declaration":
                    pushItem(node.child(byFieldName: "name"), kind: .interface, depth: 0)
                    for child in namedChildren(of: node) { visitTS(child, memberDepth: 1) }
                case "type_alias_declaration":
                    pushItem(node.child(byFieldName: "name"), kind: .interface, depth: 0)
                case "class_declaration":
                    pushItem(node.child(byFieldName: "name"), kind: .class, depth: 0)
                    for child in namedChildren(of: node) { visitTS(child, memberDepth: 1) }
                case "property_signature", "public_field_definition":
                    pushItem(node.child(byFieldName: "name"), kind: .property, depth: max(1, memberDepth))
                case "method_signature", "method_definition":
                    pushItem(node.child(byFieldName: "name"), kind: .method, depth: max(1, memberDepth))
                case "function_declaration":
                    let parentType = node.parent?.nodeType ?? ""
                    let isTop = parentType == "program" || parentType == "export_statement"
                    pushItem(node.child(byFieldName: "name"), kind: .function, depth: isTop ? 0 : memberDepth)
                case "lexical_declaration", "variable_declaration":
                    let parentType = node.parent?.nodeType ?? ""
                    if parentType == "program" || parentType == "export_statement" {
                        for decl in namedChildren(of: node) where decl.nodeType == "variable_declarator" {
                            pushItem(decl.child(byFieldName: "name"), kind: .variable, depth: 0)
                        }
                    }
                default:
                    for child in namedChildren(of: node) { visitTS(child, memberDepth: memberDepth) }
                }
            }
            visitTS(root, memberDepth: 0)

        case .python:
            func visitPy(_ node: Node, insideClass: Bool, insideFunc: Bool) {
                let type = node.nodeType ?? ""
                switch type {
                case "class_definition":
                    pushItem(node.child(byFieldName: "name"), kind: .class, depth: 0)
                    if let body = node.child(byFieldName: "body") {
                        for child in namedChildren(of: body) { visitPy(child, insideClass: true, insideFunc: false) }
                    }
                case "function_definition":
                    pushItem(node.child(byFieldName: "name"), kind: insideClass ? .method : .function, depth: insideClass ? 1 : 0)
                    if let body = node.child(byFieldName: "body") {
                        for child in namedChildren(of: body) { visitPy(child, insideClass: insideClass, insideFunc: true) }
                    }
                case "assignment":
                    if !insideFunc, let left = node.child(byFieldName: "left"), left.nodeType == "identifier" {
                        pushItem(left, kind: insideClass ? .property : .variable, depth: insideClass ? 1 : 0)
                    }
                default:
                    for child in namedChildren(of: node) { visitPy(child, insideClass: insideClass, insideFunc: insideFunc) }
                }
            }
            visitPy(root, insideClass: false, insideFunc: false)

        case .go:
            func visitGo(_ node: Node) {
                let type = node.nodeType ?? ""
                switch type {
                case "type_spec":
                    let nameNode = node.child(byFieldName: "name")
                    let typeNode = node.child(byFieldName: "type")
                    let kind: OutlineItemKind = (typeNode?.nodeType == "interface_type") ? .interface : .struct
                    pushItem(nameNode, kind: kind, depth: 0)
                    if let typeNode { visitGo(typeNode) }
                case "field_declaration":
                    if hasDirectAncestor(node, ancestors: ["struct_type"], stopTypes: ["function_declaration", "method_declaration"]) {
                        for child in namedChildren(of: node) where child.nodeType == "field_identifier" {
                            pushItem(child, kind: .property, depth: 1)
                        }
                    }
                case "method_declaration":
                    pushItem(node.child(byFieldName: "name"), kind: .method, depth: 0)
                case "function_declaration":
                    pushItem(node.child(byFieldName: "name"), kind: .function, depth: 0)
                case "var_spec", "const_spec":
                    if node.parent?.parent?.nodeType == "source_file" {
                        pushItem(node.child(byFieldName: "name"), kind: .variable, depth: 0)
                    }
                default:
                    for child in namedChildren(of: node) { visitGo(child) }
                }
            }
            visitGo(root)

        case .markdown:
            func visitMD(_ node: Node) {
                let type = node.nodeType ?? ""
                if type == "atx_heading" {
                    let children = namedChildren(of: node)
                    let marker = children.first { ($0.nodeType ?? "").hasPrefix("atx_h") }
                    let content = children.first { $0.nodeType == "heading_content" || $0.nodeType == "inline" }
                    let digits = marker?.nodeType?.filter(\.isNumber) ?? "1"
                    let level = Int(digits) ?? 1
                    pushItem(content ?? node, kind: .heading, depth: min(2, max(0, level - 1)))
                    return
                }
                if type == "fenced_code_block" {
                    return
                }
                for child in namedChildren(of: node) { visitMD(child) }
            }
            visitMD(root)

        case .markdownInline, .bash:
            break
        }

        return items
    }

    // MARK: - 树遍历与高亮扫描线工具

    private func namedChildren(of node: Node) -> [Node] {
        (0..<node.namedChildCount).compactMap { node.namedChild(at: $0) }
    }

    private func hasDirectAncestor(_ node: Node, ancestors: Set<String>, stopTypes: Set<String>) -> Bool {
        var cur = node.parent
        while let current = cur {
            if let type = current.nodeType {
                if ancestors.contains(type) { return true }
                if stopTypes.contains(type) { return false }
            }
            cur = current.parent
        }
        return false
    }

    // 将官方 highlights.scm capture 名称映射为统一配色语义类别
    private static func mapCaptureToCategory(_ name: String) -> SyntaxTokenCategory? {
        if name.hasPrefix("comment") || name == "text.strike" { return .comment }
        if name.hasPrefix("string") || name == "escape" || name == "text.literal" || name == "text.uri" { return .string }
        if name.hasPrefix("keyword") || name == "include" || name == "boolean" || name == "text.strong" { return .keyword }
        if name.hasPrefix("type") || name == "constructor" || name == "text.emphasis" { return .type }
        if name.hasPrefix("function") || name == "text.title" || name == "text.reference" { return .function }
        if name == "number" || name == "float" || name.hasPrefix("constant") { return .number }
        if name.hasPrefix("property") || name == "variable.builtin" || name == "variable.parameter" { return .property }
        if name == "operator" || name.hasPrefix("punctuation") { return .operator }
        return nil
    }

    // 扫描线算法：将嵌套/重叠的高亮区间压平为严格升序、互不重叠的 HighlightSpan
    private static func flattenWeightedSpans(_ rawSpans: [WeightedHighlightSpan], maxLength: Int) -> [HighlightSpan] {
        let valid = rawSpans.filter { $0.end > $0.start && $0.start >= 0 && $0.end <= maxLength }
        guard !valid.isEmpty else {
            return []
        }

        var pointSet = Set<Int>()
        for s in valid {
            pointSet.insert(s.start)
            pointSet.insert(s.end)
        }
        let points = pointSet.sorted()
        guard points.count >= 2 else {
            return []
        }

        let byStart = valid.sorted { $0.start < $1.start }
        var active: [WeightedHighlightSpan] = []
        var cursor = 0
        var result: [HighlightSpan] = []

        for i in 0..<(points.count - 1) {
            let segStart = points[i]
            let segEnd = points[i + 1]
            if segEnd <= segStart { continue }

            while cursor < byStart.count && byStart[cursor].start <= segStart {
                active.append(byStart[cursor])
                cursor += 1
            }
            active.removeAll { $0.end <= segStart }
            guard !active.isEmpty else { continue }

            var winner = active[0]
            var winnerLen = winner.end - winner.start
            for cand in active.dropFirst() {
                let candLen = cand.end - cand.start
                if candLen < winnerLen || (candLen == winnerLen && cand.order > winner.order) {
                    winner = cand
                    winnerLen = candLen
                }
            }

            if let last = result.last,
               last.range.upperBound == segStart,
               last.category == winner.category
            {
                result[result.count - 1] = HighlightSpan(
                    range: NSRange(location: last.range.location, length: segEnd - last.range.location),
                    category: winner.category
                )
            } else {
                result.append(HighlightSpan(
                    range: NSRange(location: segStart, length: segEnd - segStart),
                    category: winner.category
                ))
            }
        }

        return result
    }
}
