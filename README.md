# SwiftUI IDEA Style Editor Demo

## 简介

这个 Demo 用纯原生技术栈 **`SwiftUI + STTextView + SwiftTreeSitter`**，实现一套带有 IntelliJ IDEA 交互习惯的 macOS 代码编辑器。

包含行操作、可逆多光标列扩展、Tree-sitter 语法着色与 AST 扩缩选区、感知注释/字符串的括号跳转、选中文本全篇高亮、查找替换以及可录制快捷键面板。

## 快速开始

### 环境要求

- macOS 14+
- Xcode 15+
- XcodeGen（`brew install xcodegen`）

### 运行

```bash
cd swiftui-idea-style-editor-demo
./scripts/build.sh
open build/DerivedData/Build/Products/Debug/SwiftUIIdeaStyleEditorDemo.app
```

也可以生成工程后在 Xcode 中打开：

```bash
xcodegen generate
open SwiftUIIdeaStyleEditorDemo.xcodeproj
```

## 注意事项

- 按键监听直接基于物理 `keyCode` 与修饰键状态匹配，避免 macOS 按住 `Option` 时字符变形导致的漏匹配问题。
- 中文等输入法处于组合态（`hasMarkedText()`）时会自动放行，不劫持候选词按键。
- 本 Demo 专注编辑器内核与快捷键体系，不接入外部 LSP（如 `sourcekit-lsp`）。

## 教程

1. **核心技术栈分工**
   - **`STTextView`**：承担原生 TextKit 2 排版、行号、当前行高亮、多光标绘制与非破坏性视觉着色（`addRenderingAttributes`）。
   - **`SwiftTreeSitter` + `TreeSitterSwift`**：在 UTF-16 编码下增量/实时解析 Swift AST，提供语法高亮查询、AST 父节点链以及跳过注释/字符串后的精确括号匹配。
   - **`TextEditingEngine`**：纯函数式处理多光标下的行导航、行编辑、可逆列光标区间计算与全篇匹配查找。

2. **关键设计原理**
   - **IDEA 风格可逆多光标**：在 `ColumnCaretAnchor` 中记录 `(anchorLine, headLine, column)`。从第 3 行往下加光标到第 4 行后，再按“向上增/收列光标”时，不是在第 2 行再加一个光标，而是把 `headLine` 从 4 收回 3；直到出现常规移动或鼠标点击才重置锚点。
   - **Tree-sitter 扩大与缩小选区**：每次扩大选区时，先收集单词边界与 `descendant(in:)` 沿 `parent` 向上找到的全部 AST 节点范围，挑选严格更大的最小节点并把旧选区压入历史栈；缩小选区时直接出栈回退。
   - **可录制快捷键面板**：通过 `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` 在录制态捕获一次非纯修饰键并存入 `UserDefaults`，支持修改、清除、冲突标注与恢复默认。

3. **关键代码解读**
   - `Sources/TreeSitterEngine.swift`：Tree-sitter 解析、`highlights.scm` 查询着色、AST 扩选与括号定位。
   - `Sources/TextEditingEngine.swift`：Smart Home、词边界跳转、拆行/Join/复制/移动行、可逆列光标算法。
   - `Sources/IdeaEditorView.swift`：包装 `STTextView.scrollableTextView()` 并用渲染属性叠加高亮层。
   - `Sources/KeymapSettingsView.swift` 与 `Sources/ShortcutMonitorView.swift`：快捷键录制、冲突检测与事件拦截。
