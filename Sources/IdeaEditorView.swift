// IdeaEditorView.swift
// 将 STTextView 桥接到 SwiftUI，支持多光标读写与语法着色/括号/全篇匹配/搜索高亮视觉渲染

import AppKit
import STTextView
import SwiftUI

struct IdeaEditorView: NSViewRepresentable {
    @ObservedObject var editorState: EditorState

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = STTextView.scrollableTextView()
        let textView = scrollView.documentView as! STTextView

        // 配置等宽字体与原生编辑器基础特性
        textView.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.isEditable = true
        textView.isSelectable = true
        textView.showsLineNumbers = true
        textView.highlightSelectedLine = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false

        // 注入初始源码与代理
        textView.text = editorState.text
        textView.textDelegate = context.coordinator

        // 首次解析并绘制语法高亮与括号/匹配词装饰
        Task { @MainActor in
            editorState.attach(textView: textView)
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        // 状态更新由 EditorState 直接驱动，避免无谓整篇覆盖导致光标与滚动位置跳动
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(editorState: editorState)
    }

    // 读取当前 STTextView 的全部多光标选区为有序 [NSRange]
    static func readRanges(from textView: STTextView) -> [NSRange] {
        let manager = textView.textContentManager
        let docStart = manager.documentRange.location
        let textLength = ((textView.text ?? "") as NSString).length

        let ranges = textView.textLayoutManager.textSelections
            .flatMap(\.textRanges)
            .map { textRange -> NSRange in
                let loc = manager.offset(from: docStart, to: textRange.location)
                let len = manager.offset(from: textRange.location, to: textRange.endLocation)
                return TextEditingEngine.clamp(NSRange(location: loc, length: len), limit: textLength)
            }
            .sorted { $0.location < $1.location }

        return ranges.isEmpty ? [NSRange(location: 0, length: 0)] : ranges
    }

    // 把带方向多光标 [SelectionRange] 写回 STTextView 的 textLayoutManager.textSelections
    static func applySelections(_ selections: [SelectionRange], to textView: STTextView) {
        let manager = textView.textContentManager
        let docStart = manager.documentRange.location
        let textLength = ((textView.text ?? "") as NSString).length

        let textSelections: [NSTextSelection] = selections.compactMap { sel in
            let clamped = TextEditingEngine.clamp(sel.orderedNSRange, limit: textLength)
            guard let start = manager.location(docStart, offsetBy: clamped.location),
                  let end = manager.location(start, offsetBy: clamped.length),
                  let textRange = NSTextRange(location: start, end: end)
            else {
                return nil
            }
            let affinity: NSTextSelection.Affinity = sel.active < sel.anchor ? .upstream : .downstream
            return NSTextSelection(range: textRange, affinity: affinity, granularity: .character)
        }

        guard !textSelections.isEmpty else {
            return
        }

        textView.textLayoutManager.textSelections = textSelections
        textView.needsLayout = true
        textView.needsDisplay = true

        // 确保主光标（活动端）滚入可视区域
        if let first = selections.first {
            let activeOffset = TextEditingEngine.clampOffset(first.active, limit: textLength)
            textView.scrollRangeToVisible(NSRange(location: activeOffset, length: 0))
        }
    }

    // 用 STTextView 的非破坏性 RenderingAttributes 统一刷新语法颜色与辅助底色
    static func applyDecorations(
        to textView: STTextView,
        syntaxSpans: [HighlightSpan],
        bracketHighlightRanges: [NSRange],
        occurrenceRanges: [NSRange],
        searchRanges: [NSRange],
        activeSearchIndex: Int?
    ) {
        let fullLength = ((textView.text ?? "") as NSString).length
        guard fullLength > 0 else {
            return
        }

        let fullRange = NSRange(location: 0, length: fullLength)
        textView.removeRenderingAttribute(.foregroundColor, range: fullRange)
        textView.removeRenderingAttribute(.backgroundColor, range: fullRange)

        // 1. Tree-sitter 语法高亮前景色
        for span in syntaxSpans where span.range.upperBound <= fullLength {
            textView.addRenderingAttributes([.foregroundColor: span.category.nsColor], range: span.range)
        }

        // 2. 选中文本/所在单词全篇匹配浅黄底色
        let occurrenceColor = NSColor.systemYellow.withAlphaComponent(0.22)
        for range in occurrenceRanges where range.upperBound <= fullLength {
            textView.addRenderingAttributes([.backgroundColor: occurrenceColor], range: range)
        }

        // 3. 搜索面板所有匹配与当前焦点高亮
        let searchColor = NSColor.systemOrange.withAlphaComponent(0.26)
        let activeSearchColor = NSColor.systemOrange.withAlphaComponent(0.55)
        for (index, range) in searchRanges.enumerated() where range.upperBound <= fullLength {
            let color = (index == activeSearchIndex) ? activeSearchColor : searchColor
            textView.addRenderingAttributes([.backgroundColor: color], range: range)
        }

        // 4. 光标处配对括号高亮
        let bracketColor = NSColor.systemTeal.withAlphaComponent(0.32)
        for range in bracketHighlightRanges where range.upperBound <= fullLength {
            textView.addRenderingAttributes([.backgroundColor: bracketColor], range: range)
        }
    }

    // 监听 STTextView 文本和选区变化，驱动实时 AST 重析、状态栏与装饰刷新
    final class Coordinator: NSObject, STTextViewDelegate {
        private let editorState: EditorState

        init(editorState: EditorState) {
            self.editorState = editorState
        }

        func textViewDidChangeText(_ notification: Notification) {
            guard let textView = notification.object as? STTextView else {
                return
            }

            // 在主线程时同步调度，确保 isProgrammaticUpdate 作用域能准确屏蔽程序化修改回调
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    editorState.handleNativeTextDidChange(in: textView)
                }
            } else {
                Task { @MainActor in
                    editorState.handleNativeTextDidChange(in: textView)
                }
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? STTextView else {
                return
            }

            // 同步校验程序化更新标记，防止列光标锚点在连续 Cmd/Ctrl 操作间被异步 Task 误清零
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    editorState.handleNativeSelectionDidChange(in: textView)
                }
            } else {
                Task { @MainActor in
                    editorState.handleNativeSelectionDidChange(in: textView)
                }
            }
        }

        // 提供自绘多光标指示器，规避 macOS 系统 NSTextInsertionIndicator 仅显示至多 2 个光标的限制
        func textViewInsertionPointView(_ textView: STTextView, frame: CGRect) -> (any STInsertionPointIndicatorProtocol)? {
            MultiCursorInsertionIndicator(frame: frame)
        }
    }
}

// 轻量自绘光标竖线视图：不依赖系统 NSTextInsertionIndicator 单/双光标上限，支持任意数量多光标同步闪烁
private final class MultiCursorInsertionIndicator: NSView, STInsertionPointIndicatorProtocol {
    private var blinkTimer: Timer?

    var insertionPointColor: NSColor = .controlAccentColor {
        didSet {
            layer?.backgroundColor = insertionPointColor.cgColor
        }
    }

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = insertionPointColor.cgColor
        layer?.cornerRadius = 1
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        blinkTimer?.invalidate()
    }

    override var isFlipped: Bool {
        true
    }

    func blinkStart() {
        isHidden = false
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.53, repeats: true) { [weak self] _ in
            self?.isHidden.toggle()
        }
    }

    func blinkStop() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        isHidden = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { [weak self] in
            guard let self else { return }
            self.layer?.backgroundColor = self.insertionPointColor.cgColor
        }
    }
}
