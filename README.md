# SwiftUI IDEA Style Editor Demo

## 简介

这个 Demo 用纯原生技术栈 **`SwiftUI + STTextView + SwiftTreeSitter + SwiftFormat`**，实现与最新 React 版及 `keyshorts/spec` 对齐的 macOS IntelliJ IDEA 风格代码编辑器。

核心包含全量 **33 条**可定制 IDEA 快捷键、基于物理 `keyCode` 的精确匹配与“跳转时同时选中”修饰键叠加、**Swift / TypeScript / Python / Go / Markdown / 纯文本** 六模式切换与能力驱动命令裁剪、多语言 Tree-sitter 实时着色与结构大纲、AST 逐层扩缩选区、感知注释与字符串的可逆括号跳转、可逆列光标与多光标匹配、SwiftFormat 格式化、跳转到指定行（`row:col` 实时定位）、大纲筛选弹窗、区分大小写/全词查找替换，以及独立可复用的单条快捷键录制控件。

此外还实现 IDEA 风格的**无选区整行复制/剪切**（`⌘C` / `⌘X`）：全部光标为折叠态时按行号升序去重整行复制、并补末尾换行；剪切在此基础上删除整行且光标尽量保持列号，`⌘Z` 会连同多光标一起恢复。

## 快速开始

### 环境要求

- macOS 14+
- Xcode 15+
- XcodeGen（`brew install xcodegen`）

### 运行

```bash
cd swiftui-idea-style-editor-demo
./scripts/build.sh debug
open build/DerivedData/Build/Products/Debug/SwiftUIIdeaStyleEditorDemo.app
```

也可以生成 Release 产物或运行单元测试：

```bash
./scripts/build.sh release
open dist/SwiftUIIdeaStyleEditorDemo.app

# 运行单元测试
xcodegen generate
xcodebuild -project SwiftUIIdeaStyleEditorDemo.xcodeproj -scheme SwiftUIIdeaStyleEditorDemo -configuration Debug -derivedDataPath build/DerivedData CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO test
```

## 注意事项

- 按键监听直接基于物理 `keyCode` 与修饰键状态匹配，避免 macOS 按住 `Option` 键导致字符变形时的漏匹配问题。
- 自定义快捷键配置不再写入 `UserDefaults` 或系统目录，而是直接持久化到本仓库根目录的 [`keymap.json`](keymap.json)（通过 `#filePath` 定位仓库根目录，即使通过 `open ...SwiftUIIdeaStyleEditorDemo.app` 启动也能准确读写）。
- 中文等输入法处于组合态（`hasMarkedText()`）时会自动放行，不劫持候选词按键。
- `TreeSitterPython`（`0.23.6`）与 `TreeSitterJavaScript`（`0.23.1`）在 `project.yml` 中固定了显式声明 `scanner.c` 的版本，避免 Xcode SwiftPM 解析相对路径判断失效导致的外部扫描器符号缺失。
- 代码格式化在 Swift 模式下调用成熟的 `SwiftFormat` 库；TypeScript / Go 使用括号感知的结构化缩进整理，Python / Markdown 使用空行与行尾空白规整，纯文本模式自动屏蔽注释/大纲/格式化命令。
- `⌘C` / `⌘X` 没有并入 33 条可定制命令，而是走独立剪贴板命令层：`STTextView` 的 `validateUserInterfaceItem` 只在存在非折叠选区时启用菜单级 `copy` / `cut`，因此无选区时系统菜单路径根本不触发。本 Demo 在本地 `keyDown` 监视器里、responder 链与菜单 `performKeyEquivalent` 之前直接接管这两个键，再自行写入 `NSPasteboard.general`。

## 教程

