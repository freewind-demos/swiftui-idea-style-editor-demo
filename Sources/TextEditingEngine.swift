// TextEditingEngine.swift
// 纯函数式文本与多光标变换引擎：精确对齐 keyshorts/spec 与 React 版的导航、行编辑、注释、多光标匹配、扩选与搜索规则

import Foundation

enum TextEditingEngine {
    // MARK: - 区间裁剪与选区规范化

    // 将单个整数偏移安全裁剪到 [0, limit]
    static func clampOffset(_ offset: Int, limit: Int) -> Int {
        min(max(offset, 0), max(0, limit))
    }

    // 把越界 NSRange 安全裁剪到文本长度内
    static func clamp(_ range: NSRange, limit: Int) -> NSRange {
        let start = clampOffset(range.location, limit: limit)
        let end = min(max(range.location + range.length, start), max(0, limit))
        return NSRange(location: start, length: end - start)
    }

    // 规范化并合并重叠或重复的多光标选区，保证按起始偏移升序排列
    static func normalizeSelections(_ selections: [SelectionRange], limit: Int) -> [SelectionRange] {
        guard !selections.isEmpty else {
            return [.collapsed(0)]
        }

        let clamped = selections
            .map { SelectionRange(anchor: clampOffset($0.anchor, limit: limit), active: clampOffset($0.active, limit: limit)) }
            .sorted { lhs, rhs in
                let lr = lhs.orderedNSRange
                let rr = rhs.orderedNSRange
                if lr.location != rr.location {
                    return lr.location < rr.location
                }
                return lr.upperBound < rr.upperBound
            }

        var merged: [SelectionRange] = []
        for current in clamped {
            guard let prev = merged.last else {
                merged.append(current)
                continue
            }

            let prevR = prev.orderedNSRange
            let curR = current.orderedNSRange
            let prevEmpty = prevR.length == 0
            let curEmpty = curR.length == 0
            let overlaps: Bool
            if prevEmpty && curEmpty {
                overlaps = prevR.location == curR.location
            } else if prevEmpty || curEmpty {
                overlaps = curR.location >= prevR.location && curR.upperBound <= prevR.upperBound
            } else {
                overlaps = curR.location <= prevR.upperBound
            }

            if overlaps {
                let start = min(prevR.location, curR.location)
                let end = max(prevR.upperBound, curR.upperBound)
                let backward = prev.active < prev.anchor || current.active < current.anchor
                merged[merged.count - 1] = backward
                    ? SelectionRange(anchor: end, active: start)
                    : SelectionRange(anchor: start, active: end)
            } else {
                merged.append(current)
            }
        }

        return merged
    }

    // MARK: - 行边界与坐标换算（UTF-16 偏移）

    // 计算全文每行的起止范围（不含结尾 '\n'）
    static func computeLineBounds(in text: String) -> [NSRange] {
        let nsText = text as NSString
        var bounds: [NSRange] = []
        var lineStart = 0

        for idx in 0..<nsText.length {
            if nsText.character(at: idx) == 10 { // '\n'
                bounds.append(NSRange(location: lineStart, length: idx - lineStart))
                lineStart = idx + 1
            }
        }
        bounds.append(NSRange(location: lineStart, length: nsText.length - lineStart))
        return bounds
    }

    // 计算 UTF-16 偏移对应的 0-based (line, column)
    static func lineAndColumn(at offset: Int, in text: String) -> (line: Int, column: Int) {
        let nsText = text as NSString
        let safe = clampOffset(offset, limit: nsText.length)
        var line = 0
        var lineStart = 0

        for idx in 0..<safe {
            if nsText.character(at: idx) == 10 {
                line += 1
                lineStart = idx + 1
            }
        }

        return (line, safe - lineStart)
    }

    // 将 0-based (line, column) 转回 UTF-16 偏移（自动夹紧到该行末尾）
    static func utf16Offset(line targetLine: Int, column: Int, in text: String) -> Int {
        let bounds = computeLineBounds(in: text)
        let safeLine = clampOffset(targetLine, limit: max(0, bounds.count - 1))
        let bound = bounds[safeLine]
        return bound.location + clampOffset(column, limit: bound.length)
    }

    // MARK: - 光标与词导航（支持跳转选中控制符延伸选区）

    // IDEA Smart Home：若不在行首非空白处，先跳到首个非空白字符；若已在，则跳到第 0 列
    static func moveToLineStart(
        in text: String,
        selections: [SelectionRange],
        extendSelection: Bool = false
    ) -> [SelectionRange] {
        let nsText = text as NSString
        let bounds = computeLineBounds(in: text)

        return normalizeSelections(selections, limit: nsText.length).map { sel in
            let lc = lineAndColumn(at: sel.active, in: text)
            let bound = bounds[lc.line]
            let smartLocation = bound.location + leadingIndentLength(nsText: nsText, lineBound: bound)
            let target = (sel.active == smartLocation) ? bound.location : smartLocation
            return extendSelection
                ? SelectionRange(anchor: sel.anchor, active: target)
                : .collapsed(target)
        }
    }

