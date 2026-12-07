// CodeSample.swift
// 提供 Swift、TypeScript、Python、Go、Markdown 与纯文本六套开箱即用示例内容

import Foundation

enum CodeSample {
    // Swift 示例源码：包含协议、结构体、类、嵌套闭包、字符串插值与注释假括号
    static let swiftSample = """
    // 示例：包含 (注释里的假括号) 与嵌套结构，用于测试 Swift AST、大纲与括号跳转
    import Foundation

    protocol RenderableItem {
        var title: String { get }
        func formattedTitle(prefix: String) -> String
    }

    struct TaskItem: Identifiable, Hashable, RenderableItem {
        let id: Int
        let title: String
        let tags: [String]

        func formattedTitle(prefix: String) -> String {
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            // 字符串中的 "[测试]" 不应干扰外层括号匹配
            return "[\\(prefix)] \\(cleanTitle) (\\(tags.count))"
        }
    }

    final class TaskFormatter {
        private let prefix: String

        init(prefix: String) {
            self.prefix = prefix
        }

        func renderAll(_ items: [TaskItem]) -> [String] {
            let activeItems = items.filter { item in
                !item.title.isEmpty && !item.tags.isEmpty
            }

            return activeItems.map { item in
                item.formattedTitle(prefix: prefix)
            }
        }
    }

    let sampleItems = [
        TaskItem(id: 1, title: "实现 AST 扩大选区", tags: ["tree-sitter", "ast"]),
        TaskItem(id: 2, title: "支持 IDEA 可逆多光标", tags: ["cursor", "keymap"]),
        TaskItem(id: 3, title: "高亮全部匹配标识符", tags: ["highlight", "search"]),
    ]

    let formatter = TaskFormatter(prefix: "IDEA")
    for line in formatter.renderAll(sampleItems) {
        print(line)
    }
    """

    // TypeScript 示例源码
    static let typeScriptSample = """
    // 示例：包含 (注释里的假括号) 与嵌套结构，用于测试 TypeScript AST 与括号跳转
    export interface TaskItem {
      id: number
      title: string
      tags: string[]
    }

    export class TaskFormatter {
      private readonly prefix: string

      constructor(prefix: string) {
        this.prefix = prefix
      }

      formatItem(item: TaskItem): string {
        const cleanTitle = item.title.trim()
        // 字符串中的 "[测试]" 不应干扰外层括号匹配
        return `[${this.prefix}] ${cleanTitle} (${item.tags.length})`
      }

      renderAll(items: TaskItem[]): string[] {
        const activeItems = items.filter((item) => {
          return item.title.length > 0 && item.tags.length > 0
        })

        return activeItems.map((item) => this.formatItem(item))
      }
    }

    const sampleItems: TaskItem[] = [
      { id: 1, title: "实现 AST 扩大选区", tags: ["ast", "select"] },
      { id: 2, title: "支持 IDEA 可逆多光标", tags: ["cursor", "keymap"] },
      { id: 3, title: "高亮全部匹配标识符", tags: ["highlight", "search"] },
    ]

    const formatter = new TaskFormatter("IDEA")
    for (const line of formatter.renderAll(sampleItems)) {
      console.log(line)
    }
    """

    // Python 示例源码
    static let pythonSample = """
    # 示例：包含 (注释里的假括号) 与缩进块，演示 Python 大纲与编辑操作
    from dataclasses import dataclass


    @dataclass
    class TaskItem:
        id: int
        title: str
        tags: list[str]


    class TaskFormatter:
        prefix: str

        def __init__(self, prefix: str) -> None:
            self.prefix = prefix

        def format_item(self, item: TaskItem) -> str:
            clean_title = item.title.strip()
            # 字符串中的 "[测试]" 不应干扰括号匹配
            return f"[{self.prefix}] {clean_title} ({len(item.tags)})"

        def render_all(self, items: list[TaskItem]) -> list[str]:
            active = [item for item in items if item.title and item.tags]
            return [self.format_item(item) for item in active]


    sample_items = [
        TaskItem(1, "实现 Python 语法高亮", ["python", "outline"]),
        TaskItem(2, "支持 IDEA 可逆多光标", ["cursor", "keymap"]),
        TaskItem(3, "演示字段上下快速跳转", ["ctrl-up", "ctrl-down"]),
    ]

    formatter = TaskFormatter("IDEA")
    for text in formatter.render_all(sample_items):
        print(text)
    """

