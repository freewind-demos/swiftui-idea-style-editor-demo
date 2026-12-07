// SearchBarView.swift
// 内嵌式查找与替换条：支持区分大小写（Aa）、全词匹配（W）、实时计数、上下跳转、单条替换、全部替换与 Esc 关闭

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
                .frame(width: 220)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    editorState.findNextMatch()
                }

                // 区分大小写与全词匹配开关
                Toggle(isOn: Binding(
                    get: { editorState.isCaseSensitive },
                    set: { _ in editorState.toggleCaseSensitive() }
                )) {
                    Text("Aa")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .toggleStyle(.button)
                .help("区分大小写")

                Toggle(isOn: Binding(
                    get: { editorState.isWholeWord },
                    set: { _ in editorState.toggleWholeWord() }
                )) {
                    Text("W")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .toggleStyle(.button)
                .help("全词匹配")

                // 匹配计数器
                Text(matchStatusText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 62, alignment: .leading)

                Button {
                    editorState.findPreviousMatch()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(editorState.searchMatches.isEmpty)
                .help("上一个匹配")

                Button {
                    editorState.findNextMatch()
                } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(editorState.searchMatches.isEmpty)
                .help("下一个匹配")

                Toggle("替换", isOn: $editorState.isReplaceMode)
                    .toggleStyle(.button)

                Spacer()

                Button {
                    editorState.closeSearchBar()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("关闭查找栏 (Esc)")
            }

            if editorState.isReplaceMode {
                HStack(spacing: 8) {
                    TextField("替换为...", text: $editorState.replaceQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onSubmit {
                            editorState.replaceCurrentMatch()
                        }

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
