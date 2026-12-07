// CodeFormatter.swift
// 代码格式化器：Swift 接入成熟的 SwiftFormat 库，其余语言采用结构化缩进/空白规整并回算光标偏移

import Foundation
import SwiftFormat

struct FormatExecutionResult {
    let text: String
    let selections: [SelectionRange]
    let formatterTitle: String
}

enum CodeFormatter {
    // 按语言 ID 执行格式化并保留当前光标行/列位置
    static func format(mode: String, text: String, selections: [SelectionRange]) -> FormatExecutionResult {
        let norm = TextEditingEngine.normalizeSelections(selections, limit: (text as NSString).length)

        switch mode {
        case "swift":
            do {
                let result = try SwiftFormat.format(text)
                let nextSelections = remapSelectionsByLineColumn(norm, from: text, to: result.output)
                return FormatExecutionResult(
                    text: result.output,
                    selections: nextSelections,
                    formatterTitle: "SwiftFormat"
                )
            } catch {
                let fallback = trimTrailingWhitespaceAndBlanks(text, selections: norm, maxConsecutiveBlankLines: 1)
                return FormatExecutionResult(
                    text: fallback.text,
                    selections: fallback.selections,
                    formatterTitle: "行尾空白清理（SwiftFormat 兜底）"
                )
            }

        case "typescript":
            let formatted = formatBraceLanguage(text, indentUnit: "  ", maxBlankLines: 1)
            return FormatExecutionResult(
                text: formatted,
                selections: remapSelectionsByLineColumn(norm, from: text, to: formatted),
                formatterTitle: "结构化缩进 (TypeScript)"
            )

        case "go":
            let formatted = formatBraceLanguage(text, indentUnit: "\t", maxBlankLines: 1)
            return FormatExecutionResult(
                text: formatted,
                selections: remapSelectionsByLineColumn(norm, from: text, to: formatted),
                formatterTitle: "结构化缩进 (Go)"
            )

        case "python":
            let res = trimTrailingWhitespaceAndBlanks(text, selections: norm, maxConsecutiveBlankLines: 2)
            return FormatExecutionResult(
                text: res.text,
                selections: res.selections,
                formatterTitle: "PEP-8 空行规整 (Python)"
            )

        default:
            let res = trimTrailingWhitespaceAndBlanks(text, selections: norm, maxConsecutiveBlankLines: 1)
            return FormatExecutionResult(
                text: res.text,
                selections: res.selections,
                formatterTitle: "空白与换行规整"
            )
        }
    }

    // 对花括号风格语言（TypeScript / Go）做缩进、行尾空白与连续空行规整
    private static func formatBraceLanguage(
        _ text: String,
        indentUnit: String,
        maxBlankLines: Int
    ) -> String {
        let rawLines = text.components(separatedBy: "\n")
        var outLines: [String] = []
        var indentLevel = 0
        var blankRun = 0

        for (index, rawLine) in rawLines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !outLines.isEmpty && blankRun < maxBlankLines && index < rawLines.count - 1 {
                    outLines.append("")
                    blankRun += 1
                }
                continue
            }
            blankRun = 0

            // 若本行以右括号/case/default 开头，先行回退一级缩进
            let leadingCloseCount = countLeadingClosers(in: trimmed)
            let effectiveLevel = max(0, indentLevel - leadingCloseCount)
            outLines.append(String(repeating: indentUnit, count: effectiveLevel) + trimmed)

            // 统计本行净括号增减，决定后续行缩进层级（忽略引号与单行注释里的括号）
            let netDelta = netBraceDelta(in: trimmed)
            indentLevel = max(0, indentLevel + netDelta)
        }

        let joined = outLines.joined(separator: "\n")
        return text.hasSuffix("\n") ? (joined + "\n") : joined
    }

    // 统计行首连续出现的右花括号或右圆括号数量
    private static func countLeadingClosers(in trimmedLine: String) -> Int {
        var count = 0
        for ch in trimmedLine {
            if ch == "}" || ch == ")" || ch == "]" {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    // 统计单行内非字符串、非注释部分的括号净开合数
    private static func netBraceDelta(in line: String) -> Int {
        var delta = 0
        var quote: Character? = nil
        var escaped = false
        let chars = Array(line)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if escaped {
                escaped = false
                i += 1
                continue
            }
            if let q = quote {
                if ch == "\\" {
                    escaped = true
                } else if ch == q {
                    quote = nil
                }
                i += 1
                continue
            }
            if ch == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                break
            }
            if ch == "\"" || ch == "'" || ch == "`" {
                quote = ch
                i += 1
                continue
            }
            if ch == "{" || ch == "(" || ch == "[" {
                delta += 1
            } else if ch == "}" || ch == ")" || ch == "]" {
                delta -= 1
            }
            i += 1
        }
        return delta
    }

    // 清理行尾空白并限制连续空行数量
    private static func trimTrailingWhitespaceAndBlanks(
        _ text: String,
        selections: [SelectionRange],
        maxConsecutiveBlankLines: Int
    ) -> TextEditResult {
        let rawLines = text.components(separatedBy: "\n")
        var outLines: [String] = []
        var blankRun = 0

        for (index, line) in rawLines.enumerated() {
            let trimmedEnd = line.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
            if trimmedEnd.isEmpty {
                if !outLines.isEmpty && blankRun < maxConsecutiveBlankLines && index < rawLines.count - 1 {
                    outLines.append("")
                    blankRun += 1
                }
                continue
            }
            blankRun = 0
            outLines.append(trimmedEnd)
        }

        let joined = outLines.joined(separator: "\n")
        let newText = text.hasSuffix("\n") ? (joined + "\n") : joined
        let nextSelections = remapSelectionsByLineColumn(selections, from: text, to: newText)
        return TextEditResult(text: newText, selections: nextSelections)
    }

    // 根据原文本与新文本的行/列映射回算光标位置
    private static func remapSelectionsByLineColumn(
        _ selections: [SelectionRange],
        from oldText: String,
        to newText: String
    ) -> [SelectionRange] {
        let mapped = selections.map { sel -> SelectionRange in
            let lc = TextEditingEngine.lineAndColumn(at: sel.active, in: oldText)
            return .collapsed(TextEditingEngine.utf16Offset(line: lc.line, column: lc.column, in: newText))
        }
        return TextEditingEngine.normalizeSelections(mapped, limit: (newText as NSString).length)
    }
}
