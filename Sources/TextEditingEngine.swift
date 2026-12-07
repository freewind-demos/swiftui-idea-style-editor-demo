// TextEditingEngine.swift
// 纯函数式文本与多光标变换引擎：实现行操作、词导航、IDEA 可逆多光标与全篇匹配检索

import Foundation

// IDEA 风格列光标扩展状态：始终记录初始锚点行与活动端行，反向按键时收缩而非继续追加
struct ColumnCaretAnchor: Equatable {
    let anchorLine: Int
    var headLine: Int
    let column: Int
}

// 文本编辑返回值：包含更新后的完整文本与多光标选区列表
struct TextEditResult {
    let text: String
    let selections: [NSRange]
}

// 扩展方向（用于可逆多光标控制）
enum CaretExtendDirection {
    case up
    case down
}

enum TextEditingEngine {
    // 把越界 range 安全裁剪到文本长度内
    static func clamp(_ range: NSRange, limit: Int) -> NSRange {
        let start = min(max(range.location, 0), limit)
        let end = min(max(range.location + range.length, start), limit)
        return NSRange(location: start, length: end - start)
    }

    // MARK: - 导航与词跳转（天然支持全部激活光标同步移动）

    // IDEA Smart Home：若不在行首非空白处，先跳到首个非空白字符；若已在，则跳到第 0 列
    static func moveToLineStart(in text: String, selections: [NSRange]) -> [NSRange] {
        let nsText = text as NSString
        return normalized(selections, limit: nsText.length).map { sel in
            let lineRange = nsText.lineRange(for: NSRange(location: sel.location, length: 0))
            let lineContent = nsText.substring(with: lineRange)
            let leadingSpaces = lineContent.prefix(while: { $0 == " " || $0 == "\t" }).utf16.count
            let smartLocation = lineRange.location + leadingSpaces
            let target = (sel.location == smartLocation) ? lineRange.location : smartLocation
            return NSRange(location: target, length: 0)
        }
    }

    // 跳到当前行尾（换行符之前）
    static func moveToLineEnd(in text: String, selections: [NSRange]) -> [NSRange] {
        let nsText = text as NSString
        return normalized(selections, limit: nsText.length).map { sel in
            let lineRange = nsText.lineRange(for: NSRange(location: sel.location, length: 0))
            let lineEnd = lineEndWithoutNewline(nsText: nsText, lineRange: lineRange)
            return NSRange(location: lineEnd, length: 0)
        }
    }

    // 跳到文件头
    static func moveToFileStart() -> [NSRange] {
        [NSRange(location: 0, length: 0)]
    }

    // 跳到文件尾
    static func moveToFileEnd(in text: String) -> [NSRange] {
        [NSRange(location: (text as NSString).length, length: 0)]
    }

    // 向前跳一个词（连续跳过空白后停在词首，支持 CamelCase/标点分段）
    static func moveWordLeft(in text: String, selections: [NSRange]) -> [NSRange] {
        let nsText = text as NSString
        return normalized(selections, limit: nsText.length).map { sel in
            var pos = sel.location
            while pos > 0, isWhitespace(nsText.character(at: pos - 1)) {
                pos -= 1
            }
            if pos > 0 {
                let firstClass = charClass(nsText.character(at: pos - 1))
                while pos > 0, charClass(nsText.character(at: pos - 1)) == firstClass {
                    pos -= 1
                }
            }
            return NSRange(location: pos, length: 0)
        }
    }

    // 向后跳一个词（连续跳过当前词后停在词尾）
    static func moveWordRight(in text: String, selections: [NSRange]) -> [NSRange] {
        let nsText = text as NSString
        return normalized(selections, limit: nsText.length).map { sel in
            var pos = sel.location
            while pos < nsText.length, isWhitespace(nsText.character(at: pos)) {
                pos += 1
            }
            if pos < nsText.length {
                let firstClass = charClass(nsText.character(at: pos))
                while pos < nsText.length, charClass(nsText.character(at: pos)) == firstClass {
                    pos += 1
                }
            }
            return NSRange(location: pos, length: 0)
        }
    }