    // 跳到当前行尾（换行符之前）
    static func moveToLineEnd(
        in text: String,
        selections: [SelectionRange],
        extendSelection: Bool = false
    ) -> [SelectionRange] {
        let nsText = text as NSString
        let bounds = computeLineBounds(in: text)

        return normalizeSelections(selections, limit: nsText.length).map { sel in
            let lc = lineAndColumn(at: sel.active, in: text)
            let target = bounds[lc.line].upperBound
            return extendSelection
                ? SelectionRange(anchor: sel.anchor, active: target)
                : .collapsed(target)
        }
    }

    // 跳到文件头（支持按住选中修饰键延伸当前选区）
    static func moveToFileStart(
        in text: String,
        selections: [SelectionRange],
        extendSelection: Bool = false
    ) -> [SelectionRange] {
        guard extendSelection else {
            return [.collapsed(0)]
        }
        let norm = normalizeSelections(selections, limit: (text as NSString).length)
        let anchor = norm.first?.anchor ?? 0
        return [SelectionRange(anchor: anchor, active: 0)]
    }

    // 跳到文件尾（支持按住选中修饰键延伸当前选区）
    static func moveToFileEnd(
        in text: String,
        selections: [SelectionRange],
        extendSelection: Bool = false
    ) -> [SelectionRange] {
        let length = (text as NSString).length
        guard extendSelection else {
            return [.collapsed(length)]
        }
        let norm = normalizeSelections(selections, limit: length)
        let anchor = norm.last?.anchor ?? 0
        return [SelectionRange(anchor: anchor, active: length)]
    }

    // 向前跳一个词
    static func moveWordLeft(
        in text: String,
        selections: [SelectionRange],
        extendSelection: Bool = false
    ) -> [SelectionRange] {
        let nsText = text as NSString
        return normalizeSelections(selections, limit: nsText.length).map { sel in
            let next = stepWordLeft(nsText: nsText, offset: sel.active)
            return extendSelection
                ? SelectionRange(anchor: sel.anchor, active: next)
                : .collapsed(next)
        }
    }

    // 向后跳一个词
    static func moveWordRight(
        in text: String,
        selections: [SelectionRange],
        extendSelection: Bool = false
    ) -> [SelectionRange] {
        let nsText = text as NSString
        return normalizeSelections(selections, limit: nsText.length).map { sel in
            let next = stepWordRight(nsText: nsText, offset: sel.active)
            return extendSelection
                ? SelectionRange(anchor: sel.anchor, active: next)
                : .collapsed(next)
        }
    }

    // 跳转到指定 1-based 行[:列]；未传列号时落在目标行首个非空白字符（对齐 keyshorts/spec）
    static func gotoLine(in text: String, line line1Based: Int, column column1Based: Int? = nil) -> [SelectionRange] {
        let nsText = text as NSString
        let bounds = computeLineBounds(in: text)
        let targetIdx = clampOffset(line1Based - 1, limit: max(0, bounds.count - 1))
        let bound = bounds[targetIdx]

        if let column1Based {
            let col0 = max(0, column1Based - 1)
            let offset = bound.location + clampOffset(col0, limit: bound.length)
            return [.collapsed(offset)]
        }

        let smartOffset = bound.location + leadingIndentLength(nsText: nsText, lineBound: bound)
        return [.collapsed(smartOffset)]
    }

    // MARK: - 行编辑操作（支持多光标，对齐 documentOps.ts）

    // 删除光标所在整行（支持多光标，同行的多个光标只删一次）
    static func deleteLines(in text: String, selections: [SelectionRange]) -> TextEditResult {
        let nsText = text as NSString
        var lines = text.components(separatedBy: "\n")
        let norm = normalizeSelections(selections, limit: nsText.length)
        let targetLines = uniqueSelectedLines(in: text, selections: norm)
        let primaryCol = lineAndColumn(at: norm[0].active, in: text).column

        for lineIdx in targetLines.reversed() {
            if lines.count == 1 {
                lines[0] = ""
            } else {
                lines.remove(at: lineIdx)
            }
        }

        let newText = lines.joined(separator: "\n")
        var removedBefore = 0
        let nextSelections = targetLines.map { origLine -> SelectionRange in
            let adjustedLine = min(origLine - removedBefore, max(0, lines.count - 1))
            removedBefore += 1
            return .collapsed(utf16Offset(line: adjustedLine, column: primaryCol, in: newText))
        }

        return TextEditResult(
            text: newText,
            selections: normalizeSelections(nextSelections, limit: (newText as NSString).length)
        )
    }

    // MARK: - IDEA 风格剪贴板：无选区时按行复制/剪切（对齐 keyshorts/spec 与 React 版）

    // 去重后的目标行号（升序），供状态栏提示与整行剪切复用
    static func selectedLineNumbers(in text: String, selections: [SelectionRange]) -> [Int] {
        uniqueSelectedLines(in: text, selections: selections)
    }