1. **核心技术栈分工**
   - **`STTextView`**：承担原生 TextKit 2 排版、行号、当前行高亮、多光标绘制与非破坏性视觉着色（`addRenderingAttributes`）。
   - **`SwiftTreeSitter` + 官方多语言语法包**：在 UTF-16 编码下实时解析 Swift、TypeScript（拼接 JS + TS queries）、Python、Go、Markdown（含 `MarkdownInline` 与围栏代码块 `includedRanges` 注入），配合 `ResolvingQueryMatchSequence` 评估查询谓词并用扫描线算法压平重叠高亮区间。
   - **`SwiftFormat` + `CodeFormatter`**：为 Swift 提供完整的工业级格式化，并为其他语言提供结构化缩进与空白规整。
   - **`TextEditingEngine`**：纯函数式处理全部 33 条命令对应的多光标行导航、Smart Home、行编辑、注释切换、可逆列光标、匹配项多光标与全篇查找（支持区分大小写与全词匹配）。

2. **关键设计原理**
   - **33 条命令体系与能力裁剪**：`LanguagePlugin` 声明 `.ast` / `.comment` / `.outline` / `.format` 能力集。切换到 `纯文本` 模式时自动隐藏并放行注释、大纲、格式化快捷键，`AST 扩大/缩小选区` 自动退化为「词 → 行内容 → 整行 → 自然段落 → 全文」。
   - **跳转时同时选中（Selection Modifier）**：`KeymapStore` 先对激活命令做全量精确匹配（确保 `⇧⌘[` 命中“内收左括号”而非被拆成 `⌘[ + Shift`），未命中时再剥离选中的控制符（默认 `Shift`）匹配光标跳转与括号跳转命令，并以保留 `anchor` 的双向 `SelectionRange` 延伸选区。
   - **四类 IDEA 可逆操作栈**：分别维护可逆列光标锚点 `ColumnCaretAnchor`、AST 缩选历史栈 `selectionHistory`、外层左括号跳出栈 `bracketHistory` 以及多光标匹配历史栈 `occurrenceHistory`，随时可原路回退。
   - **剪贴板命令层与自建快照撤销**：`ClipboardCommands` 负责识别 `⌘C` / `⌘X` 与写系统剪贴板，`TextEditingEngine.extractSelectedText` / `cutSelections` 纯函数决定剪贴板内容与删改结果。`STTextView` 的 undo 只回放文本、不恢复多光标，所以剪切走“文本+多光标”双字段快照 `ClipboardSnapshot`，以 `NSUndoManager` 的自定义 action 实现 `⌘Z` 后文本与光标数量都回到剪切前。
   - **独立可复用快捷键录制控件**：`ShortcutRecorderControl` 封装单条命令的展示、点击录制、冲突警告、清除与单条恢复默认，同时复用于右侧命令速览栏与 `快捷键设置` 弹窗。

3. **关键代码解读**
   - `Sources/EditorModels.swift` & `Sources/EditorCommand.swift`：双向选区、能力枚举、大纲模型及 33 条命令的默认 macOS 键位与分组定义。
   - `Sources/KeymapModels.swift` & `Sources/KeymapStore.swift`：物理 `keyCode` 匹配、控制符剥离、冲突检测与仓库根目录 `keymap.json` 持久化。
   - `Sources/LanguagePlugins.swift` & `Sources/TreeSitterEngine.swift`：可拔插语言注册表、`PlainTextAnalyzer` 与多语言 Tree-sitter 增量解析/注入/大纲/AST 扩选。
   - `Sources/CodeFormatter.swift`：`SwiftFormat` 接入与多语言结构化格式化。
   - `Sources/TextEditingEngine.swift`：纯函数式文本变换、多光标算法与括号/搜索算法。
   - `Sources/ClipboardCommands.swift`：`⌘C` / `⌘X` 物理键识别、系统剪贴板写入与撤销快照结构。
   - `Sources/EditorState.swift` & `Sources/IdeaEditorView.swift`：状态协调器、`STTextView` 双向选区同步与多层渲染属性叠加。
   - `Sources/ContentView.swift`、`Sources/SearchBarView.swift`、`Sources/GotoLineBarView.swift`、`Sources/OutlinePopoverView.swift`、`Sources/ShortcutRecorderControl.swift`、`Sources/KeymapSettingsView.swift`、`Sources/ShortcutMonitorView.swift`：工具栏、内嵌浮层、大纲筛选弹窗与快捷键录制交互层。
