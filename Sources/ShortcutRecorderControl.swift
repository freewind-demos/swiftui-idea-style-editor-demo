// ShortcutRecorderControl.swift
// 独立可复用的单个快捷键录制控件：支持实时组合键录制、冲突提示、清除、单条恢复默认与持久化

import SwiftUI

struct ShortcutRecorderControl: View {
    let command: EditorCommand
    @ObservedObject var editorState: EditorState
    @ObservedObject var keymapStore: KeymapStore
    var activeCommands: Set<EditorCommand>
    var showResetButton: Bool = false

    private var binding: KeyBinding? {
        keymapStore.binding(for: command)
    }

    private var isRecording: Bool {
        editorState.recordingCommand == command
    }

    private var conflicts: [EditorCommand] {
        keymapStore.conflictingCommands(for: command, activeCommands: activeCommands)
    }

    private var isCustomized: Bool {
        binding != command.defaultShortcut
    }

    var body: some View {
        HStack(spacing: 6) {
            if !conflicts.isEmpty {
                let conflictNames = conflicts
                    .map { $0.displayTitle(capabilities: editorState.activeCapabilities) }
                    .joined(separator: "、")
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .help("与 \(conflictNames) 冲突")
            }

            if isRecording {
                Button {
                    editorState.recordingCommand = nil
                } label: {
                    Text("请按键...")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.accentColor.opacity(0.14))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 5)
                                        .stroke(Color.accentColor, lineWidth: 1)
                                }
                        )
                }
                .buttonStyle(.plain)
                .help("按下新组合键，按 Esc 或点击取消")

                Button {
                    editorState.recordingCommand = nil
                    keymapStore.clearBinding(for: command)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("清除快捷键")
            } else {
                Button {
                    editorState.recordingCommand = command
                } label: {
                    Text(binding?.displayName ?? "-")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(binding == nil ? .tertiary : .primary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .frame(minWidth: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(!conflicts.isEmpty ? Color.orange.opacity(0.16) : Color.secondary.opacity(0.14))
                        )
                }
                .buttonStyle(.plain)
                .help(binding == nil ? "点击录制快捷键" : "点击修改快捷键")
            }

            if showResetButton {
                Button {
                    if isRecording {
                        editorState.recordingCommand = nil
                    }
                    keymapStore.resetBindingToDefault(for: command)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .disabled(!isCustomized)
                .help("恢复此命令默认快捷键（\(command.defaultShortcut.displayName)）")
            }
        }
    }
}
