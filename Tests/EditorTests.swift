// EditorTests.swift
// 单元测试：验证 33 条快捷键无冲突、能力裁剪、文本与多光标变换、Tree-sitter 多语言解析/大纲及格式化

import AppKit
import Carbon.HIToolbox
import STTextView
import XCTest
@testable import SwiftUIIdeaStyleEditorDemo

@MainActor
final class EditorTests: XCTestCase {
    private func makeIsolatedKeymapStore() -> KeymapStore {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("keymap-test-\(UUID().uuidString).json")
        return KeymapStore(configFileURL: tempURL)
    }

    // MARK: - 33 条快捷键规范与能力裁剪校验

    func testAll33CommandsHaveZeroDefaultConflicts() {
        XCTAssertEqual(EditorCommand.allCases.count, 33)

        let store = makeIsolatedKeymapStore()
        store.resetToDefaults()
        let all = Set(EditorCommand.allCases)

        for command in EditorCommand.allCases {
            XCTAssertNotNil(store.binding(for: command), "命令 \(command.rawValue) 缺少默认快捷键")
            XCTAssertEqual(
                store.conflictingCommands(for: command, activeCommands: all),
                [],
                "命令 \(command.rawValue) 存在默认键位冲突"
            )
        }
    }

    func testKeymapPersistsToRepoStyleJsonFile() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("keymap-persist-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = KeymapStore(configFileURL: tempURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempURL.path))
        XCTAssertTrue(KeymapStore.defaultConfigFileURL.path.hasSuffix("/swiftui-idea-style-editor-demo/keymap.json"))

        let custom = KeyBinding(keyCode: UInt16(kVK_ANSI_K), keyLabel: "K", modifiers: [.command, .option])
        store.setBinding(custom, for: .deleteLine)
        store.setSelectionModifier(.option)

        let reloaded = KeymapStore(configFileURL: tempURL)
        XCTAssertEqual(reloaded.binding(for: .deleteLine), custom)
        XCTAssertEqual(reloaded.selectionModifier, .option)
    }