    // MARK: - 行编辑操作（支持多光标，从后往前改写避免偏移错乱）

    // 删除光标所在整行（支持多光标，同行的多个光标只删一次）
    static func deleteLines(in text: String, selections: [NSRange]) -> TextEditResult {
        let mutable = NSMutableString(string: text)
        let lineRanges = uniqueLineRanges(in: mutable, selections: selections).reversed()
        var targetPositions: [Int] = []

        for lineRange in lineRanges {
            // 若是最后一行且前一行以换行结束，连带前一个换行一起删除，不留空尾行
            if lineRange.upperBound == mutable.length, lineRange.location > 0, !mutable.substring(with: lineRange).hasSuffix("\n") {
                let expanded = NSRange(location: lineRange.location - 1, length: lineRange.length + 1)
                mutable.replaceCharacters(in: expanded, with: "")
                targetPositions.append(expanded.location)
            } else {
                mutable.replaceCharacters(in: lineRange, with: "")
                targetPositions.append(lineRange.location)
            }
        }

        let limit = mutable.length
        let newSelections = targetPositions.reversed().map { NSRange(location: min($0, limit), length: 0) }
        return TextEditResult(text: mutable as String, selections: newSelections.isEmpty ? [NSRange(location: 0, length: 0)] : newSelections)
    }

    // 复制当前行到下一行（保留光标在复制行的相对列偏移）
    static func duplicateLines(in text: String, selections: [NSRange]) -> TextEditResult {
        let mutable = NSMutableString(string: text)
        let norm = normalized(selections, limit: mutable.length)
        let lineRanges = uniqueLineRanges(in: mutable, selections: norm)
        var offsetDelta = 0
        var newSelections: [NSRange] = []

        // 逐行向下复制并累计新增长度偏移
        for lineRange in lineRanges {
            let shiftedRange = NSRange(location: lineRange.location + offsetDelta, length: lineRange.length)
            let lineText = mutable.substring(with: shiftedRange)
            let needsPrefixNewline = !lineText.hasSuffix("\n")
            let insertion = needsPrefixNewline ? ("\n" + lineText) : lineText
            let insertAt = shiftedRange.upperBound
            mutable.insert(insertion, at: insertAt)

            // 找到原光标在此行内的列偏移，把新光标放到新复制行同一列
            if let matchingSel = norm.first(where: { $0.location >= lineRange.location && $0.location <= lineRange.upperBound }) {
                let colOffset = matchingSel.location - lineRange.location
                let insertedBase = insertAt + (needsPrefixNewline ? 1 : 0)
                newSelections.append(NSRange(location: insertedBase + colOffset, length: 0))
            }

            offsetDelta += (insertion as NSString).length
        }

        return TextEditResult(text: mutable as String, selections: newSelections.isEmpty ? norm : newSelections)
    }

    // 在光标处把当前行拆成两行，光标保留在原行末尾（IDEA Split Line 语义）
    static func splitLines(in text: String, selections: [NSRange]) -> TextEditResult {
        let mutable = NSMutableString(string: text)
        let norm = normalized(selections, limit: mutable.length)
        var updatedLocations: [Int] = []

        for sel in norm.reversed() {
            let lineRange = mutable.lineRange(for: NSRange(location: sel.location, length: 0))
            let indent = leadingWhitespace(in: mutable, lineRange: lineRange)
            mutable.replaceCharacters(in: sel, with: "\n" + indent)
            updatedLocations.append(sel.location)
        }

        return TextEditResult(
            text: mutable as String,
            selections: updatedLocations.reversed().map { NSRange(location: $0, length: 0) }
        )
    }

