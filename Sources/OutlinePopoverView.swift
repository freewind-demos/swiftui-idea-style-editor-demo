// OutlinePopoverView.swift
// 文件结构大纲弹窗：支持关键词筛选、符号类型徽章与行号展示、键盘上下键/回车及点击跳转

import SwiftUI

struct OutlinePopoverView: View {
    @ObservedObject var editorState: EditorState
    @State private var filterText: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isFilterFocused: Bool

    private var filteredItems: [OutlineItem] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return editorState.outlineItems
        }
        return editorState.outlineItems.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.kind.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 顶部文件名与快捷键标识
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.indent")
                    .foregroundStyle(.secondary)

                Text(editorState.currentLanguagePlugin.fileName)
                    .font(.headline)

                if let shortcut = editorState.keymapStore.binding(for: .showOutline)?.displayName {
                    Text(shortcut)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                }

                Spacer()

                Button {
                    editorState.closeActiveOverlay()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }

            // 筛选输入框（支持 ↑/↓ 选择与回车跳转）
            TextField("搜索符号名称或类型...", text: $filterText)
                .textFieldStyle(.roundedBorder)
                .focused($isFilterFocused)
                .onChange(of: filterText) { _, _ in
                    selectedIndex = 0
                }
                .onSubmit {
                    commitSelection()
                }

            Divider()

            if filteredItems.isEmpty {
                VStack {
                    Spacer()
                    Text(editorState.outlineItems.isEmpty ? "当前文档暂无大纲符号" : "没有匹配的大纲符号")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(filteredItems.enumerated()), id: \.element.id) { idx, item in
                                outlineRow(item, isSelected: idx == selectedIndex)
                                    .id(item.id)
                                    .onTapGesture {
                                        editorState.selectOutlineItem(item)
                                    }
                            }
                        }
                    }
                    .onChange(of: selectedIndex) { _, newIdx in
                        if filteredItems.indices.contains(newIdx) {
                            proxy.scrollTo(filteredItems[newIdx].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 480, height: 420)
        .onAppear {
            selectedIndex = nearestOutlineIndex()
            isFilterFocused = true
        }
        .onKeyPress(.downArrow) {
            moveSelection(delta: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveSelection(delta: -1)
            return .handled
        }
        .onKeyPress(.return) {
            commitSelection()
            return .handled
        }
        .onKeyPress(.escape) {
            editorState.closeActiveOverlay()
            return .handled
        }
    }

    private func outlineRow(_ item: OutlineItem, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Text(item.kind.badgeLetter)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color(nsColor: item.kind.badgeColor), in: RoundedRectangle(cornerRadius: 4))

            Text(item.name)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(item.kind.rawValue)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)

            Spacer()

            Text(":\(item.line)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.leading, CGFloat(8 + item.depth * 18))
        .padding(.trailing, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func moveSelection(delta: Int) {
        guard !filteredItems.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + filteredItems.count) % filteredItems.count
    }

    private func commitSelection() {
        guard filteredItems.indices.contains(selectedIndex) else { return }
        editorState.selectOutlineItem(filteredItems[selectedIndex])
    }

    // 默认选中距离当前光标最近的前置符号
    private func nearestOutlineIndex() -> Int {
        let items = editorState.outlineItems
        guard !items.isEmpty else { return 0 }
        let offset = editorState.selections.first?.active ?? 0
        var best = 0
        for (idx, item) in items.enumerated() {
            if item.offset <= offset {
                best = idx
            } else {
                break
            }
        }
        return best
    }
}
