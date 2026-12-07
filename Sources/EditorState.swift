// EditorState.swift
// 核心协调器：串联 STTextView、可拔插语言插件（Tree-sitter/纯文本）、代码格式化、33 个命令状态机与浮层上下文

import AppKit
import Combine
import Foundation
import STTextView

@MainActor
final class EditorState: ObservableObject {
    // 能力插件注册表与当前语言模式
    let pluginRegistry = EditorPluginRegistry()
    @Published private(set) var languageMode: String

    // 编辑器源码全文与双向选区列表
    @Published var text: String
    @Published private(set) var selections: [SelectionRange] = [.collapsed(0)]

    // 状态栏实时指标
    @Published var lineNumber: Int = 1
    @Published var columnNumber: Int = 1
    @Published var cursorCount: Int = 1
    @Published var astNodeType: String = "source_file"
    @Published var lastActionTitle: String = "就绪"
    @Published private(set) var outlineItems: [OutlineItem] = []

    // 活跃浮层（find / replace / gotoLine / outline / none）
    @Published var activeOverlay: ActiveOverlay = .none

    // 搜索与替换栏状态
    @Published var searchQuery: String = ""
    @Published var replaceQuery: String = ""
    @Published var isCaseSensitive: Bool = false
    @Published var isWholeWord: Bool = false
    @Published var searchMatches: [NSRange] = []
    @Published var activeSearchIndex: Int? = nil

    // 快捷键设置面板与当前正在录制的命令
    @Published var isKeymapSheetPresented: Bool = false
    @Published var recordingCommand: EditorCommand? = nil

    let keymapStore = KeymapStore()
    weak var textView: STTextView?

    private var analyzer: LanguageAnalyzer
    private var cachedSyntaxSpans: [HighlightSpan] = []
    private var isProgrammaticUpdate: Bool = false

    // 四类 IDEA 可逆操作栈（匹配 keyshorts/spec 状态机语义）
    private var columnCaretAnchor: ColumnCaretAnchor?
    private var selectionHistory: [SelectionRange] = []
    private var bracketHistory: [SelectionRange] = []
    private var occurrenceHistory: [[SelectionRange]] = []

    private enum TransientStackKind {
        case none
        case column
        case selection
        case bracket
        case occurrence
    }

    init() {
        let initialMode = pluginRegistry.defaultMode
        let plugin = pluginRegistry.plugin(for: initialMode)
        self.languageMode = plugin.id
        self.text = plugin.sample
        self.analyzer = plugin.makeAnalyzer()
    }

    // 当前语言插件元数据、生效能力集与激活命令集
    var currentLanguagePlugin: LanguagePlugin {
        pluginRegistry.plugin(for: languageMode)
    }

    var activeCapabilities: Set<EditorCapability> {
        pluginRegistry.capabilities(for: languageMode)
    }

    var activeCommands: Set<EditorCommand> {
        pluginRegistry.activeCommands(for: languageMode)
    }

    var totalLineCount: Int {
        TextEditingEngine.computeLineBounds(in: text).count
    }

    // 兼容查找条展示开关
    var isSearchBarVisible: Bool {
        activeOverlay == .find || activeOverlay == .replace
    }

    var isReplaceMode: Bool {
        get { activeOverlay == .replace }
        set {
            if newValue {
                activeOverlay = .replace
            } else if activeOverlay == .replace {
                activeOverlay = .find
            }
        }
    }

