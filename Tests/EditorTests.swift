// EditorTests.swift
// 单元测试：验证 33 条快捷键无冲突、能力裁剪、文本与多光标变换、Tree-sitter 多语言解析/大纲及格式化

import AppKit
import Carbon.HIToolbox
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
}