    func testExactMatchAndSelectionModifierExtension() throws {
        let store = makeIsolatedKeymapStore()
        store.resetToDefaults()
        let all = Set(EditorCommand.allCases)

        // ⇧⌘[ 必须精确命中内收左括号，不被拆成 ⌘[ + Shift
        let innerBracketEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift, .command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "[",
            charactersIgnoringModifiers: "[",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_LeftBracket)
        ))
        let matchedInner = store.matchCommand(event: innerBracketEvent, activeCommands: all)
        XCTAssertEqual(matchedInner?.command, .jumpToInnerBracket)
        XCTAssertEqual(matchedInner?.extendSelection, false)

        // ⇧⌘] 应剥离 Shift 命中 jumpToMatchingBracket 并标记 extendSelection = true
        let selectToMatchEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift, .command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "]",
            charactersIgnoringModifiers: "]",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_RightBracket)
        ))
        let matchedBracket = store.matchCommand(event: selectToMatchEvent, activeCommands: all)
        XCTAssertEqual(matchedBracket?.command, .jumpToMatchingBracket)
        XCTAssertEqual(matchedBracket?.extendSelection, true)
    }

    func testCapabilityFilteringInPlainTextMode() throws {
        let registry = EditorPluginRegistry()
        let plainCommands = registry.activeCommands(for: "text")

        XCTAssertFalse(plainCommands.contains(.toggleLineComment))
        XCTAssertFalse(plainCommands.contains(.formatCode))
        XCTAssertFalse(plainCommands.contains(.showOutline))
        XCTAssertFalse(plainCommands.contains(.prevOutlineItem))
        XCTAssertFalse(plainCommands.contains(.nextOutlineItem))
        XCTAssertTrue(plainCommands.contains(.expandSelection))
        XCTAssertTrue(plainCommands.contains(.gotoLine))

        let store = makeIsolatedKeymapStore()
        store.resetToDefaults()
        let commentEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "/",
            charactersIgnoringModifiers: "/",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_Slash)
        ))
        XCTAssertNil(store.matchCommand(event: commentEvent, activeCommands: plainCommands))
    }

    // MARK: - 文本变换与多光标核心算法校验

    func testSmartHomeAndExtendSelection() {
        let text = "    let value = 1"
        let atMid = [SelectionRange.collapsed(8)]
        let firstHome = TextEditingEngine.moveToLineStart(in: text, selections: atMid, extendSelection: false)
        XCTAssertEqual(firstHome, [.collapsed(4)])

        let secondHome = TextEditingEngine.moveToLineStart(in: text, selections: firstHome, extendSelection: false)
        XCTAssertEqual(secondHome, [.collapsed(0)])

        let extended = TextEditingEngine.moveToLineStart(in: text, selections: atMid, extendSelection: true)
        XCTAssertEqual(extended, [SelectionRange(anchor: 8, active: 4)])
    }

    func testReversibleColumnCarets() {
        let text = "line1\nline2\nline3\nline4"
        let down1 = TextEditingEngine.updateColumnCarets(
            direction: .down,
            in: text,
            currentSelections: [.collapsed(2)],
            anchorState: nil
        )
        XCTAssertEqual(down1.selections.count, 2)

        let down2 = TextEditingEngine.updateColumnCarets(
            direction: .down,
            in: text,
            currentSelections: down1.selections,
            anchorState: down1.nextAnchor
        )
        XCTAssertEqual(down2.selections.count, 3)

        // 反向按上键应从 3 行缩回 2 行，而不是向上扩出第 0 行
        let backUp = TextEditingEngine.updateColumnCarets(
            direction: .up,
            in: text,
            currentSelections: down2.selections,
            anchorState: down2.nextAnchor
        )
        XCTAssertEqual(backUp.selections, down1.selections)
    }

    func testSelectNextAndAllOccurrences() {
        let text = "let title = user.title\nreturn title"
        let step1 = TextEditingEngine.selectNextOccurrence(in: text, selections: [.collapsed(5)])
        XCTAssertEqual(step1, [SelectionRange(anchor: 4, active: 9)])

        let step2 = TextEditingEngine.selectNextOccurrence(in: text, selections: step1)
        XCTAssertEqual(step2.count, 2)

        let all = TextEditingEngine.selectAllOccurrences(in: text, selections: [.collapsed(5)])
        XCTAssertEqual(all.count, 3)
    }

    func testToggleLineCommentsAndGotoLineAndSearchOptions() {
        let code = "  const x = 1\n  const y = 2"
        let commented = TextEditingEngine.toggleLineComments(
            in: code,
            selections: [SelectionRange(anchor: 0, active: (code as NSString).length)],
            commentPrefix: "//"
        )
        XCTAssertEqual(commented.text, "  // const x = 1\n  // const y = 2")

        let uncommented = TextEditingEngine.toggleLineComments(
            in: commented.text,
            selections: commented.selections,
            commentPrefix: "//"
        )
        XCTAssertEqual(uncommented.text, code)

        // gotoLine 未指定列号时跳到第 2 行首个非空白字符（offset 16）
        XCTAssertEqual(TextEditingEngine.gotoLine(in: code, line: 2, column: nil), [.collapsed(16)])
        XCTAssertEqual(TextEditingEngine.gotoLine(in: code, line: 2, column: 1), [.collapsed(14)])

        // Case & WholeWord 搜索校验
        let sample = "Task taskItem Task"
        XCTAssertEqual(TextEditingEngine.searchRanges(query: "task", in: sample, caseSensitive: false, wholeWord: false).count, 3)
        XCTAssertEqual(TextEditingEngine.searchRanges(query: "Task", in: sample, caseSensitive: true, wholeWord: true).count, 2)
    }

    // MARK: - 多语言 Tree-sitter 解析、大纲、括号与 SwiftFormat 校验

    func testMultiLanguageTreeSitterOutlinesHighlightsAndBracketIsolation() {
        let swiftAnalyzer = TreeSitterAnalyzer(language: .swift)
        swiftAnalyzer.parse(CodeSample.swiftSample)
        XCTAssertFalse(swiftAnalyzer.highlightSpans(in: CodeSample.swiftSample).isEmpty)
        let swiftOutline = swiftAnalyzer.outlineItems(in: CodeSample.swiftSample)
        XCTAssertTrue(swiftOutline.contains { $0.name == "TaskItem" && $0.kind == .struct })
        XCTAssertTrue(swiftOutline.contains { $0.name == "RenderableItem" && $0.kind == .protocol })

        // 字符串中的 "[测试]" 不应干扰外部括号跳转
        let tsCode = "function demo() {\n  const s = \"[fake(\"\n  return s\n}"
        let tsAnalyzer = TreeSitterAnalyzer(language: .typescript)
        tsAnalyzer.parse(tsCode)
        XCTAssertFalse(tsAnalyzer.highlightSpans(in: tsCode).isEmpty)
        let returnOffset = (tsCode as NSString).range(of: "return").location
        let enclosing = tsAnalyzer.enclosingOpenBracketLocation(from: returnOffset, in: tsCode)
        let openBraceOffset = (tsCode as NSString).range(of: "{").location
        XCTAssertEqual(enclosing, openBraceOffset)

        let pyAnalyzer = TreeSitterAnalyzer(language: .python)
        pyAnalyzer.parse(CodeSample.pythonSample)
        XCTAssertFalse(pyAnalyzer.highlightSpans(in: CodeSample.pythonSample).isEmpty)
        XCTAssertTrue(pyAnalyzer.outlineItems(in: CodeSample.pythonSample).contains { $0.name == "TaskFormatter" })

        let goAnalyzer = TreeSitterAnalyzer(language: .go)
        goAnalyzer.parse(CodeSample.goSample)
        XCTAssertFalse(goAnalyzer.highlightSpans(in: CodeSample.goSample).isEmpty)
        XCTAssertTrue(goAnalyzer.outlineItems(in: CodeSample.goSample).contains { $0.name == "FormatItem" })

        let mdAnalyzer = TreeSitterAnalyzer(language: .markdown)
        mdAnalyzer.parse(CodeSample.markdownSample)
        XCTAssertFalse(mdAnalyzer.highlightSpans(in: CodeSample.markdownSample).isEmpty)
        let mdOutline = mdAnalyzer.outlineItems(in: CodeSample.markdownSample)
        XCTAssertFalse(mdOutline.isEmpty)
        // Markdown 围栏代码块里的 "# 启动本地构建脚本" 不应被当作大纲标题
        XCTAssertFalse(mdOutline.contains { $0.name.contains("启动本地构建脚本") })
    }

    func testSwiftFormatExecution() {
        let messy = "struct  Demo{\nlet   x:Int\n}"
        let formatted = CodeFormatter.format(mode: "swift", text: messy, selections: [.collapsed(0)])
        XCTAssertEqual(formatted.formatterTitle, "SwiftFormat")
        XCTAssertTrue(formatted.text.contains("struct Demo {"))
    }

    func testLineEditingOperationsAndPlainTextExpansion() {
        // 拆行但光标留在原处
        let split = TextEditingEngine.splitLines(in: "  let ab = 1", selections: [.collapsed(7)])
        XCTAssertEqual(split.text, "  let a\n  b = 1")
        XCTAssertEqual(split.selections, [.collapsed(7)])

        // 合并两行折叠前导空白
        let joined = TextEditingEngine.joinLines(in: split.text, selections: [.collapsed(0)])
        XCTAssertEqual(joined.text, "  let a b = 1")

        // 向下复制行与删除行
        let dup = TextEditingEngine.duplicateLines(in: "alpha\nbeta", selections: [.collapsed(2)])
        XCTAssertEqual(dup.text, "alpha\nalpha\nbeta")
        XCTAssertEqual(dup.selections, [.collapsed(8)])

        let del = TextEditingEngine.deleteLines(in: dup.text, selections: dup.selections)
        XCTAssertEqual(del.text, "alpha\nbeta")

        // 上下移动行与上下插入新行
        let movedDown = TextEditingEngine.moveLines(direction: .down, in: "first\nsecond", selections: [.collapsed(2)])
        XCTAssertEqual(movedDown.text, "second\nfirst")

        let below = TextEditingEngine.insertLineBelow(in: "  hi", selections: [.collapsed(3)])
        XCTAssertEqual(below.text, "  hi\n  ")
        XCTAssertEqual(below.selections, [.collapsed(7)])

        let above = TextEditingEngine.insertLineAbove(in: "  hi", selections: [.collapsed(3)])
        XCTAssertEqual(above.text, "  \n  hi")
        XCTAssertEqual(above.selections, [.collapsed(2)])

        // 纯文本逐层扩选：词 -> 整行 -> 自然段落 -> 全文
        let plainText = "hello world\nsecond line\n\nnext para"
        let plainAnalyzer = PlainTextAnalyzer()
        plainAnalyzer.parse(plainText)
        let e1 = plainAnalyzer.expandedRange(from: .collapsed(2), in: plainText)
        XCTAssertEqual(e1, SelectionRange(anchor: 0, active: 5))
        let e2 = plainAnalyzer.expandedRange(from: e1, in: plainText)
        XCTAssertEqual(e2, SelectionRange(anchor: 0, active: 11))
        let e3 = plainAnalyzer.expandedRange(from: e2, in: plainText)
        XCTAssertEqual(e3, SelectionRange(anchor: 0, active: 23))
        let e4 = plainAnalyzer.expandedRange(from: e3, in: plainText)
        XCTAssertEqual(e4, SelectionRange(anchor: 0, active: (plainText as NSString).length))
    }

    func testExpandSelectionAfterOpenBraceSelectsInnerBlockInsteadOfBrokenLine() {
        let code = "class Foo {\n  a: number\n}"
        let analyzer = TreeSitterAnalyzer(language: .typescript)
        analyzer.parse(code)

        // 光标位于 '{' 之后（offset = 11）
        let nsCode = code as NSString
        let openBraceLoc = nsCode.range(of: "{").location
        let afterBrace = SelectionRange.collapsed(openBraceLoc + 1)

        let step1 = analyzer.expandedRange(from: afterBrace, in: code)
        XCTAssertEqual(nsCode.substring(with: step1.orderedNSRange), "\n  a: number\n")

        let step2 = analyzer.expandedRange(from: step1, in: code)
        XCTAssertEqual(nsCode.substring(with: step2.orderedNSRange), "{\n  a: number\n}")

        let step3 = analyzer.expandedRange(from: step2, in: code)
        XCTAssertEqual(nsCode.substring(with: step3.orderedNSRange), code)
    }

    // MARK: - IDEA 风格无选区整行复制/剪切

    func testClipboardCopyWithoutSelectionCopiesWholeLines() {
        let code = ["const a = 1", "const b = 2", "const c = 3"].joined(separator: "\n")

        // 单光标：复制所在整行并补末尾换行
        XCTAssertEqual(TextEditingEngine.extractSelectedText(in: code, selections: [.collapsed(15)]), "const b = 2\n")

        // 光标落在行尾与文件末尾时仍算当前行
        XCTAssertEqual(TextEditingEngine.extractSelectedText(in: code, selections: [.collapsed(26)]), "const c = 3\n")
        XCTAssertEqual(
            TextEditingEngine.extractSelectedText(in: code, selections: [.collapsed((code as NSString).length)]),
            "const c = 3\n"
        )

        // 多光标落在同一行只算一次
        XCTAssertEqual(
            TextEditingEngine.extractSelectedText(in: code, selections: [.collapsed(2), .collapsed(5)]),
            "const a = 1\n"
        )

        // 多光标跨行按行号升序拼接，与光标传入顺序无关
        XCTAssertEqual(
            TextEditingEngine.extractSelectedText(in: code, selections: [.collapsed(26), .collapsed(2)]),
            "const a = 1\nconst c = 3\n"
        )

        // 空文档写入空串
        XCTAssertEqual(TextEditingEngine.extractSelectedText(in: "", selections: [.collapsed(0)]), "")
    }

    func testClipboardCutWithoutSelectionDeletesWholeLinesAndKeepsColumn() {
        let code = ["const a = 1", "const b = 2", "const c = 3"].joined(separator: "\n")

        // 单光标：剪下整行并删除该行，光标保持原列号
        let single = TextEditingEngine.cutSelections(in: code, selections: [.collapsed(15)])
        XCTAssertEqual(single.clipboardText, "const b = 2\n")
        XCTAssertEqual(single.result.text, "const a = 1\nconst c = 3")
        XCTAssertEqual(single.result.selections, [.collapsed(15)])

        // 多光标（其中两个在同一行）：去重后剪掉两整行，删至单行后两个光标合并
        let multi = TextEditingEngine.cutSelections(
            in: code,
            selections: [.collapsed(2), .collapsed(5), .collapsed(26)]
        )
        XCTAssertEqual(multi.clipboardText, "const a = 1\nconst c = 3\n")
        XCTAssertEqual(multi.result.text, "const b = 2")
        XCTAssertEqual(multi.result.selections, [.collapsed(2)])

        // 单行文档剪切成空文档
        let onlyLine = TextEditingEngine.cutSelections(in: "only", selections: [.collapsed(2)])
        XCTAssertEqual(onlyLine.clipboardText, "only\n")
        XCTAssertEqual(onlyLine.result.text, "")

        // 空文档剪切不产生改动
        let empty = TextEditingEngine.cutSelections(in: "", selections: [.collapsed(0)])
        XCTAssertEqual(empty.clipboardText, "")
        XCTAssertEqual(empty.result.text, "")
    }

    func testClipboardCopyAndCutWithSelection() {
        let code = ["const a = 1", "const b = 2", "const c = 3"].joined(separator: "\n")

        // 有选区时只复制选区内文本
        XCTAssertEqual(TextEditingEngine.extractSelectedText(in: code, selections: [SelectionRange(anchor: 6, active: 7)]), "a")

        // 多个选区以 '\n' 拼接
        XCTAssertEqual(
            TextEditingEngine.extractSelectedText(
                in: code,
                selections: [SelectionRange(anchor: 6, active: 7), SelectionRange(anchor: 18, active: 19)]
            ),
            "a\nb"
        )

        // 有选区剪切只删选区内容
        let cut = TextEditingEngine.cutSelections(in: code, selections: [SelectionRange(anchor: 6, active: 7)])
        XCTAssertEqual(cut.clipboardText, "a")
        XCTAssertEqual(cut.result.text, "const  = 1\nconst b = 2\nconst c = 3")
        XCTAssertEqual(cut.result.selections, [.collapsed(6)])

        // 混入折叠光标：只删非空选区，折叠光标原地保留、不额外退格
        let mixed = TextEditingEngine.cutSelections(
            in: code,
            selections: [SelectionRange(anchor: 6, active: 7), .collapsed(30)]
        )
        XCTAssertEqual(mixed.clipboardText, "a")
        XCTAssertEqual(mixed.result.text, "const  = 1\nconst b = 2\nconst c = 3")
        XCTAssertEqual(mixed.result.selections, [.collapsed(6), .collapsed(29)])
    }

    func testClipboardShortcutRecognition() throws {
        func keyEvent(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: UInt16(keyCode)
            ))
        }

        XCTAssertEqual(ClipboardCommands.kind(for: try keyEvent(kVK_ANSI_C, [.command])), .copy)
        XCTAssertEqual(ClipboardCommands.kind(for: try keyEvent(kVK_ANSI_X, [.command])), .cut)
        XCTAssertNil(ClipboardCommands.kind(for: try keyEvent(kVK_ANSI_C, [.shift, .command])))
        XCTAssertNil(ClipboardCommands.kind(for: try keyEvent(kVK_ANSI_X, [.option, .command])))
        XCTAssertNil(ClipboardCommands.kind(for: try keyEvent(kVK_ANSI_V, [.command])))
    }

    func testClipboardCutUndoRestoresTextAndMultipleCarets() throws {
        let editorState = EditorState()
        let scrollView = STTextView.scrollableTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let textView = try XCTUnwrap(scrollView.documentView as? STTextView)

        // 提供窗口作为撤销栈宿主
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        window.makeFirstResponder(textView)
        let undoManager = try XCTUnwrap(textView.undoManager)

        editorState.attach(textView: textView)
        textView.text = "alpha\nbeta\ngamma\ndelta"
        editorState.handleNativeTextDidChange(in: textView)

        // 两个折叠光标分别落在第 1、3 行
        let carets = [SelectionRange.collapsed(2), SelectionRange.collapsed(13)]
        IdeaEditorView.applySelections(carets, to: textView)
        editorState.handleNativeSelectionDidChange(in: textView)
        XCTAssertEqual(editorState.selections, carets)

        XCTAssertTrue(editorState.performClipboardCommand(.cut))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "alpha\ngamma\n")
        XCTAssertEqual(editorState.text, "beta\ndelta")
        XCTAssertEqual(editorState.selections.count, 2)

        // 撤销必须同时恢复文本与多光标
        undoManager.undo()
        XCTAssertEqual(editorState.text, "alpha\nbeta\ngamma\ndelta")
        XCTAssertEqual(editorState.selections, carets)

        // 重做回到剪切后的状态
        undoManager.redo()
        XCTAssertEqual(editorState.text, "beta\ndelta")
        XCTAssertEqual(editorState.selections.count, 2)
    }

    func testConsecutiveCloneCaretBelowSupportsMoreThanTwoCursorsWithDelegateAttached() async throws {
        let editorState = EditorState()
        let scrollView = STTextView.scrollableTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let textView = try XCTUnwrap(scrollView.documentView as? STTextView)
        let coordinator = IdeaEditorView.Coordinator(editorState: editorState)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)

        textView.text = "line1\nline2\nline3\nline4\nline5\nline6"
        textView.textDelegate = coordinator
        editorState.attach(textView: textView)
        IdeaEditorView.applySelections([.collapsed(2)], to: textView)
        editorState.handleNativeSelectionDidChange(in: textView)

        // 模拟多次经由 runloop 间隔触发向下扩展列光标（> 2 个）
        for expected in 2...5 {
            editorState.execute(.cloneCaretBelow)
            try await Task.sleep(nanoseconds: 30_000_000)
            XCTAssertEqual(editorState.cursorCount, expected)
            XCTAssertEqual(editorState.selections.count, expected)
            XCTAssertEqual(IdeaEditorView.readRanges(from: textView).count, expected)
        }

        // 确认 STTextLayoutManager 已记录全部 5 个独立插入点选区（无 2 光标上限）
        XCTAssertEqual(textView.textLayoutManager.insertionPointSelections.count, 5)
    }
}