    // 生成写入系统剪贴板的文本：有非空选区时按文档序以 '\n' 拼接各选区内容，全为折叠光标时按行号升序去重整行拼接并补末尾换行
    static func extractSelectedText(in text: String, selections: [SelectionRange]) -> String {
        let nsText = text as NSString
        let norm = normalizeSelections(selections, limit: nsText.length)
        let nonEmpty = norm.filter { !$0.isCollapsed }

        if nonEmpty.isEmpty {
            // 空文档没有可复制的行内容，按 IDEA 惯例写入空串
            guard nsText.length > 0 else {
                return ""
            }

            let bounds = computeLineBounds(in: text)
            let lineTexts = uniqueSelectedLines(in: text, selections: norm).map { lineIdx in
                nsText.substring(with: bounds[lineIdx])
            }
            return lineTexts.joined(separator: "\n") + "\n"
        }

        return nonEmpty
            .map { nsText.substring(with: clamp($0.orderedNSRange, limit: nsText.length)) }
            .joined(separator: "\n")
    }

    // 剪切选区：先按复制规则得到剪贴板文本；全部为折叠光标时等价删整行，存在选区时只删非空选区并让折叠光标原地保留
    static func cutSelections(
        in text: String,
        selections: [SelectionRange]
    ) -> (clipboardText: String, result: TextEditResult) {
        let nsText = text as NSString
        let norm = normalizeSelections(selections, limit: nsText.length)
        let clipboardText = extractSelectedText(in: text, selections: norm)

        // 无选区：复用删行语义（单行清空、光标尽量保列、同行只删一次）
        if norm.allSatisfy({ $0.isCollapsed }) {
            return (clipboardText, deleteLines(in: text, selections: norm))
        }

        // 有选区：顺序扫描保留未选中的片段，每处理完一个选区就在其后落一个折叠光标
        var nextText = ""
        var consumed = 0
        var nextSelections: [SelectionRange] = []

        for sel in norm {
            let range = clamp(sel.orderedNSRange, limit: nsText.length)
            let start = max(range.location, consumed)
            if start > consumed {
                nextText += nsText.substring(with: NSRange(location: consumed, length: start - consumed))
            }
            nextSelections.append(.collapsed((nextText as NSString).length))
            consumed = max(consumed, range.upperBound)
        }

        if consumed < nsText.length {
            nextText += nsText.substring(from: consumed)
        }

        return (
            clipboardText,
            TextEditResult(
                text: nextText,
                selections: normalizeSelections(nextSelections, limit: (nextText as NSString).length)
            )
        )
    }

    // 复制当前行到下一行（保留光标在复制行的相对列偏移）
    static func duplicateLines(in text: String, selections: [SelectionRange]) -> TextEditResult {
        let nsText = text as NSString
        var lines = text.components(separatedBy: "\n")
        let norm = normalizeSelections(selections, limit: nsText.length)
        let targetLines = uniqueSelectedLines(in: text, selections: norm)
        var insertedCount = 0
        var nextCarets: [(line: Int, column: Int)] = []

        for origLine in targetLines {
            let currentIdx = origLine + insertedCount
            let matching = norm.first { lineAndColumn(at: $0.active, in: text).line == origLine }
            let col = matching.map { lineAndColumn(at: $0.active, in: text).column } ?? 0
            lines.insert(lines[currentIdx], at: currentIdx + 1)
            insertedCount += 1
            nextCarets.append((currentIdx + 1, col))
        }

        let newText = lines.joined(separator: "\n")
        let nextSelections = nextCarets.map {
            SelectionRange.collapsed(utf16Offset(line: $0.line, column: $0.column, in: newText))
        }
        return TextEditResult(
            text: newText,
            selections: normalizeSelections(nextSelections, limit: (newText as NSString).length)
        )
    }

    // 在光标处把当前行拆成两行，光标保留在原位置不变（IDEA Split Line 语义）
    static func splitLines(in text: String, selections: [SelectionRange]) -> TextEditResult {
        let nsText = text as NSString
        let norm = normalizeSelections(selections, limit: nsText.length)
        let bounds = computeLineBounds(in: text)
        let result = NSMutableString()
        var cursorPos = 0
        var newCarets: [Int] = []

        for sel in norm {
            let ordered = sel.orderedNSRange
            let line = lineAndColumn(at: ordered.location, in: text).line
            let indent = leadingIndentString(nsText: nsText, lineBound: bounds[line])
            if ordered.location > cursorPos {
                result.append(nsText.substring(with: NSRange(location: cursorPos, length: ordered.location - cursorPos)))
            }
            newCarets.append(result.length)
            result.append("\n" + indent)
            cursorPos = ordered.upperBound
        }

        if cursorPos < nsText.length {
            result.append(nsText.substring(from: cursorPos))
        }

        return TextEditResult(
            text: result as String,
            selections: newCarets.map(SelectionRange.collapsed)
        )
    }

    // 合并当前行与下一行，自动折叠多余前导空白为一个空格
    static func joinLines(in text: String, selections: [SelectionRange]) -> TextEditResult {
        let nsText = text as NSString
        var lines = text.components(separatedBy: "\n")
        let norm = normalizeSelections(selections, limit: nsText.length)
        let targetLines = uniqueSelectedLines(in: text, selections: norm)
        var newCarets: [(line: Int, column: Int)] = []
        var mergedCount = 0

        for origLine in targetLines {
            let idx = origLine - mergedCount
            if idx < 0 || idx >= lines.count - 1 {
                let safeIdx = max(0, min(idx, lines.count - 1))
                newCarets.append((safeIdx, (lines[safeIdx] as NSString).length))
                continue
            }

            let first = lines[idx].replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
            let second = String(lines[idx + 1].drop(while: { $0 == " " || $0 == "\t" }))
            let separator = (!first.isEmpty && !second.isEmpty) ? " " : ""
            let caretCol = (first as NSString).length
            lines.replaceSubrange(idx...(idx + 1), with: [first + separator + second])
            mergedCount += 1
            newCarets.append((idx, caretCol))
        }

        let newText = lines.joined(separator: "\n")
        let nextSelections = newCarets.map {
            SelectionRange.collapsed(utf16Offset(line: $0.line, column: $0.column, in: newText))
        }
        return TextEditResult(
            text: newText,
            selections: normalizeSelections(nextSelections, limit: (newText as NSString).length)
        )
    }

