// EditorState.swift
// 核心协调器：串联 STTextView、TreeSitterEngine、TextEditingEngine、KeymapStore 与查找/设置面板

import AppKit
import Combine
import Foundation
import STTextView

@MainActor
final class EditorState: ObservableObject {
    // 编辑器源码全文
    @Published var text: String = CodeSample.initialSwiftCode
    // 状态栏实时指标
    @Published var lineNumber: Int = 1
    @Published var columnNumber: Int = 1
    @Published var cursorCount: Int = 1
    @Published var astNodeType: String = "source_file"
    @Published var lastActionTitle: String = "就绪"

    // 搜索与替换栏状态
    @Published var isSearchBarVisible: Bool = false
    @Published var isReplaceMode: Bool = false
    @Published var searchQuery: String = ""
    @Published var replaceQuery: String = ""
    @Published var searchMatches: [NSRange] = []
    @Published var activeSearchIndex: Int? = nil

    // 快捷键设置面板与当前正在录制的命令
    @Published var isKeymapSheetPresented: Bool = false
    @Published var recordingCommand: EditorCommand? = nil

    let keymapStore = KeymapStore()
    let treeSitter = TreeSitterEngine()
    weak var textView: STTextView?

    // 内部状态：IDEA 可逆列扩展锚点、AST 缩小选区历史栈、程序化更新防重入标记
    private var columnCaretAnchor: ColumnCaretAnchor?
    private var selectionHistoryStack: [NSRange] = []
    private var isProgrammaticUpdate: Bool = false
    private var cachedSyntaxSpans: [HighlightSpan] = []

    // 绑定 STTextView 实例并完成首次 Tree-sitter 解析和高亮
    func attach(textView: STTextView) {
        self.textView = textView
        treeSitter.parse(text)
        cachedSyntaxSpans = treeSitter.highlightSpans(in: text)
        refreshSelectionAndDecorations(in: textView)
    }

    // MARK: - 来自 STTextView 的自然编辑/点击回调

    func handleNativeTextDidChange(in textView: STTextView) {
        guard !isProgrammaticUpdate else {
            return
        }

        // 普通打字会重置列光标扩展锚点与 AST 选区历史栈
        columnCaretAnchor = nil
        selectionHistoryStack.removeAll()
        text = textView.text ?? ""
        treeSitter.parse(text)
        cachedSyntaxSpans = treeSitter.highlightSpans(in: text)
        refreshSearchMatchesOnly()
        refreshSelectionAndDecorations(in: textView)
    }

    func handleNativeSelectionDidChange(in textView: STTextView) {
        guard !isProgrammaticUpdate else {
            return
        }

        // 鼠标点击或普通移动光标时清除列光标扩展锚点与 AST 选区栈
        columnCaretAnchor = nil
        selectionHistoryStack.removeAll()
        refreshSelectionAndDecorations(in: textView)
    }

    // MARK: - 统一执行编辑器命令

    func execute(_ command: EditorCommand) {
        guard let textView else {
            return
        }

        lastActionTitle = command.title

        switch command {
        case .openFind:
            openSearchBar(replaceMode: false, from: textView)
        case .openReplace:
            openSearchBar(replaceMode: true, from: textView)
        case .openKeymap:
            isKeymapSheetPresented = true
        case .cloneCaretBelow:
            applyColumnCaret(direction: .down, on: textView)
        case .cloneCaretAbove:
            applyColumnCaret(direction: .up, on: textView)
        case .collapseToSingleCursor:
            collapseCursors(on: textView)
        case .expandSelection:
            expandASTSelection(on: textView)
        case .shrinkSelection:
            shrinkASTSelection(on: textView)
        case .jumpToEnclosingOpenBracket:
            jumpToEnclosingOpenBracket(on: textView)
        case .jumpToMatchingBracket:
            jumpToMatchingBracket(on: textView)
        default:
            applyTextOrNavigationCommand(command, on: textView)
        }
    }

    // 重置示例代码
    func resetSample() {
        guard let textView else {
            return
        }

        columnCaretAnchor = nil
        selectionHistoryStack.removeAll()
        applyProgrammaticEdit(
            newText: CodeSample.initialSwiftCode,
            newSelections: [NSRange(location: 0, length: 0)],
            on: textView
        )
        lastActionTitle = "已重置示例"
    }

    // MARK: - 搜索与替换控制

    func updateSearchQuery(_ query: String) {
        searchQuery = query
        refreshSearchMatchesOnly()
        if !searchMatches.isEmpty {
            activeSearchIndex = 0
            if let textView {
                jumpToSearchMatch(at: 0, on: textView)
            }
        } else {
            activeSearchIndex = nil
            if let textView {
                refreshSelectionAndDecorations(in: textView)
            }
        }
    }

