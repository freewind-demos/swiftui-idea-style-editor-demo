// ContentView.swift
// 主界面：极简顶部状态操作栏 + 内嵌查找替换条 + 全尺寸 STTextView 编辑器 + 右侧紧凑快捷键速览

import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var editorState: EditorState
    @ObservedObject var keymapStore: KeymapStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topBar

            if editorState.isSearchBarVisible {
                SearchBarView(editorState: editorState)
            }

            HStack(alignment: .top, spacing: 12) {
                IdeaEditorView(editorState: editorState)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(.quaternary, lineWidth: 1)
                    }

                quickKeymapSidebar
            }
        }
        .padding(14)
        .background(ShortcutMonitorView().frame(width: 0, height: 0))
        .sheet(isPresented: $editorState.isKeymapSheetPresented) {
            KeymapSettingsView(editorState: editorState, keymapStore: keymapStore)
        }
    }

    // 顶部栏：实时呈现光标位置、多光标数、AST 节点与核心动作入口
    private var topBar: some View {
        HStack(spacing: 12) {
            Text("Ln \(editorState.lineNumber), Col \(editorState.columnNumber)")
                .monospacedDigit()

            Text("光标 \(editorState.cursorCount)")
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(editorState.cursorCount > 1 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))

            Text("AST: \(editorState.astNodeType)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(editorState.lastActionTitle)
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("查找") {
                editorState.execute(.openFind)
            }

            Button("替换") {
                editorState.execute(.openReplace)
            }

            Button("快捷键设置") {
                editorState.execute(.openKeymap)
            }

            Button("重置") {
                editorState.resetSample()
            }
        }
    }

    // 右侧精简速览：点击任意命令可直接测试，同时直观显示当前生效键位
    private var quickKeymapSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(EditorCommandGroup.allCases) { group in
                    Text(group.rawValue)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                    ForEach(EditorCommand.allCases.filter { $0.group == group }) { command in
                        Button {
                            editorState.execute(command)
                        } label: {
                            HStack {
                                Text(command.title)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(keymapStore.binding(for: command)?.displayName ?? "-")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.trailing, 4)
        }
        .frame(width: 240, alignment: .topLeading)
    }
}