    // 在当前行下方插入带同等缩进的新行，并把光标移入新行缩进末尾
    static func insertLineBelow(in text: String, selections: [SelectionRange]) -> TextEditResult {
        let nsText = text as NSString
        var lines = text.components(separatedBy: "\n")
        let norm = normalizeSelections(selections, limit: nsText.length)
        let targetLines = uniqueSelectedLines(in: text, selections: norm)
        var inserted = 0
        var nextCarets: [(line: Int, column: Int)] = []

        for origLine in targetLines {
            let idx = origLine + inserted
            let indent = String(lines[idx].prefix(while: { $0 == " " || $0 == "\t" }))
            lines.insert(indent, at: idx + 1)
            inserted += 1
            nextCarets.append((idx + 1, (indent as NSString).length))
        }

        let newText = lines.joined(separator: "\n")
        let nextSelections = nextCarets.map {
            SelectionRange.collapsed(utf16Offset(line: $0.line, column: $0.column, in: newText))
        }
        return TextEditResult(
            text: newText,
            selections: normalizeSelections(nextSelections, limit: (newText as NSString).length)
        )
    }

    // 在当前行上方插入带同等缩进的新行，并把光标移入新行缩进末尾
    static func insertLineAbove(in text: String, selections: [SelectionRange]) -> TextEditResult {
        let nsText = text as NSString
        var lines = text.components(separatedBy: "\n")
        let norm = normalizeSelections(selections, limit: nsText.length)
        let targetLines = uniqueSelectedLines(in: text, selections: norm)
        var inserted = 0
        var nextCarets: [(line: Int, column: Int)] = []

        for origLine in targetLines {
            let idx = origLine + inserted
            let indent = String(lines[idx].prefix(while: { $0 == " " || $0 == "\t" }))
            lines.insert(indent, at: idx)
            inserted += 1
            nextCarets.append((idx, (indent as NSString).length))
        }

        let newText = lines.joined(separator: "\n")
        let nextSelections = nextCarets.map {
            SelectionRange.collapsed(utf16Offset(line: $0.line, column: $0.column, in: newText))
        }
        return TextEditResult(
            text: newText,
            selections: normalizeSelections(nextSelections, limit: (newText as NSString).length)
        )
    }

    // 向上或向下移动/交换当前光标所在行或选区覆盖的行块
    static func moveLines(
        direction: CaretExtendDirection,
        in text: String,
        selections: [SelectionRange]
    ) -> TextEditResult {
        let nsText = text as NSString
        var lines = text.components(separatedBy: "\n")
        let norm = normalizeSelections(selections, limit: nsText.length)
        guard lines.count > 1 else {
            return TextEditResult(text: text, selections: norm)
        }

        let selectedLines = uniqueSelectedLines(in: text, selections: norm)
        guard let startLine = selectedLines.first, let endLine = selectedLines.last else {
            return TextEditResult(text: text, selections: norm)
        }

        let lineDelta: Int
        switch direction {
        case .up:
            guard startLine > 0 else {
                return TextEditResult(text: text, selections: norm)
            }
            let moving = Array(lines[startLine...endLine])
            lines.removeSubrange(startLine...endLine)
            lines.insert(contentsOf: moving, at: startLine - 1)
            lineDelta = -1
        case .down:
            guard endLine < lines.count - 1 else {
                return TextEditResult(text: text, selections: norm)
            }
            let moving = Array(lines[startLine...endLine])
            lines.removeSubrange(startLine...endLine)
            lines.insert(contentsOf: moving, at: startLine + 1)
            lineDelta = 1
        }

        let newText = lines.joined(separator: "\n")
        let nextSelections = norm.map { sel -> SelectionRange in
            let anchorLC = lineAndColumn(at: sel.anchor, in: text)
            let activeLC = lineAndColumn(at: sel.active, in: text)
            return SelectionRange(
                anchor: utf16Offset(line: anchorLC.line + lineDelta, column: anchorLC.column, in: newText),
                active: utf16Offset(line: activeLC.line + lineDelta, column: activeLC.column, in: newText)
            )
        }

        return TextEditResult(
            text: newText,
            selections: normalizeSelections(nextSelections, limit: (newText as NSString).length)
        )
    }