    func findNextMatch() {
        guard let textView, !searchMatches.isEmpty else {
            return
        }

        let next = ((activeSearchIndex ?? -1) + 1) % searchMatches.count
        activeSearchIndex = next
        jumpToSearchMatch(at: next, on: textView)
    }

    func findPreviousMatch() {
        guard let textView, !searchMatches.isEmpty else {
            return
        }

        let prev = ((activeSearchIndex ?? 0) - 1 + searchMatches.count) % searchMatches.count
        activeSearchIndex = prev
        jumpToSearchMatch(at: prev, on: textView)
    }

    func replaceCurrentMatch() {
        guard let textView,
              let index = activeSearchIndex,
              searchMatches.indices.contains(index)
        else {
            return
        }

        let targetRange = searchMatches[index]
        let mutable = NSMutableString(string: text)
        mutable.replaceCharacters(in: targetRange, with: replaceQuery)
        let afterCaret = NSRange(location: targetRange.location + (replaceQuery as NSString).length, length: 0)

        applyProgrammaticEdit(newText: mutable as String, newSelections: [afterCaret], on: textView)
        refreshSearchMatchesOnly()
        if !searchMatches.isEmpty {
            let nextIndex = min(index, searchMatches.count - 1)
            activeSearchIndex = nextIndex
            jumpToSearchMatch(at: nextIndex, on: textView)
        } else {
            activeSearchIndex = nil
        }
    }

    func replaceAllMatches() {
        guard let textView, !searchQuery.isEmpty, !searchMatches.isEmpty else {
            return
        }

        let updated = text.replacingOccurrences(of: searchQuery, with: replaceQuery)
        applyProgrammaticEdit(newText: updated, newSelections: [NSRange(location: 0, length: 0)], on: textView)
        refreshSearchMatchesOnly()
        activeSearchIndex = nil
    }

    func closeSearchBar() {
        isSearchBarVisible = false
        searchMatches = []
        activeSearchIndex = nil
        if let textView {
            textView.window?.makeFirstResponder(textView)
            refreshSelectionAndDecorations(in: textView)
        }
    }

    // MARK: - 内部命令执行实现

    private func openSearchBar(replaceMode: Bool, from textView: STTextView) {
        isSearchBarVisible = true
        isReplaceMode = replaceMode

        // 若编辑器当前有非空单行选区，自动带入搜索框
        let selections = IdeaEditorView.readSelections(from: textView)
        if let first = selections.first, first.length > 0 {
            let nsText = text as NSString
            let selected = nsText.substring(with: TextEditingEngine.clamp(first, limit: nsText.length))
            if !selected.contains("\n") {
                searchQuery = selected
            }
        }
        refreshSearchMatchesOnly()
        activeSearchIndex = searchMatches.isEmpty ? nil : 0
        refreshSelectionAndDecorations(in: textView)
    }

    private func applyColumnCaret(direction: CaretExtendDirection, on textView: STTextView) {
        selectionHistoryStack.removeAll()
        let current = IdeaEditorView.readSelections(from: textView)
        let updated = TextEditingEngine.updateColumnCarets(
            direction: direction,
            in: text,
            currentSelections: current,
            anchorState: columnCaretAnchor
        )

        columnCaretAnchor = updated.nextAnchor
        applyProgrammaticSelection(updated.selections, on: textView)
    }

    private func collapseCursors(on textView: STTextView) {
        columnCaretAnchor = nil
        selectionHistoryStack.removeAll()
        let current = IdeaEditorView.readSelections(from: textView)
        if let first = current.first {
            applyProgrammaticSelection([NSRange(location: first.location, length: 0)], on: textView)
        }
    }

    private func expandASTSelection(on textView: STTextView) {
        columnCaretAnchor = nil
        let current = IdeaEditorView.readSelections(from: textView).first ?? NSRange(location: 0, length: 0)
        let expanded = treeSitter.expandedRange(from: current, in: text)
        if !NSEqualRanges(expanded, current) {
            selectionHistoryStack.append(current)
            applyProgrammaticSelection([expanded], on: textView)
        }
    }

    private func shrinkASTSelection(on textView: STTextView) {
        columnCaretAnchor = nil
        guard let previous = selectionHistoryStack.popLast() else {
            return
        }
        applyProgrammaticSelection([previous], on: textView)
    }

    private func jumpToEnclosingOpenBracket(on textView: STTextView) {
        columnCaretAnchor = nil
        selectionHistoryStack.removeAll()
        let current = IdeaEditorView.readSelections(from: textView).first ?? NSRange(location: 0, length: 0)
        if let openLoc = treeSitter.enclosingOpenBracketLocation(from: current.location, in: text) {
            applyProgrammaticSelection([NSRange(location: openLoc, length: 0)], on: textView)
        }
    }

