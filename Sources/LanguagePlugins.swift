// LanguagePlugins.swift
// 可拔插语言插件与能力注册表：将编辑核心与 Tree-sitter / 纯文本分析器解耦，支持按语言能力裁剪命令

import Foundation

// 语言分析器统一契约：核心编辑层仅依赖此协议
@MainActor
protocol LanguageAnalyzer: AnyObject {
    var commentPrefix: String? { get }
    func parse(_ text: String)
    func currentNodeType(at selection: SelectionRange) -> String
    func highlightSpans(in text: String) -> [HighlightSpan]
    func expandedRange(from selection: SelectionRange, in text: String) -> SelectionRange
    func enclosingOpenBracketLocation(from offset: Int, in text: String) -> Int?
    func matchingBracket(around offset: Int, in text: String) -> BracketMatchInfo?
    func outlineItems(in text: String) -> [OutlineItem]
}

// 语言插件描述符
struct LanguagePlugin: Identifiable {
    let id: String
    let label: String
    let fileName: String
    let sample: String
    let capabilities: Set<EditorCapability>
    let makeAnalyzer: @MainActor () -> LanguageAnalyzer
}

// 纯文本分析器：零语法树依赖，提供词/行/自然段落扩选与基础括号匹配
@MainActor
final class PlainTextAnalyzer: LanguageAnalyzer {
    let commentPrefix: String? = nil
    private var source: String = ""

    func parse(_ text: String) {
        source = text
    }

    func currentNodeType(at selection: SelectionRange) -> String {
        selection.isCollapsed ? "plain_text" : "selection"
    }

    func highlightSpans(in text: String) -> [HighlightSpan] {
        []
    }

    func expandedRange(from selection: SelectionRange, in text: String) -> SelectionRange {
        let nsText = text as NSString
        let bracketRanges = TextEditingEngine.collectBracketPairRanges(in: text, ignoring: [])
        var candidates = TextEditingEngine.collectTextHierarchyRanges(
            for: selection,
            in: text,
            structuralRanges: bracketRanges
        )
        candidates.append(contentsOf: bracketRanges)
        return TextEditingEngine.pickExpandedCandidate(from: selection, candidates: candidates, textLength: nsText.length)
    }

    func enclosingOpenBracketLocation(from offset: Int, in text: String) -> Int? {
        TextEditingEngine.findEnclosingOpenBracket(from: offset, in: text, ignoring: [])
    }

    func matchingBracket(around offset: Int, in text: String) -> BracketMatchInfo? {
        TextEditingEngine.findMatchingBracket(around: offset, in: text, ignoring: [])
    }

    func outlineItems(in text: String) -> [OutlineItem] {
        []
    }
}

// 运行时语言插件注册表
@MainActor
final class EditorPluginRegistry {
    let languages: [LanguagePlugin]
    private let languageMap: [String: LanguagePlugin]
    private let plainTextPlugin: LanguagePlugin

    init() {
        let plain = LanguagePlugin(
            id: "text",
            label: "纯文本",
            fileName: "notes.txt",
            sample: CodeSample.plainTextSample,
            capabilities: [],
            makeAnalyzer: { PlainTextAnalyzer() }
        )
        self.plainTextPlugin = plain

        let fullCaps: Set<EditorCapability> = [.ast, .comment, .outline, .format]
        let builtIn: [LanguagePlugin] = [
            LanguagePlugin(
                id: "swift",
                label: "Swift",
                fileName: "TaskFormatter.swift",
                sample: CodeSample.swiftSample,
                capabilities: fullCaps,
                makeAnalyzer: { TreeSitterAnalyzer(language: .swift) }
            ),
            LanguagePlugin(
                id: "typescript",
                label: "TypeScript",
                fileName: "taskFormatter.ts",
                sample: CodeSample.typeScriptSample,
                capabilities: fullCaps,
                makeAnalyzer: { TreeSitterAnalyzer(language: .typescript) }
            ),
            LanguagePlugin(
                id: "python",
                label: "Python",
                fileName: "task_formatter.py",
                sample: CodeSample.pythonSample,
                capabilities: fullCaps,
                makeAnalyzer: { TreeSitterAnalyzer(language: .python) }
            ),
            LanguagePlugin(
                id: "go",
                label: "Go",
                fileName: "task_formatter.go",
                sample: CodeSample.goSample,
                capabilities: fullCaps,
                makeAnalyzer: { TreeSitterAnalyzer(language: .go) }
            ),
            LanguagePlugin(
                id: "markdown",
                label: "Markdown",
                fileName: "guide.md",
                sample: CodeSample.markdownSample,
                capabilities: fullCaps,
                makeAnalyzer: { TreeSitterAnalyzer(language: .markdown) }
            ),
            plain,
        ]

        self.languages = builtIn
        self.languageMap = Dictionary(uniqueKeysWithValues: builtIn.map { ($0.id, $0) })
    }

    var defaultMode: String {
        languages.first?.id ?? plainTextPlugin.id
    }

    func plugin(for mode: String) -> LanguagePlugin {
        languageMap[mode] ?? plainTextPlugin
    }

    func capabilities(for mode: String) -> Set<EditorCapability> {
        plugin(for: mode).capabilities
    }

    func activeCommands(for mode: String) -> Set<EditorCommand> {
        let caps = capabilities(for: mode)
        return Set(EditorCommand.allCases.filter { $0.isSupported(by: caps) })
    }

    func makeAnalyzer(for mode: String) -> LanguageAnalyzer {
        plugin(for: mode).makeAnalyzer()
    }
}