    // 绑定 STTextView 实例并完成首次语法解析和装饰
    func attach(textView: STTextView) {
        self.textView = textView
        reparseAndRefreshSyntax()
        refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: true)
    }

    // MARK: - 语言切换与重置示例

    func switchLanguage(to mode: String) {
        let plugin = pluginRegistry.plugin(for: mode)
        languageMode = plugin.id
        analyzer = plugin.makeAnalyzer()
        resetTransientStacks()
        activeOverlay = .none

        if let textView {
            isProgrammaticUpdate = true
            textView.text = plugin.sample
            textView.undoManager?.removeAllActions()
            text = textView.text ?? plugin.sample
            reparseAndRefreshSyntax()
            selections = [.collapsed(0)]
            IdeaEditorView.applySelections(selections, to: textView)
            isProgrammaticUpdate = false
            refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
            focusEditor()
        } else {
            text = plugin.sample
            selections = [.collapsed(0)]
            reparseAndRefreshSyntax()
        }

        lastActionTitle = "切换语言: \(plugin.label)"
    }

    func resetSample() {
        guard let textView else {
            return
        }
        resetTransientStacks()
        activeOverlay = .none
        applyProgrammaticEdit(
            newText: currentLanguagePlugin.sample,
            newSelections: [.collapsed(0)],
            on: textView
        )
        lastActionTitle = "已重置示例"
        focusEditor()
    }

    func focusEditor() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: - 来自 STTextView 的自然编辑/点击回调

    func handleNativeTextDidChange(in textView: STTextView) {
        guard !isProgrammaticUpdate else {
            return
        }

        resetTransientStacks()
        text = textView.text ?? ""
        reparseAndRefreshSyntax()
        refreshSearchMatchesOnly()
        refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: true)
    }

    func handleNativeSelectionDidChange(in textView: STTextView) {
        guard !isProgrammaticUpdate else {
            return
        }

        // 若延迟到达的原生选区通知仍与状态机当前选区一致，说明源于自身程序化布局/滚动，不清空可逆状态栈
        let viewRanges = IdeaEditorView.readRanges(from: textView)
        let length = (text as NSString).length
        let currentRanges = TextEditingEngine.normalizeSelections(selections, limit: length).map(\.orderedNSRange)
        if viewRanges.count == currentRanges.count,
           zip(viewRanges, currentRanges).allSatisfy({ NSEqualRanges($0.0, $0.1) })
        {
            return
        }

        resetTransientStacks()
        refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: true)
    }

    // MARK: - 统一执行全部 33 个 IDEA 编辑器命令

    func execute(_ command: EditorCommand, extendSelection: Bool = false, fromSidebar: Bool = false) {
        guard activeCommands.contains(command), let textView else {
            return
        }

        let baseTitle = command.displayTitle(capabilities: activeCapabilities)
        lastActionTitle = extendSelection ? "\(baseTitle)（选中）" : baseTitle

        switch command {
        case .openFind:
            openSearchBar(replaceMode: false, from: textView)
            return
        case .openReplace:
            openSearchBar(replaceMode: true, from: textView)
            return
        case .gotoLine:
            activeOverlay = .gotoLine
            searchMatches = []
            activeSearchIndex = nil
            refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
            return
        case .showOutline:
            toggleOutlineOverlay(on: textView)
            return
        case .collapseToSingleCursor:
            if activeOverlay != .none {
                closeActiveOverlay()
                return
            }
            collapseCursors(on: textView)
            if fromSidebar { focusEditor() }
            return
        case .cloneCaretBelow:
            applyColumnCaret(direction: .down, on: textView)
        case .cloneCaretAbove:
            applyColumnCaret(direction: .up, on: textView)
        case .selectNextOccurrence:
            applySelectNextOccurrence(on: textView)
        case .unselectOccurrence:
            applyUnselectOccurrence(on: textView)
        case .selectAllOccurrences:
            applySelectAllOccurrences(on: textView)
        case .expandSelection:
            expandASTSelection(on: textView)
        case .shrinkSelection:
            shrinkASTSelection(on: textView)
        case .jumpToEnclosingOpenBracket:
            jumpToEnclosingOpenBracket(on: textView, extendSelection: extendSelection)
        case .jumpToInnerBracket:
            jumpToInnerBracket(on: textView)
        case .jumpToMatchingBracket:
            jumpToMatchingBracket(on: textView, extendSelection: extendSelection)
        case .prevOutlineItem:
            jumpToOutlineItem(direction: .up, extendSelection: extendSelection, on: textView)
        case .nextOutlineItem:
            jumpToOutlineItem(direction: .down, extendSelection: extendSelection, on: textView)
        default:
            applyTextOrNavigationCommand(command, extendSelection: extendSelection, on: textView)
        }

        if fromSidebar {
            focusEditor()
        }
    }

    // MARK: - IDEA 风格剪贴板命令（固定 ⌘C / ⌘X，不进 33 条可定制命令）

    // 执行一次复制/剪切：写出系统剪贴板；剪切时同时改写文本，并登记能恢复多光标的撤销快照
    @discardableResult
    func performClipboardCommand(_ kind: ClipboardCommandKind) -> Bool {
        guard let textView else {
            return false
        }

        // 以 STTextView 当前内容为准，避开原生编辑通知与 SwiftUI 状态之间的异步同步延迟
        let source = textView.text ?? text
        let current = currentSelections(from: textView)

        switch kind {
        case .copy:
            ClipboardCommands.writeToPasteboard(TextEditingEngine.extractSelectedText(in: source, selections: current))
            lastActionTitle = clipboardStatusTitle(kind: kind, in: source, selections: current)

        case .cut:
            let outcome = TextEditingEngine.cutSelections(in: source, selections: current)
            ClipboardCommands.writeToPasteboard(outcome.clipboardText)

            // 空文档或折叠光标位于末行末尾时可能无实际改动，此时不污染撤销栈
            let unchanged = outcome.result.text == source && outcome.result.selections == current
            if !unchanged {
                applyClipboardEdit(
                    newText: outcome.result.text,
                    newSelections: outcome.result.selections,
                    previous: ClipboardSnapshot(text: source, selections: current),
                    on: textView
                )
            }
            lastActionTitle = clipboardStatusTitle(kind: kind, in: source, selections: current)
        }

        return true
    }

    // 状态栏提示：无选区时列出受影响的整行行号，有选区时只说明选区级行为
    private func clipboardStatusTitle(kind: ClipboardCommandKind, in text: String, selections: [SelectionRange]) -> String {
        guard selections.allSatisfy({ $0.isCollapsed }) else {
            return "\(kind.statusPrefix)选区"
        }

        let lines = TextEditingEngine.selectedLineNumbers(in: text, selections: selections)
        let lineText = lines.map { "L\($0 + 1)" }.joined(separator: ", ")
        return "\(kind.statusPrefix)整行 \(lineText)"
    }

    // 写入剪切结果：直接赋值 text 跳过原生 undo 登记，再由自建快照保证 ⌘Z 同时恢复文本与多光标
    private func applyClipboardEdit(
        newText: String,
        newSelections: [SelectionRange],
        previous: ClipboardSnapshot,
        on textView: STTextView
    ) {
        // 先结束可能仍在进行的连续输入撤销组，保证本次剪切单独成为一个可撤销步骤
        textView.breakUndoCoalescing()

        let written = writeTextWithoutUndo(newText, selections: newSelections, on: textView)
        registerSnapshotUndo(
            target: previous,
            inverse: ClipboardSnapshot(text: newText, selections: written),
            actionName: ClipboardCommandKind.cut.undoActionName
        )
    }

    // 直接替换全文（STTextView 的 text setter 内部禁用 undo 登记），随后写回多光标并刷新装饰
    private func writeTextWithoutUndo(
        _ newText: String,
        selections newSelections: [SelectionRange],
        on textView: STTextView
    ) -> [SelectionRange] {
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }

        textView.text = newText
        text = textView.text ?? newText
        reparseAndRefreshSyntax()

        let normalized = TextEditingEngine.normalizeSelections(newSelections, limit: (text as NSString).length)
        selections = normalized
        IdeaEditorView.applySelections(normalized, to: textView)
        refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
        return normalized
    }

    // 登记一对互逆快照：撤销回到 target，重做回到 inverse
    private func registerSnapshotUndo(target: ClipboardSnapshot, inverse: ClipboardSnapshot, actionName: String) {
        guard let undoManager = textView?.undoManager else {
            return
        }

        // STTextView 的 CoalescingUndoManager 关闭了按事件自动分组，必须自建一个组才能登记撤销
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { state in
            MainActor.assumeIsolated {
                state.restore(snapshot: target, inverse: inverse, actionName: actionName)
            }
        }
        undoManager.setActionName(actionName)
        undoManager.endUndoGrouping()
    }

    // 撤销/重做共用入口：先登记反向快照（进入 redo 栈），再恢复文本与多光标
    private func restore(snapshot: ClipboardSnapshot, inverse: ClipboardSnapshot, actionName: String) {
        guard let textView else {
            return
        }

        registerSnapshotUndo(target: inverse, inverse: snapshot, actionName: actionName)
        _ = writeTextWithoutUndo(snapshot.text, selections: snapshot.selections, on: textView)
    }

    // MARK: - 浮层关闭与 GotoLine / Outline 跳转控制

    func closeActiveOverlay() {
        activeOverlay = .none
        searchMatches = []
        activeSearchIndex = nil
        if let textView {
            focusEditor()
            refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
        }
    }

    // GotoLine 输入过程中实时定位到指定 行[:列]
    func previewGotoLine(line: Int, column: Int?) {
        guard let textView else { return }
        resetTransientStacks()
        let next = TextEditingEngine.gotoLine(in: text, line: line, column: column)
        applyProgrammaticSelection(next, on: textView)
    }

    // GotoLine 回车确认并关闭浮层
    func commitGotoLine(line: Int, column: Int?) {
        previewGotoLine(line: line, column: column)
        let targetLine = min(max(1, line), totalLineCount)
        lastActionTitle = "跳转到第 \(targetLine) 行"
        closeActiveOverlay()
    }

    // 从大纲弹窗选中条目跳转并关闭大纲
    func selectOutlineItem(_ item: OutlineItem) {
        guard let textView else { return }
        resetTransientStacks()
        applyProgrammaticSelection([.collapsed(item.offset)], on: textView)
        lastActionTitle = "跳转到 \(item.name) (L\(item.line))"
        closeActiveOverlay()
    }

    // MARK: - 搜索与替换控制

    func updateSearchQuery(_ query: String) {
        searchQuery = query
        refreshSearchMatchesOnly()
        jumpToFirstMatchIfNeeded()
    }

    func toggleCaseSensitive() {
        isCaseSensitive.toggle()
        refreshSearchMatchesOnly()
        jumpToFirstMatchIfNeeded()
    }

    func toggleWholeWord() {
        isWholeWord.toggle()
        refreshSearchMatchesOnly()
        jumpToFirstMatchIfNeeded()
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
        let afterCaret = SelectionRange.collapsed(targetRange.location + (replaceQuery as NSString).length)

        applyProgrammaticEdit(newText: mutable as String, newSelections: [afterCaret], on: textView)
        refreshSearchMatchesOnly()
        if !searchMatches.isEmpty {
            let nextIndex = min(index, searchMatches.count - 1)
            activeSearchIndex = nextIndex
            jumpToSearchMatch(at: nextIndex, on: textView)
        } else {
            activeSearchIndex = nil
        }
        lastActionTitle = "替换当前项"
    }

    func replaceAllMatches() {
        guard let textView, !searchQuery.isEmpty, !searchMatches.isEmpty else {
            return
        }

        let mutable = NSMutableString(string: text)
        for range in searchMatches.reversed() {
            mutable.replaceCharacters(in: range, with: replaceQuery)
        }
        applyProgrammaticEdit(newText: mutable as String, newSelections: [.collapsed(0)], on: textView)
        refreshSearchMatchesOnly()
        activeSearchIndex = nil
        lastActionTitle = "全部替换"
    }

    func closeSearchBar() {
        closeActiveOverlay()
    }

    // MARK: - 内部命令执行实现

    private func resetTransientStacks(keeping keep: TransientStackKind = .none) {
        if keep != .column { columnCaretAnchor = nil }
        if keep != .selection { selectionHistory.removeAll() }
        if keep != .bracket { bracketHistory.removeAll() }
        if keep != .occurrence { occurrenceHistory.removeAll() }
    }

    private func openSearchBar(replaceMode: Bool, from textView: STTextView) {
        activeOverlay = replaceMode ? .replace : .find

        // 若当前有非空单行选区，自动带入搜索框
        let current = currentSelections(from: textView)
        if let first = current.first, !first.isCollapsed {
            let nsText = text as NSString
            let clamped = TextEditingEngine.clamp(first.orderedNSRange, limit: nsText.length)
            let selected = nsText.substring(with: clamped)
            if !selected.contains("\n") {
                searchQuery = selected
            }
        }
        refreshSearchMatchesOnly()
        activeSearchIndex = searchMatches.isEmpty ? nil : 0
        refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
    }

    private func toggleOutlineOverlay(on textView: STTextView) {
        if activeOverlay == .outline {
            closeActiveOverlay()
        } else {
            searchMatches = []
            activeSearchIndex = nil
            activeOverlay = .outline
            refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
        }
    }

    private func applyColumnCaret(direction: CaretExtendDirection, on textView: STTextView) {
        resetTransientStacks(keeping: .column)
        let current = currentSelections(from: textView)
        let updated = TextEditingEngine.updateColumnCarets(
            direction: direction,
            in: text,
            currentSelections: current,
            anchorState: columnCaretAnchor
        )
        columnCaretAnchor = updated.nextAnchor
        applyProgrammaticSelection(updated.selections, on: textView)
    }

    private func applySelectNextOccurrence(on textView: STTextView) {
        resetTransientStacks(keeping: .occurrence)
        let current = currentSelections(from: textView)
        let next = TextEditingEngine.selectNextOccurrence(in: text, selections: current)
        guard next != current else {
            return
        }
        occurrenceHistory.append(current)
        applyProgrammaticSelection(next, on: textView)
    }

    private func applyUnselectOccurrence(on textView: STTextView) {
        resetTransientStacks(keeping: .occurrence)
        let current = currentSelections(from: textView)
        if let prev = occurrenceHistory.popLast() {
            applyProgrammaticSelection(prev, on: textView)
        } else if current.count > 1 {
            applyProgrammaticSelection(Array(current.dropLast()), on: textView)
        } else if let primary = current.first, !primary.isCollapsed {
            applyProgrammaticSelection([.collapsed(primary.active)], on: textView)
        }
    }

    private func applySelectAllOccurrences(on textView: STTextView) {
        resetTransientStacks()
        let current = currentSelections(from: textView)
        let next = TextEditingEngine.selectAllOccurrences(in: text, selections: current)
        applyProgrammaticSelection(next, on: textView)
    }

    private func collapseCursors(on textView: STTextView) {
        resetTransientStacks()
        let current = currentSelections(from: textView)
        if let primary = current.first {
            applyProgrammaticSelection([.collapsed(primary.active)], on: textView)
        }
    }

    private func expandASTSelection(on textView: STTextView) {
        resetTransientStacks(keeping: .selection)
        let primary = currentSelections(from: textView).first ?? .collapsed(0)
        let expanded = analyzer.expandedRange(from: primary, in: text)
        if expanded != primary {
            selectionHistory.append(primary)
            applyProgrammaticSelection([expanded], on: textView)
        }
    }

    private func shrinkASTSelection(on textView: STTextView) {
        resetTransientStacks(keeping: .selection)
        guard let previous = selectionHistory.popLast() else {
            return
        }
        applyProgrammaticSelection([previous], on: textView)
    }

    private func jumpToEnclosingOpenBracket(on textView: STTextView, extendSelection: Bool) {
        resetTransientStacks(keeping: .bracket)
        let primary = currentSelections(from: textView).first ?? .collapsed(0)
        guard let openLoc = analyzer.enclosingOpenBracketLocation(from: primary.active, in: text),
              openLoc != primary.active
        else {
            return
        }
        bracketHistory.append(primary)
        let next = extendSelection
            ? SelectionRange(anchor: primary.anchor, active: openLoc)
            : .collapsed(openLoc)
        applyProgrammaticSelection([next], on: textView)
    }

    private func jumpToInnerBracket(on textView: STTextView) {
        resetTransientStacks(keeping: .bracket)
        guard let previous = bracketHistory.popLast() else {
            return
        }
        applyProgrammaticSelection([previous], on: textView)
    }

    private func jumpToMatchingBracket(on textView: STTextView, extendSelection: Bool) {
        resetTransientStacks()
        let primary = currentSelections(from: textView).first ?? .collapsed(0)
        guard let info = analyzer.matchingBracket(around: primary.active, in: text) else {
            return
        }
        let next = extendSelection
            ? SelectionRange(anchor: primary.anchor, active: info.targetLocation)
            : .collapsed(info.targetLocation)
        applyProgrammaticSelection([next], on: textView)
    }

    private func jumpToOutlineItem(
        direction: CaretExtendDirection,
        extendSelection: Bool,
        on textView: STTextView
    ) {
        resetTransientStacks()
        let primary = currentSelections(from: textView).first ?? .collapsed(0)
        let target: OutlineItem? = switch direction {
        case .up:
            outlineItems.last { $0.offset < primary.active }
        case .down:
            outlineItems.first { $0.offset > primary.active }
        }
        guard let target else {
            return
        }
        let next = extendSelection
            ? SelectionRange(anchor: primary.anchor, active: target.offset)
            : .collapsed(target.offset)
        applyProgrammaticSelection([next], on: textView)
        lastActionTitle = "\(direction == .up ? "上一个" : "下一个")大纲: \(target.name)"
    }

    private func applyTextOrNavigationCommand(
        _ command: EditorCommand,
        extendSelection: Bool,
        on textView: STTextView
    ) {
        resetTransientStacks()
        let current = currentSelections(from: textView)

        switch command {
        case .moveToLineStart:
            applyProgrammaticSelection(
                TextEditingEngine.moveToLineStart(in: text, selections: current, extendSelection: extendSelection),
                on: textView
            )
        case .moveToLineEnd:
            applyProgrammaticSelection(
                TextEditingEngine.moveToLineEnd(in: text, selections: current, extendSelection: extendSelection),
                on: textView
            )
        case .moveToFileStart:
            applyProgrammaticSelection(
                TextEditingEngine.moveToFileStart(in: text, selections: current, extendSelection: extendSelection),
                on: textView
            )
        case .moveToFileEnd:
            applyProgrammaticSelection(
                TextEditingEngine.moveToFileEnd(in: text, selections: current, extendSelection: extendSelection),
                on: textView
            )
        case .moveWordLeft:
            applyProgrammaticSelection(
                TextEditingEngine.moveWordLeft(in: text, selections: current, extendSelection: extendSelection),
                on: textView
            )
        case .moveWordRight:
            applyProgrammaticSelection(
                TextEditingEngine.moveWordRight(in: text, selections: current, extendSelection: extendSelection),
                on: textView
            )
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
        case .toggleLineComment:
            let res = TextEditingEngine.toggleLineComments(in: text, selections: current, commentPrefix: analyzer.commentPrefix)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
        case .formatCode:
            let res = CodeFormatter.format(mode: languageMode, text: text, selections: current)
            applyProgrammaticEdit(newText: res.text, newSelections: res.selections, on: textView)
            lastActionTitle = res.formatterTitle
        default:
            break
        }
    }

    // MARK: - 选区与 STTextView 双向同步与视觉装饰

    // 读取与当前 STTextView 一致的带方向选区列表
    private func currentSelections(from textView: STTextView) -> [SelectionRange] {
        let viewRanges = IdeaEditorView.readRanges(from: textView)
        let length = (text as NSString).length
        let normCurrent = TextEditingEngine.normalizeSelections(selections, limit: length)

        if viewRanges.count == normCurrent.count,
           zip(viewRanges, normCurrent).allSatisfy({ NSEqualRanges($0.0, $0.1.orderedNSRange) })
        {
            return normCurrent
        }
        return TextEditingEngine.normalizeSelections(viewRanges.map(SelectionRange.forward), limit: length)
    }

    // 通过 STTextView.replaceCharacters 写回改动，保留原生 Undo 能力
    private func applyProgrammaticEdit(newText: String, newSelections: [SelectionRange], on textView: STTextView) {
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }

        let oldLength = ((textView.text ?? "") as NSString).length
        textView.replaceCharacters(in: NSRange(location: 0, length: oldLength), with: newText)
        text = textView.text ?? newText
        reparseAndRefreshSyntax()

        let normalized = TextEditingEngine.normalizeSelections(newSelections, limit: (text as NSString).length)
        selections = normalized
        IdeaEditorView.applySelections(normalized, to: textView)
        refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
    }

    private func applyProgrammaticSelection(_ newSelections: [SelectionRange], on textView: STTextView) {
        isProgrammaticUpdate = true
        defer { isProgrammaticUpdate = false }

        let normalized = TextEditingEngine.normalizeSelections(newSelections, limit: (text as NSString).length)
        selections = normalized
        IdeaEditorView.applySelections(normalized, to: textView)
        refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
    }

    private func jumpToFirstMatchIfNeeded() {
        if !searchMatches.isEmpty {
            activeSearchIndex = 0
            if let textView {
                jumpToSearchMatch(at: 0, on: textView)
            }
        } else {
            activeSearchIndex = nil
            if let textView {
                refreshSelectionAndDecorations(in: textView, syncSelectionsFromView: false)
            }
        }
    }

    private func jumpToSearchMatch(at index: Int, on textView: STTextView) {
        guard searchMatches.indices.contains(index) else {
            return
        }
        applyProgrammaticSelection([.forward(searchMatches[index])], on: textView)
    }

    private func refreshSearchMatchesOnly() {
        guard isSearchBarVisible, !searchQuery.isEmpty else {
            searchMatches = []
            return
        }
        searchMatches = TextEditingEngine.searchRanges(
            query: searchQuery,
            in: text,
            caseSensitive: isCaseSensitive,
            wholeWord: isWholeWord
        )
    }

    private func reparseAndRefreshSyntax() {
        analyzer.parse(text)
        cachedSyntaxSpans = analyzer.highlightSpans(in: text)
        outlineItems = analyzer.outlineItems(in: text)
    }

    // 统一刷新状态栏指标、括号高亮、匹配词全篇高亮与语法着色
    private func refreshSelectionAndDecorations(in textView: STTextView, syncSelectionsFromView: Bool) {
        if syncSelectionsFromView {
            let viewRanges = IdeaEditorView.readRanges(from: textView)
            selections = TextEditingEngine.normalizeSelections(
                viewRanges.map(SelectionRange.forward),
                limit: (text as NSString).length
            )
        }

        let primary = selections.first ?? .collapsed(0)
        let lc = TextEditingEngine.lineAndColumn(at: primary.active, in: text)

        lineNumber = lc.line + 1
        columnNumber = lc.column + 1
        cursorCount = selections.count
        astNodeType = analyzer.currentNodeType(at: primary)

        let occurrences = TextEditingEngine.occurrenceRanges(for: primary, in: text)
        var bracketRanges: [NSRange] = []
        if let bracketInfo = analyzer.matchingBracket(around: primary.active, in: text) {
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
