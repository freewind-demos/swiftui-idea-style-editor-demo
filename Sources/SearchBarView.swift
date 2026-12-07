// SearchBarView.swift
// 内嵌式查找与替换条，支持实时计数、上下跳转、单条替换与全部替换

import SwiftUI

struct SearchBarView: View {
    @ObservedObject var editorState: EditorState
    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("查找...", text: Binding(
                    get: { editorState.searchQuery },
                    set: { editorState.updateSearchQuery($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    editorState.findNextMatch()
                }

                // 匹配计数器
                Text(matchStatusText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 60, alignment: .leading)

                Button {
                    editorState.findPreviousMatch()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(editorState.searchMatches.isEmpty)

                Button {
                    editorState.findNextMatch()
                } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(editorState.searchMatches.isEmpty)

                Toggle("替换", isOn: $editorState.isReplaceMode)
                    .toggleStyle(.button)

                Spacer()

                Button {
                    editorState.closeSearchBar()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
            }

            if editorState.isReplaceMode {
                HStack(spacing: 8) {
                    TextField("替换为...", text: $editorState.replaceQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)

                    Button("替换") {
                        editorState.replaceCurrentMatch()
                    }
                    .disabled(editorState.activeSearchIndex == nil)

                    Button("全部替换") {
                        editorState.replaceAllMatches()
                    }
                    .disabled(editorState.searchMatches.isEmpty)

                    Spacer()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .onAppear {
            isSearchFieldFocused = true
        }
    }

    // 格式化当前匹配序号 / 总数
    private var matchStatusText: String {
        if editorState.searchQuery.isEmpty {
            return "0 / 0"
        }
        guard !editorState.searchMatches.isEmpty else {
            return "无匹配"
        }
        let current = (editorState.activeSearchIndex ?? 0) + 1
        return "\(current) / \(editorState.searchMatches.count)"
    }
}