    // 切换行注释（支持 // 或 # 前缀）：若非空行全部已注释则取消，否则统一在最小共同缩进处添加注释
    static func toggleLineComments(
        in text: String,
        selections: [SelectionRange],
        commentPrefix: String?
    ) -> TextEditResult {
        let nsText = text as NSString
        let norm = normalizeSelections(selections, limit: nsText.length)
        guard let commentPrefix, !commentPrefix.isEmpty else {
            return TextEditResult(text: text, selections: norm)
        }

        var lines = text.components(separatedBy: "\n")
        let targetLines = uniqueSelectedLines(in: text, selections: norm)
        let nonEmptyLines = targetLines.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        let checkLines = nonEmptyLines.isEmpty ? targetLines : nonEmptyLines
        let markerWithSpace = "\(commentPrefix) "

        let allCommented = checkLines.allSatisfy { idx in
            let trimmedStart = String(lines[idx].drop(while: { $0 == " " || $0 == "\t" }))
            return trimmedStart.hasPrefix(commentPrefix)
        }

        var lineAdjustments: [Int: (colThreshold: Int, delta: Int)] = [:]

        if allCommented {
            for idx in checkLines {
                let line = lines[idx]
                let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                let indentLen = (indent as NSString).length
                let rest = String(line.dropFirst(indent.count))
                let removeString = rest.hasPrefix(markerWithSpace) ? markerWithSpace : commentPrefix
                let removeUTF16 = (removeString as NSString).length
                lines[idx] = indent + String(rest.dropFirst(removeString.count))
                lineAdjustments[idx] = (indentLen, -removeUTF16)
            }
        } else {
            var minIndent = Int.max
            for idx in checkLines {
                let indentLen = (String(lines[idx].prefix(while: { $0 == " " || $0 == "\t" })) as NSString).length
                minIndent = min(minIndent, indentLen)
            }
            if minIndent == Int.max { minIndent = 0 }

            let markerUTF16 = (markerWithSpace as NSString).length
            for idx in targetLines {
                let nsLine = lines[idx] as NSString
                if nsLine.length < minIndent {
                    let padCount = minIndent - nsLine.length
                    let pad = String(repeating: " ", count: padCount)
                    lines[idx] = (nsLine as String) + pad + markerWithSpace
                    lineAdjustments[idx] = (minIndent, padCount + markerUTF16)
                } else {
                    let prefix = nsLine.substring(to: minIndent)
                    let suffix = nsLine.substring(from: minIndent)
                    lines[idx] = prefix + markerWithSpace + suffix
                    lineAdjustments[idx] = (minIndent, markerUTF16)
                }
            }
        }

        let newText = lines.joined(separator: "\n")
        func adjustOffset(_ offset: Int) -> Int {
            let lc = lineAndColumn(at: offset, in: text)
            guard let adj = lineAdjustments[lc.line] else {
                return utf16Offset(line: lc.line, column: lc.column, in: newText)
            }
            let nextCol: Int
            if adj.delta > 0 {
                nextCol = lc.column >= adj.colThreshold ? lc.column + adj.delta : lc.column
            } else {
                nextCol = lc.column > adj.colThreshold ? max(adj.colThreshold, lc.column + adj.delta) : lc.column
            }
            return utf16Offset(line: lc.line, column: nextCol, in: newText)
        }

        let nextSelections = norm.map { sel in
            SelectionRange(anchor: adjustOffset(sel.anchor), active: adjustOffset(sel.active))
        }

        return TextEditResult(
            text: newText,
            selections: normalizeSelections(nextSelections, limit: (newText as NSString).length)
        )
    }

    // MARK: - IDEA 风格多光标：可逆列光标与匹配项选择

    // 向下或向上增减列光标：若反向触发则收缩 headLine，否则延伸 headLine
    static func updateColumnCarets(
        direction: CaretExtendDirection,
        in text: String,
        currentSelections: [SelectionRange],
        anchorState: ColumnCaretAnchor?
    ) -> (selections: [SelectionRange], nextAnchor: ColumnCaretAnchor) {
        let bounds = computeLineBounds(in: text)
        let primary = currentSelections.first ?? .collapsed(0)
        let primaryLC = lineAndColumn(at: primary.active, in: text)

        var anchor = anchorState ?? ColumnCaretAnchor(
            anchorLine: primaryLC.line,
            headLine: primaryLC.line,
            column: primaryLC.column
        )

        switch direction {
        case .down:
            if anchor.headLine < max(0, bounds.count - 1) {
                anchor.headLine += 1
            }
        case .up:
            if anchor.headLine > 0 {
                anchor.headLine -= 1
            }
        }

        let lower = min(anchor.anchorLine, anchor.headLine)
        let upper = max(anchor.anchorLine, anchor.headLine)
        let selections = (lower...upper).map { lineIdx -> SelectionRange in
            SelectionRange.collapsed(utf16Offset(line: lineIdx, column: anchor.column, in: text))
        }

        return (selections, anchor)
    }