    // 合并当前行与下一行，自动折叠多余前导空白为一个空格
    static func joinLines(in text: String, selections: [NSRange]) -> TextEditResult {
        let mutable = NSMutableString(string: text)
        let lineRanges = uniqueLineRanges(in: mutable, selections: selections).reversed()
        var caretPositions: [Int] = []

        for lineRange in lineRanges {
            guard lineRange.upperBound < mutable.length else {
                caretPositions.append(lineEndWithoutNewline(nsText: mutable, lineRange: lineRange))
                continue
            }

            let nextRange = mutable.lineRange(for: NSRange(location: lineRange.upperBound, length: 0))
            let firstContent = mutable.substring(with: lineRange).replacingOccurrences(of: "\n", with: "")
            let secondTrimmed = mutable.substring(with: nextRange).trimmingCharacters(in: CharacterSet.whitespaces.union(.newlines))
            let hasTrailingNewline = mutable.substring(with: nextRange).hasSuffix("\n")
            let separator = (!firstContent.isEmpty && !secondTrimmed.isEmpty) ? " " : ""
            let joined = firstContent + separator + secondTrimmed + (hasTrailingNewline ? "\n" : "")

            let replaceRange = NSRange(location: lineRange.location, length: nextRange.upperBound - lineRange.location)
            mutable.replaceCharacters(in: replaceRange, with: joined)
            caretPositions.append(lineRange.location + (firstContent as NSString).length)
        }

        return TextEditResult(
            text: mutable as String,
            selections: caretPositions.reversed().map { NSRange(location: min($0, mutable.length), length: 0) }
        )
    }

    // 在当前行下方插入带同等缩进的新行，并把光标移入新行缩进位置
    static func insertLineBelow(in text: String, selections: [NSRange]) -> TextEditResult {
        let mutable = NSMutableString(string: text)
        let lineRanges = uniqueLineRanges(in: mutable, selections: selections)
        var offsetDelta = 0
        var newSelections: [NSRange] = []

        for lineRange in lineRanges {
            let shifted = NSRange(location: lineRange.location + offsetDelta, length: lineRange.length)
            let indent = leadingWhitespace(in: mutable, lineRange: shifted)
            let hasNewline = mutable.substring(with: shifted).hasSuffix("\n")
            let insertion = hasNewline ? (indent + "\n") : ("\n" + indent)
            let insertAt = shifted.upperBound
            mutable.insert(insertion, at: insertAt)

            let caretOffset = hasNewline ? (insertAt + (indent as NSString).length) : (insertAt + 1 + (indent as NSString).length)
            newSelections.append(NSRange(location: caretOffset, length: 0))
            offsetDelta += (insertion as NSString).length
        }

        return TextEditResult(text: mutable as String, selections: newSelections)
    }

    // 在当前行上方插入带同等缩进的新行，并把光标移入新行缩进位置
    static func insertLineAbove(in text: String, selections: [NSRange]) -> TextEditResult {
        let mutable = NSMutableString(string: text)
        let lineRanges = uniqueLineRanges(in: mutable, selections: selections)
        var offsetDelta = 0
        var newSelections: [NSRange] = []

        for lineRange in lineRanges {
            let shifted = NSRange(location: lineRange.location + offsetDelta, length: lineRange.length)
            let indent = leadingWhitespace(in: mutable, lineRange: shifted)
            let insertion = indent + "\n"
            mutable.insert(insertion, at: shifted.location)
            newSelections.append(NSRange(location: shifted.location + (indent as NSString).length, length: 0))
            offsetDelta += (insertion as NSString).length
        }

        return TextEditResult(text: mutable as String, selections: newSelections)
    }

