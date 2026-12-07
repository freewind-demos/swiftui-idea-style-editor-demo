// CodeSample.swift
// 提供包含嵌套结构、括号配对与重复标识符的 Swift 示例代码，用于开箱演示全部编辑器能力

import Foundation

enum CodeSample {
    // 默认示例代码：涵盖结构体、泛型函数、闭包、数组、字典与多行调用
    static let initialSwiftCode = """
    import Foundation

    struct TaskItem: Identifiable, Hashable {
        let id: Int
        let title: String
        let tags: [String]

        func formattedTitle(prefix: String) -> String {
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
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
}
