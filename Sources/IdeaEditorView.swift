// IdeaEditorView.swift
// 将 STTextView 桥接到 SwiftUI，并负责多光标读写与 Tree-sitter/括号/匹配词的视觉渲染着色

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

    // 读取当前 STTextView 的全部多光标选区为 [NSRange]
    static func readSelections(from textView: STTextView) -> [NSRange] {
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

    // 把多光标 [NSRange] 写回 STTextView 的 textLayoutManager.textSelections
    static func applySelections(_ ranges: [NSRange], to textView: STTextView) {
        let manager = textView.textContentManager
        let docStart = manager.documentRange.location
        let textLength = ((textView.text ?? "") as NSString).length

        let textSelections: [NSTextSelection] = ranges.compactMap { rawRange in
            let clamped = TextEditingEngine.clamp(rawRange, limit: textLength)
            guard let start = manager.location(docStart, offsetBy: clamped.location),
                  let end = manager.location(start, offsetBy: clamped.length),
                  let textRange = NSTextRange(location: start, end: end)
            else {
                return nil
            }
            return NSTextSelection(range: textRange, affinity: .downstream, granularity: .character)
        }

        guard !textSelections.isEmpty else {
            return
        }

        textView.textLayoutManager.textSelections = textSelections
        textView.needsLayout = true
        textView.needsDisplay = true

        // 确保主光标滚入可视区域
        if let first = ranges.first {
            textView.scrollRangeToVisible(first)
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
        // 先清空旧的渲染层属性，不影响文本数据与撤销栈
        textView.removeRenderingAttribute(.foregroundColor, range: fullRange)
        textView.removeRenderingAttribute(.backgroundColor, range: fullRange)

        // 1. 语法高亮前景色
        for span in syntaxSpans {
            if span.range.location + span.range.length <= fullLength {
                textView.addRenderingAttributes([.foregroundColor: span.color], range: span.range)
            }
        }

        // 2. 选中文本全篇匹配浅底色
        let occurrenceColor = NSColor.systemYellow.withAlphaComponent(0.22)
        for range in occurrenceRanges {
            if range.location + range.length <= fullLength {
                textView.addRenderingAttributes([.backgroundColor: occurrenceColor], range: range)
            }
        }

        // 3. 搜索面板所有匹配与当前焦点高亮
        let searchColor = NSColor.systemOrange.withAlphaComponent(0.26)
        let activeSearchColor = NSColor.systemOrange.withAlphaComponent(0.55)
        for (index, range) in searchRanges.enumerated() {
            if range.location + range.length <= fullLength {
                let color = (index == activeSearchIndex) ? activeSearchColor : searchColor
                textView.addRenderingAttributes([.backgroundColor: color], range: range)
            }
        }

        // 4. 光标处配对括号高亮
        let bracketColor = NSColor.systemTeal.withAlphaComponent(0.32)
        for range in bracketHighlightRanges {
            if range.location + range.length <= fullLength {
                textView.addRenderingAttributes([.backgroundColor: bracketColor], range: range)
            }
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

            Task { @MainActor in
                editorState.handleNativeTextDidChange(in: textView)
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? STTextView else {
                return
            }

            Task { @MainActor in
                editorState.handleNativeSelectionDidChange(in: textView)
            }
        }
    }
}