    // 多光标选中下一个相同匹配（无选区时先选中当前光标所在单词）
    static func selectNextOccurrence(in text: String, selections: [SelectionRange]) -> [SelectionRange] {
        let nsText = text as NSString
        let norm = normalizeSelections(selections, limit: nsText.length)
        let first = norm[0]
        let firstRange = first.orderedNSRange

        // 仅有单折叠光标时，首次按下优先选中光标所在单词
        if norm.count == 1 && firstRange.length == 0 {
            if let word = wordRange(at: firstRange.location, in: text) {
                return [.forward(word)]
            }
            return norm
        }

        guard let seed = norm.first(where: { !$0.isCollapsed }) else {
            return norm
        }
        let seedRange = seed.orderedNSRange
        let needle = nsText.substring(with: seedRange)
        guard !needle.isEmpty else {
            return norm
        }

        let matches = searchRanges(query: needle, in: text, caseSensitive: true, wholeWord: false)
        guard !matches.isEmpty else {
            return norm
        }

        let existingKeys = Set(norm.map { sel -> String in
            let r = sel.orderedNSRange
            return "\(r.location):\(r.upperBound)"
        })

        let lastUpper = norm[norm.count - 1].orderedNSRange.upperBound
        let candidates = matches.filter { $0.location >= lastUpper } + matches.filter { $0.location < lastUpper }
        guard let nextMatch = candidates.first(where: { !existingKeys.contains("\($0.location):\($0.upperBound)") }) else {
            return norm
        }

        return normalizeSelections(norm + [.forward(nextMatch)], limit: nsText.length)
    }

    // 多光标选中全文中与当前选区或单词相同的全部匹配项
    static func selectAllOccurrences(in text: String, selections: [SelectionRange]) -> [SelectionRange] {
        let nsText = text as NSString
        let norm = normalizeSelections(selections, limit: nsText.length)
        let primary = norm[0]
        let ordered = primary.orderedNSRange

        let needle: String
        if ordered.length > 0 {
            needle = nsText.substring(with: ordered)
        } else if let word = wordRange(at: ordered.location, in: text) {
            needle = nsText.substring(with: word)
        } else {
            return norm
        }

        guard !needle.isEmpty else {
            return norm
        }

        let matches = searchRanges(query: needle, in: text, caseSensitive: true, wholeWord: false)
        guard !matches.isEmpty else {
            return norm
        }

        return normalizeSelections(matches.map(SelectionRange.forward), limit: nsText.length)
    }

    // MARK: - 搜索、全篇高亮与公共扩选/括号底层辅助

    // 查找当前选区（或所在单词）在文中的全部出现位置（至少出现 2 次才高亮）
    static func occurrenceRanges(for selection: SelectionRange, in text: String) -> [NSRange] {
        let nsText = text as NSString
        let ordered = selection.orderedNSRange
        let targetRange: NSRange

        if ordered.length > 0 {
            targetRange = clamp(ordered, limit: nsText.length)
        } else if let word = wordRange(at: ordered.location, in: text) {
            targetRange = word
        } else {
            return []
        }

        guard targetRange.length > 0 else {
            return []
        }

        let needle = nsText.substring(with: targetRange)
        guard !needle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !needle.contains("\n")
        else {
            return []
        }

        let matches = searchRanges(query: needle, in: text, caseSensitive: true, wholeWord: false)
        return matches.count >= 2 ? matches : []
    }

    // 全文搜索（支持区分大小写与全词匹配）
    static func searchRanges(
        query: String,
        in text: String,
        caseSensitive: Bool = true,
        wholeWord: Bool = false
    ) -> [NSRange] {
        guard !query.isEmpty else {
            return []
        }

        let nsText = text as NSString
        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var results: [NSRange] = []
        var searchStart = 0

        while searchStart < nsText.length {
            let area = NSRange(location: searchStart, length: nsText.length - searchStart)
            let found = nsText.range(of: query, options: options, range: area)
            if found.location == NSNotFound {
                break
            }
            if !wholeWord || isWholeWordMatch(found, in: nsText) {
                results.append(found)
            }
            searchStart = found.location + max(1, found.length)
        }

        return results
    }

    // 判断命中范围前后是否为词边界
    private static func isWholeWordMatch(_ range: NSRange, in nsText: NSString) -> Bool {
        if range.location > 0, isWordChar(nsText.character(at: range.location - 1)) {
            return false
        }
        let upper = range.upperBound
        if upper < nsText.length, isWordChar(nsText.character(at: upper)) {
            return false
        }
        return true
    }