    // Go 示例源码
    static let goSample = """
    // 示例：包含 (注释里的假括号) 与结构体，演示 Go 大纲与字段跳转
    package main

    import (
    \t"fmt"
    \t"strings"
    )

    type TaskItem struct {
    \tID    int
    \tTitle string
    \tTags  []string
    }

    type TaskFormatter struct {
    \tprefix string
    }

    func (f *TaskFormatter) FormatItem(item TaskItem) string {
    \tcleanTitle := strings.TrimSpace(item.Title)
    \t// 字符串中的 "[测试]" 不应干扰括号匹配
    \treturn fmt.Sprintf("[%s] %s (%d)", f.prefix, cleanTitle, len(item.Tags))
    }

    func (f *TaskFormatter) RenderAll(items []TaskItem) []string {
    \tresult := make([]string, 0, len(items))
    \tfor _, item := range items {
    \t\tif item.Title != "" && len(item.Tags) > 0 {
    \t\t\tresult = append(result, f.FormatItem(item))
    \t\t}
    \t}
    \treturn result
    }

    var sampleItems = []TaskItem{
    \t{ID: 1, Title: "实现 Go 结构体大纲", Tags: []string{"go", "struct"}},
    \t{ID: 2, Title: "支持 Ctrl+上下跳字段", Tags: []string{"outline", "jump"}},
    }

    func main() {
    \tformatter := &TaskFormatter{prefix: "IDEA"}
    \tfor _, line := range formatter.RenderAll(sampleItems) {
    \t\tfmt.Println(line)
    \t}
    }
    """

    // Markdown 示例文本
    static let markdownSample = """
    # IDEA 风格编辑器 Markdown 语法全览

    这份文档全面展示常见 **Markdown** 与代码围栏语法结构，
    同时可直接体验 `⌘F12` 大纲层级、`⌃↑/⌃↓` 标题跳转与 `⌘E` 章节级扩选。

    ## 1. 行内文本样式与链接

    - **加粗重点**、*斜体强调*、***粗斜体组合***
    - 行内代码片段：`TextEditingEngine.normalizeSelections(selections)`
    - 普通链接：[Freewind Demos](https://github.com/freewind-demos) 与自动网址 https://example.com/docs
    - 图片引用语法：![编辑器结构预览](./assets/editor-preview.png)

    ## 2. 列表、缩进与任务清单

    1. 光标导航与选区扩展
       1. 按 `⌘←` 在缩进处触发 Smart Home
       2. 按 `⌘[` / `⌘]` 在 `[链接文本](地址)` 与代码块括号间跳转
    2. 当前迭代任务清单
       - [x] 支持 `Swift` / `TypeScript` / `Python` / `Go` 多语言 Tree-sitter 大纲
       - [x] 支持 `⌘G` 跳转到指定行与可筛选大纲弹窗
       - [ ] 持续打磨原生 SwiftUI 键盘交互体验

    ## 3. 围栏代码块（语法高亮注入，不参与标题大纲）

    ```swift
    // 代码块内部包含 # 号不应被误识别成 Markdown 大纲标题
    struct PreviewConfig {
        let showLineNumbers: Bool
        let tabSize: Int
    }
    ```

    ```ts
    interface MarkdownPreviewConfig {
      showLineNumbers: boolean
      tabSize: number
    }

    const config: MarkdownPreviewConfig = { showLineNumbers: true, tabSize: 2 }
    ```

    ```bash
    # 启动本地构建脚本
    ./scripts/build.sh debug
    ```

    ### 4. 小结与快捷键提示

    把光标停在本段任意位置连按 `⌘E`，会依次选中「单词 → 行 → 段落 → 所属章节 → 全文」。
    """

    // 纯文本示例：无语法树与大纲，专门演示行编辑、多光标、Smart Home、词/段扩选与查找替换
    static let plainTextSample = """
    今天下午和产品、客户端同学一起过了一遍编辑器需求（记录时间：2026-12-07）。
    先说结论：普通文本场景下虽然没有编程语言的语法树，但行操作、多光标和括号配对依然很好用。

    先试一下第一类操作：Smart Home 与选区跳转。
        这一行前面刻意留了四个空格缩进，按 Cmd+Left 会先停在“这一行”的“这”字前，再按一次才回到第 0 列。
        在句子中间按 Opt+Left 或 Opt+Right 可以按中英文词边界跳转，按住 Shift 就会同步拉出选区。

    再试一下第二类操作：多光标批量改写与复制删行。
    待办事项一：整理快捷键默认键位（优先保证 macOS 下手感一致）
    待办事项二：补充大纲弹窗显示与 Ctrl+Up / Ctrl+Down 字段跳转
    待办事项三：核对纯文本与 Swift / TypeScript / Python / Go 的能力切换逻辑

    你可以选中上面某个“待办事项”，然后连按 Ctrl+G 选中下一个匹配，或 Ctrl+Cmd+G 选中全部匹配，
    也可以把光标放到“待办事项”前面，按 Ctrl+Shift+Up/Down 增减列光标同时修改前缀。

    最后还有两组经常顺手用到的普通文本操作（已确认可直接体验）：
    1. 把光标停在任意单词里连续按 Cmd+E，会按「词 -> 整行 -> 整段 -> 全文」逐层扩大选区。
    2. 按 Cmd+D 复制当前行、Cmd+Y 删除当前行、Opt+Up/Down 上下移动一整行，或者用 Cmd+G 跳转到任意行。
    """
}