    private func jumpToMatchingBracket(on textView: STTextView) {
        columnCaretAnchor = nil
        selectionHistoryStack.removeAll()
        let current = IdeaEditorView.readSelections(from: textView).first ?? NSRange(location: 0, length: 0)
        if let info = treeSitter.matchingBracket(around: current.location, in: text) {
            applyProgrammaticSelection([NSRange(location: info.targetLocation, length: 0)], on: textView)
        }
    }

    private func applyTextOrNavigationCommand(_ command: EditorCommand, on textView: STTextView) {
        columnCaretAnchor = nil
        selectionHistoryStack.removeAll()
        let current = IdeaEditorView.readSelections(from: textView)

        switch command {
        case .moveToLineStart:
            applyProgrammaticSelection(TextEditingEngine.moveToLineStart(in: text, selections: current), on: textView)
        case .moveToLineEnd:
            applyProgrammaticSelection(TextEditingEngine.moveToLineEnd(in: text, selections: current), on: textView)
        case .moveToFileStart:
            applyProgrammaticSelection(TextEditingEngine.moveToFileStart(), on: textView)
        case .moveToFileEnd:
            applyProgrammaticSelection(TextEditingEngine.moveToFileEnd(in: text), on: textView)
        case .moveWordLeft:
            applyProgrammaticSelection(TextEditingEngine.moveWordLeft(in: text, selections: current), on: textView)
        case .moveWordRight:
            applyProgrammaticSelection(TextEditingEngine.moveWordRight(in: text, selections: current), on: textView)
        case .deleteLine:
            let res = TextEditingEngine.deleteLines(in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .duplicateLine:
            let res = TextEditingEngine.duplicateLines(in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .splitLine:
            let res = TextEditingEngine.splitLines(in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .joinLines:
            let res = TextEditingEngine.joinLines(in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .insertLineBelow:
            let res = TextEditingEngine.insertLineBelow(in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .insertLineAbove:
            let res = TextEditingEngine.insertLineAbove(in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .moveLineUp:
            let res = TextEditingEngine.moveLines(direction: .up, in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .moveLineDown:
            let res = TextEditingEngine.moveLines(direction: .down, in: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        default:
            break
        }
    }

    // 通过 STTextView.replaceCharacters 写回改动，保留原生 Undo 能力
    private func applyProgrammaticEdit(newText: String, newSelections: [NSRange], on textView: STTextView) {
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }

        let oldLength = ((textView.text ?? "") as NSString).length
        textView.replaceCharacters(in: NSRange(location: 0, length: oldLength), with: newText)
        text = textView.text ?? newText
        treeSitter.parse(text)
        cachedSyntaxSpans = treeSitter.highlightSpans(in: text)

        IdeaEditorView.applySelections(newSelections, to: textView)
        refreshSelectionAndDecorations(in: textView)
    }

    private func applyProgrammaticSelection(_ newSelections: [NSRange], on textView: STTextView) {
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }

        IdeaEditorView.applySelections(newSelections, to: textView)
        refreshSelectionAndDecorations(in: textView)
    }

    private func jumpToSearchMatch(at index: Int, on textView: STTextView) {
        guard searchMatches.indices.contains(index) else {
            return
        }
        applyProgrammaticSelection([searchMatches[index]], on: textView)
    }

    private func refreshSearchMatchesOnly() {
        guard isSearchBarVisible, !searchQuery.isEmpty else {
            searchMatches = []
            return
        }
        searchMatches = TextEditingEngine.searchRanges(query: searchQuery, in: text)
    }

    // 统一刷新状态栏指标、括号高亮、匹配词全篇高亮与语法着色
    private func refreshSelectionAndDecorations(in textView: STTextView) {
        let selections = IdeaEditorView.readSelections(from: textView)
        let primary = selections.first ?? NSRange(location: 0, length: 0)
        let lc = TextEditingEngine.lineAndColumn(at: primary.location, in: text)

        lineNumber = lc.line + 1
        columnNumber = lc.column + 1
        cursorCount = selections.count
        astNodeType = treeSitter.currentNodeType(at: primary)

        let occurrences = TextEditingEngine.occurrenceRanges(for: primary, in: text)
        var bracketRanges: [NSRange] = []
        if let bracketInfo = treeSitter.matchingBracket(around: primary.location, in: text) {
            bracketRanges = [
                NSRange(location: bracketInfo.openLocation, length: 1),
                NSRange(location: bracketInfo.closeLocation, length: 1),
            ]
        }

        IdeaEditorView.applyDecorations(
            to: textView,
            syntaxSpans: cachedSyntaxSpans,
            bracketHighlightRanges: bracketRanges,
            occurrenceRanges: occurrences,
            searchRanges: isSearchBarVisible ? searchMatches : [],
            activeSearchIndex: activeSearchIndex
        )
    }
}