    // 查找指定 UTF-16 偏移所在的标识符/单词范围
    static func wordRange(at location: Int, in text: String) -> NSRange? {
        let nsText = text as NSString
        guard nsText.length > 0 else {
            return nil
        }

        let clamped = clampOffset(location, limit: nsText.length)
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

    // 收集纯文本与通用结构层次的扩选候选，并剔除与跨行 AST/括号块部分交叉的行级候选
    static func collectTextHierarchyRanges(
        for selection: SelectionRange,
        in text: String,
        structuralRanges: [NSRange] = []
    ) -> [NSRange] {
        let nsText = text as NSString
        let ordered = clamp(selection.orderedNSRange, limit: nsText.length)
        var candidates: [NSRange] = []

        if ordered.length == 0, let word = wordRange(at: ordered.location, in: text) {
            candidates.append(word)
        }

        // 判断行级候选是否与任意跨边界结构区间发生部分交叉，避免半截标题行/尾括号行抢占 {} 内部或 AST 节点
        func crossesBoundary(_ lineRange: NSRange) -> Bool {
            let ls = lineRange.location
            let le = lineRange.upperBound
            return structuralRanges.contains { sRange in
                let s = sRange.location
                let e = sRange.upperBound
                return (s >= ls && s < le && e > le) || (s < ls && e > ls && e <= le)
            }
        }

        let bounds = computeLineBounds(in: text)
        let line = lineAndColumn(at: ordered.location, in: text).line
        if bounds.indices.contains(line) {
            let lineBound = bounds[line]
            let indentLen = leadingIndentLength(nsText: nsText, lineBound: lineBound)
            if indentLen < lineBound.length {
                let trimmedLine = NSRange(location: lineBound.location + indentLen, length: lineBound.length - indentLen)
                if !crossesBoundary(trimmedLine) {
                    candidates.append(trimmedLine)
                }
            }
            if lineBound.length > 0, !crossesBoundary(lineBound) {
                candidates.append(lineBound)
            }

            // 连续非空行组成自然段落层
            let currentTrimmed = nsText.substring(with: lineBound).trimmingCharacters(in: .whitespaces)
            if !currentTrimmed.isEmpty {
                var pStart = line
                while pStart > 0 && !nsText.substring(with: bounds[pStart - 1]).trimmingCharacters(in: .whitespaces).isEmpty {
                    pStart -= 1
                }
                var pEnd = line
                while pEnd < bounds.count - 1 && !nsText.substring(with: bounds[pEnd + 1]).trimmingCharacters(in: .whitespaces).isEmpty {
                    pEnd += 1
                }
                let paraStart = bounds[pStart].location
                let paraEnd = bounds[pEnd].upperBound
                if paraEnd > paraStart {
                    let paraRange = NSRange(location: paraStart, length: paraEnd - paraStart)
                    if !crossesBoundary(paraRange) {
                        candidates.append(paraRange)
                    }
                }
            }
        }

        if nsText.length > 0 {
            candidates.append(NSRange(location: 0, length: nsText.length))
        }

        return candidates
    }

    // 扫描源码中的通用括号对区间（跳过非代码区间），用于扩选时增加括号内外两层
    static func collectBracketPairRanges(in text: String, ignoring nonCodeRanges: [NSRange]) -> [NSRange] {
        let nsText = text as NSString
        var ranges: [NSRange] = []
        var stack: [(ch: unichar, start: Int)] = []

        for idx in 0..<nsText.length {
            if isOffset(idx, inside: nonCodeRanges) {
                continue
            }
            let ch = nsText.character(at: idx)
            if ch == 40 || ch == 91 || ch == 123 { // ( [ {
                stack.append((ch, idx))
            } else if ch == 41 || ch == 93 || ch == 125 { // ) ] }
                let expected: unichar = ch == 41 ? 40 : (ch == 93 ? 91 : 123)
                if let matchIdx = stack.lastIndex(where: { $0.ch == expected }) {
                    let openStart = stack[matchIdx].start
                    stack.removeSubrange(matchIdx..<stack.count)
                    ranges.append(NSRange(location: openStart, length: idx - openStart + 1))
                    if idx > openStart + 1 {
                        ranges.append(NSRange(location: openStart + 1, length: idx - openStart - 1))
                    }
                }
            }
        }

        return ranges
    }

    // 从候选区间中挑选严格覆盖且大于当前选区的最小区间（保留选区方向）
    static func pickExpandedCandidate(
        from selection: SelectionRange,
        candidates: [NSRange],
        textLength: Int
    ) -> SelectionRange {
        let ordered = clamp(selection.orderedNSRange, limit: textLength)
        let curUpper = ordered.upperBound

        let strictlyLarger = candidates
            .map { clamp($0, limit: textLength) }
            .filter { cand in
                cand.location <= ordered.location &&
                cand.upperBound >= curUpper &&
                cand.length > ordered.length &&
                (cand.location < ordered.location || cand.upperBound > curUpper)
            }
            .sorted { lhs, rhs in
                if lhs.length == rhs.length {
                    return lhs.location > rhs.location
                }
                return lhs.length < rhs.length
            }

        guard let best = strictlyLarger.first else {
            return selection
        }

        return selection.active < selection.anchor
            ? SelectionRange(anchor: best.upperBound, active: best.location)
            : SelectionRange(anchor: best.location, active: best.upperBound)
    }

    // 跳过非代码区间，从光标左侧寻找最近未闭合的外层左括号 ({ / [ / ()
    static func findEnclosingOpenBracket(
        from offset: Int,
        in text: String,
        ignoring nonCodeRanges: [NSRange]
    ) -> Int? {
        let nsText = text as NSString
        var depthRound = 0
        var depthSquare = 0
        var depthCurly = 0
        var index = clampOffset(offset, limit: nsText.length) - 1

        while index >= 0 {
            if isOffset(index, inside: nonCodeRanges) {
                index -= 1
                continue
            }

            switch nsText.character(at: index) {
            case 41: depthRound += 1
            case 40:
                if depthRound == 0 { return index }
                depthRound -= 1
            case 93: depthSquare += 1
            case 91:
                if depthSquare == 0 { return index }
                depthSquare -= 1
            case 125: depthCurly += 1
            case 123:
                if depthCurly == 0 { return index }
                depthCurly -= 1
            default:
                break
            }
            index -= 1
        }
        return nil
    }

    // 检测光标位置或左侧一格的括号并找到配对括号偏移（跳过非代码区间）
    static func findMatchingBracket(
        around offset: Int,
        in text: String,
        ignoring nonCodeRanges: [NSRange]
    ) -> BracketMatchInfo? {
        let nsText = text as NSString
        guard nsText.length > 0 else {
            return nil
        }

        let candidates = [offset, offset - 1].filter { $0 >= 0 && $0 < nsText.length }
        for pos in candidates {
            if isOffset(pos, inside: nonCodeRanges) {
                continue
            }

            let ch = nsText.character(at: pos)
            if let pair = bracketPair(forOpen: ch) {
                if let closePos = scanMatchingBracket(from: pos, step: 1, open: pair.open, close: pair.close, isOpenStart: true, in: nsText, ignoring: nonCodeRanges) {
                    return BracketMatchInfo(openLocation: pos, closeLocation: closePos, targetLocation: closePos)
                }
            } else if let pair = bracketPair(forClose: ch) {
                if let openPos = scanMatchingBracket(from: pos, step: -1, open: pair.open, close: pair.close, isOpenStart: false, in: nsText, ignoring: nonCodeRanges) {
                    return BracketMatchInfo(openLocation: openPos, closeLocation: pos, targetLocation: openPos)
                }
            }
        }
        return nil
    }

    // MARK: - 私有底层工具

    private static func uniqueSelectedLines(in text: String, selections: [SelectionRange]) -> [Int] {
        let nsText = text as NSString
        let bounds = computeLineBounds(in: text)
        var lineSet = Set<Int>()

        for sel in normalizeSelections(selections, limit: nsText.length) {
            let ordered = sel.orderedNSRange
            let startLine = lineAndColumn(at: ordered.location, in: text).line
            var endLine = lineAndColumn(at: ordered.upperBound, in: text).line
            if ordered.length > 0, bounds.indices.contains(endLine), ordered.upperBound == bounds[endLine].location {
                endLine = max(startLine, endLine - 1)
            }
            for lineIdx in startLine...max(startLine, endLine) {
                lineSet.insert(lineIdx)
            }
        }

        return lineSet.sorted()
    }

    private static func leadingIndentLength(nsText: NSString, lineBound: NSRange) -> Int {
        var pos = lineBound.location
        let upper = lineBound.upperBound
        while pos < upper {
            let ch = nsText.character(at: pos)
            if ch != 32 && ch != 9 {
                break
            }
            pos += 1
        }
        return pos - lineBound.location
    }

    private static func leadingIndentString(nsText: NSString, lineBound: NSRange) -> String {
        let len = leadingIndentLength(nsText: nsText, lineBound: lineBound)
        return nsText.substring(with: NSRange(location: lineBound.location, length: len))
    }

    private static func stepWordLeft(nsText: NSString, offset: Int) -> Int {
        var pos = clampOffset(offset, limit: nsText.length)
        while pos > 0, isWhitespace(nsText.character(at: pos - 1)) {
            pos -= 1
        }
        if pos > 0 {
            let firstClass = charClass(nsText.character(at: pos - 1))
            while pos > 0, charClass(nsText.character(at: pos - 1)) == firstClass {
                pos -= 1
            }
        }
        return pos
    }

    private static func stepWordRight(nsText: NSString, offset: Int) -> Int {
        var pos = clampOffset(offset, limit: nsText.length)
        while pos < nsText.length, isWhitespace(nsText.character(at: pos)) {
            pos += 1
        }
        if pos < nsText.length {
            let firstClass = charClass(nsText.character(at: pos))
            while pos < nsText.length, charClass(nsText.character(at: pos)) == firstClass {
                pos += 1
            }
        }
        return pos
    }

    private static func isOffset(_ offset: Int, inside ranges: [NSRange]) -> Bool {
        ranges.contains { offset >= $0.location && offset < $0.upperBound }
    }

    private static func bracketPair(forOpen ch: unichar) -> (open: unichar, close: unichar)? {
        switch ch {
        case 40: (40, 41)
        case 91: (91, 93)
        case 123: (123, 125)
        default: nil
        }
    }

    private static func bracketPair(forClose ch: unichar) -> (open: unichar, close: unichar)? {
        switch ch {
        case 41: (40, 41)
        case 93: (91, 93)
        case 125: (123, 125)
        default: nil
        }
    }

    private static func scanMatchingBracket(
        from start: Int,
        step: Int,
        open: unichar,
        close: unichar,
        isOpenStart: Bool,
        in text: NSString,
        ignoring: [NSRange]
    ) -> Int? {
        var depth = 0
        var idx = start
        while idx >= 0 && idx < text.length {
            if !isOffset(idx, inside: ignoring) {
                let ch = text.character(at: idx)
                if ch == (isOpenStart ? open : close) {
                    depth += 1
                } else if ch == (isOpenStart ? close : open) {
                    depth -= 1
                    if depth == 0 {
                        return idx
                    }
                }
            }
            idx += step
        }
        return nil
    }

    private static func isWordChar(_ ch: unichar) -> Bool {
        if (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95 || ch == 36 {
            return true
        }
        // 支持常见中文汉字作为完整词边界，优化中文字符串与纯文本下的选词体验
        return ch >= 0x4E00 && ch <= 0x9FFF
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
