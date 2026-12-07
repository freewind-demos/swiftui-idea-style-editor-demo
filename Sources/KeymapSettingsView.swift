// KeymapSettingsView.swift
// 快捷键配置面板：按分类列出全部命令，支持现场录制、修改、清除、冲突提示与恢复默认

import SwiftUI

struct KeymapSettingsView: View {
    @ObservedObject var editorState: EditorState
    @ObservedObject var keymapStore: KeymapStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 顶部标题与全局操作
            HStack {
                Text("快捷键设置")
                    .font(.headline)

                Spacer()

                Button("恢复默认") {
                    editorState.recordingCommand = nil
                    keymapStore.resetToDefaults()
                }

                Button("完成") {
                    editorState.recordingCommand = nil
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }

            Divider()

            // 按功能分组列出所有命令与绑定操作
            List {
                ForEach(EditorCommandGroup.allCases) { group in
                    Section(group.rawValue) {
                        ForEach(commands(in: group)) { command in
                            commandRow(command)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(16)
        .frame(width: 640, height: 560)
        .onDisappear {
            editorState.recordingCommand = nil
        }
    }

    // 单行命令展示：命令名、冲突提醒、当前按键、录制按钮、清除按钮
    private func commandRow(_ command: EditorCommand) -> some View {
        let binding = keymapStore.binding(for: command)
        let conflicts = keymapStore.conflictingCommands(for: command)
        let isRecording = editorState.recordingCommand == command

        return HStack(spacing: 10) {
            Text(command.title)
                .frame(width: 150, alignment: .leading)

            if !conflicts.isEmpty {
                Label("冲突", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help("与 \(conflicts.map(\.title).joined(separator: "、")) 冲突")
            }

            Spacer()

            // 当前按键徽章或录制中提示
            Text(isRecording ? "请按下新组合键..." : (binding?.displayName ?? "未设置"))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(isRecording ? Color.accentColor : (binding == nil ? .secondary : .primary))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(minWidth: 120)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isRecording ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
                )

            Button(isRecording ? "取消" : (binding == nil ? "录制" : "修改")) {
                if isRecording {
                    editorState.recordingCommand = nil
                } else {
                    editorState.recordingCommand = command
                }
            }
            .frame(width: 60)

            Button("清除") {
                if isRecording {
                    editorState.recordingCommand = nil
                }
                keymapStore.clearBinding(for: command)
            }
            .disabled(binding == nil)
            .frame(width: 54)
        }
        .padding(.vertical, 2)
    }

    private func commands(in group: EditorCommandGroup) -> [EditorCommand] {
        EditorCommand.allCases.filter { $0.group == group }
    }
}