    // 向上或向下移动/交换当前行
    static func moveLines(direction: CaretExtendDirection, in text: String, selections: [NSRange]) -> TextEditResult {
        let mutable = NSMutableString(string: text)
        let norm = normalized(selections, limit: mutable.length)
        let lines = text.components(separatedBy: "\n")
        guard lines.count > 1, let firstSel = norm.first else {
            return TextEditResult(text: text, selections: norm)
        }

        let startLine = lineAndColumn(at: firstSel.location, in: text).line
        let endLine = lineAndColumn(at: norm.last!.location, in: text).line

        var updatedLines = lines
        let lineDelta: Int

        switch direction {
        case .up:
            guard startLine > 0 else {
                return TextEditResult(text: text, selections: norm)
            }
            let moving = Array(updatedLines[startLine...endLine])
            updatedLines.removeSubrange(startLine...endLine)
            updatedLines.insert(contentsOf: moving, at: startLine - 1)
            lineDelta = -1
        case .down:
            guard endLine < updatedLines.count - 1 else {
                return TextEditResult(text: text, selections: norm)
            }
            let moving = Array(updatedLines[startLine...endLine])
            updatedLines.removeSubrange(startLine...endLine)
            updatedLines.insert(contentsOf: moving, at: startLine + 1)
            lineDelta = 1
        }

        let newText = updatedLines.joined(separator: "\n")
        let newSelections = norm.map { sel -> NSRange in
            let lc = lineAndColumn(at: sel.location, in: text)
            let targetLine = min(max(lc.line + lineDelta, 0), updatedLines.count - 1)
            let offset = utf16Offset(line: targetLine, column: lc.column, in: newText)
            return NSRange(location: offset, length: 0)
        }

        return TextEditResult(text: newText, selections: newSelections)
    }

    // MARK: - IDEA 风格首尾锚点可逆多光标

    // 向下或向上增减列光标：若反向触发则收缩 headLine，否则延伸 headLine
    static func updateColumnCarets(
        direction: CaretExtendDirection,
        in text: String,
        currentSelections: [NSRange],
        anchorState: ColumnCaretAnchor?
    ) -> (selections: [NSRange], nextAnchor: ColumnCaretAnchor) {
        let lineCount = max(1, text.components(separatedBy: "\n").count)
        let primary = currentSelections.first ?? NSRange(location: 0, length: 0)
        let primaryLC = lineAndColumn(at: primary.location, in: text)

        var anchor = anchorState ?? ColumnCaretAnchor(
            anchorLine: primaryLC.line,
            headLine: primaryLC.line,
            column: primaryLC.column
        )

        switch direction {
        case .down:
            // 无论之前是向上展开（收缩回锚点）还是正在向下展开（继续下扩），headLine 均 +1
            if anchor.headLine < lineCount - 1 {
                anchor.headLine += 1
            }
        case .up:
            // 无论之前是向下展开（收缩回锚点）还是正在向上展开（继续上扩），headLine 均 -1
            if anchor.headLine > 0 {
                anchor.headLine -= 1
            }
        }

        let lower = min(anchor.anchorLine, anchor.headLine)
        let upper = max(anchor.anchorLine, anchor.headLine)
        let selections = (lower...upper).map { lineIndex -> NSRange in
            let pos = utf16Offset(line: lineIndex, column: anchor.column, in: text)
            return NSRange(location: pos, length: 0)
        }

        return (selections: selections, nextAnchor: anchor)
    }

    // MARK: - 选中全篇高亮与查找辅助

    // 查找当前选区（或所在单词）在文中的全部出现位置，用于高亮展示
    static func occurrenceRanges(for selection: NSRange, in text: String) -> [NSRange] {
        let nsText = text as NSString
        let targetRange: NSRange

        if selection.length > 0 {
            targetRange = clamp(selection, limit: nsText.length)
        } else if let word = wordRange(at: selection.location, in: text) {
            targetRange = word
        } else {
            return []
        }

        guard targetRange.length > 0 else {
            return []
        }

        let needle = nsText.substring(with: targetRange)
        // 不高亮纯空白或跨行大块文本，避免画面过花
        guard !needle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !needle.contains("\n")
        else {
            return []
        }

        let matches = searchRanges(query: needle, in: text)
        // 只有出现次数 >= 2 时才显示“其他匹配项”高亮
        return matches.count >= 2 ? matches : []
    }

    // 全文精确子串搜索，返回所有匹配 NSRange
    static func searchRanges(query: String, in text: String) -> [NSRange] {
        guard !query.isEmpty else {
            return []
        }

        let nsText = text as NSString
        var results: [NSRange] = []
        var searchStart = 0

        while searchStart < nsText.length {
            let searchArea = NSRange(location: searchStart, length: nsText.length - searchStart)
            let found = nsText.range(of: query, options: [], range: searchArea)
            if found.location == NSNotFound {
                break
            }
            results.append(found)
            searchStart = found.location + max(1, found.length)
        }

        return results
    }

    // MARK: - 公共底层辅助函数

    // 查找指定 UTF-16 偏移所在的标识符/单词范围
    static func wordRange(at location: Int, in text: String) -> NSRange? {
        let nsText = text as NSString
        guard nsText.length > 0 else {
            return nil
        }

        let clamped = min(max(location, 0), nsText.length)
        var anchor = min(clamped, nsText.length - 1)
        if !isWordChar(nsText.character(at: anchor)), anchor > 0, isWordChar(nsText.character(at: anchor - 1)) {
            anchor -= 1
        }
        guard isWordChar(nsText.character(at: anchor)) else {
            return nil
        }

        var start = anchor
        while start > 0, isWordChar(nsText.character(at: start - 1)) {
            start -= 1
        }

        var end = anchor + 1
        while end < nsText.length, isWordChar(nsText.character(at: end)) {
            end += 1
        }

        return NSRange(location: start, length: end - start)
    }

    // 计算 UTF-16 偏移对应的 0-based (line, column)
    static func lineAndColumn(at offset: Int, in text: String) -> (line: Int, column: Int) {
        let nsText = text as NSString
        let clamped = min(max(offset, 0), nsText.length)
        var line = 0
        var lineStart = 0

        for idx in 0..<clamped {
            if nsText.character(at: idx) == 10 { // '\n'
                line += 1
                lineStart = idx + 1
            }
        }

        return (line, clamped - lineStart)
    }

    // 将 0-based (line, column) 转回 UTF-16 偏移（自动夹紧到该行末尾）
    static func utf16Offset(line targetLine: Int, column: Int, in text: String) -> Int {
        let lines = text.components(separatedBy: "\n")
        let safeLine = min(max(targetLine, 0), max(0, lines.count - 1))
        var offset = 0

        for idx in 0..<safeLine {
            offset += (lines[idx] as NSString).length + 1
        }

        let lineLength = (lines[safeLine] as NSString).length
        return offset + min(max(column, 0), lineLength)
    }

    private static func normalized(_ selections: [NSRange], limit: Int) -> [NSRange] {
        let list = selections.isEmpty ? [NSRange(location: 0, length: 0)] : selections
        return list.map { clamp($0, limit: limit) }.sorted { $0.location < $1.location }
    }

    private static func uniqueLineRanges(in text: NSString, selections: [NSRange]) -> [NSRange] {
        var ranges: [NSRange] = []
        var seenLocations = Set<Int>()

        for sel in normalized(selections, limit: text.length) {
            let lineRange = text.lineRange(for: NSRange(location: sel.location, length: 0))
            if seenLocations.insert(lineRange.location).inserted {
                ranges.append(lineRange)
            }
        }
        return ranges.sorted { $0.location < $1.location }
    }

    private static func leadingWhitespace(in text: NSString, lineRange: NSRange) -> String {
        let content = text.substring(with: lineRange)
        return String(content.prefix(while: { $0 == " " || $0 == "\t" }))
    }

    private static func lineEndWithoutNewline(nsText: NSString, lineRange: NSRange) -> Int {
        var end = lineRange.upperBound
        if end > lineRange.location, nsText.character(at: end - 1) == 10 {
            end -= 1
        }
        return end
    }

    private static func isWordChar(_ ch: unichar) -> Bool {
        guard let scalar = UnicodeScalar(ch) else { return false }
        return CharacterSet.alphanumerics.contains(scalar) || ch == 95 || ch == 36
    }

    private static func isWhitespace(_ ch: unichar) -> Bool {
        ch == 32 || ch == 9 || ch == 10 || ch == 13
    }

    private static func charClass(_ ch: unichar) -> Int {
        if isWordChar(ch) { return 1 }
        if isWhitespace(ch) { return 0 }
        return 2
    }
}
