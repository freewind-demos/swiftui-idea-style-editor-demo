// KeymapSettingsView.swift
// 快捷键配置弹窗：复用 ShortcutRecorderControl，按当前语言能力裁剪命令并支持搜索、清空全部与恢复默认

import SwiftUI

struct KeymapSettingsView: View {
    @ObservedObject var editorState: EditorState
    @ObservedObject var keymapStore: KeymapStore
    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""

    private var activeCommands: Set<EditorCommand> {
        editorState.activeCommands
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("快捷键设置")
                    .font(.headline)

                Text("\(activeCommands.count)/\(EditorCommand.allCases.count) 启用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))

                Spacer()

                TextField("筛选命令或键位...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)

                Button("清空全部") {
                    editorState.recordingCommand = nil
                    keymapStore.clearAll()
                }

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

            // 通用跳转扩选修饰键设置
            HStack(spacing: 12) {
                Text("跳转时同时选中:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Picker("跳转时同时选中", selection: Binding<KeyModifier?>(
                    get: { keymapStore.selectionModifier },
                    set: { keymapStore.setSelectionModifier($0) }
                )) {
                    ForEach(KeyModifier.allCases) { mod in
                        Text(mod.dropdownLabel).tag(Optional(mod))
                    }
                    Text("无（关闭）").tag(Optional<KeyModifier>.none)
                }
                .labelsHidden()
                .frame(width: 140)

                Spacer()
            }

            Divider()

            List {
                ForEach(EditorCommandGroup.allCases) { group in
                    let groupCommands = filteredCommands(in: group)
                    if !groupCommands.isEmpty {
                        Section(groupTitle(group)) {
                            ForEach(groupCommands) { command in
                                HStack(spacing: 10) {
                                    Text(command.displayTitle(capabilities: editorState.activeCapabilities))
                                    Spacer()
                                    ShortcutRecorderControl(
                                        command: command,
                                        editorState: editorState,
                                        keymapStore: keymapStore,
                                        activeCommands: activeCommands,
                                        showResetButton: true
                                    )
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(16)
        .frame(width: 680, height: 580)
        .onDisappear {
            editorState.recordingCommand = nil
        }
    }

    private func groupTitle(_ group: EditorCommandGroup) -> String {
        if group == .astAndBrackets && !editorState.activeCapabilities.contains(.ast) {
            return "选区与括号"
        }
        return group.rawValue
    }

    private func filteredCommands(in group: EditorCommandGroup) -> [EditorCommand] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return EditorCommand.allCases.filter { command in
            guard command.group == group && activeCommands.contains(command) else {
                return false
            }
            guard !query.isEmpty else {
                return true
            }
            let title = command.displayTitle(capabilities: editorState.activeCapabilities)
            let shortcut = keymapStore.binding(for: command)?.displayName ?? ""
            return title.localizedCaseInsensitiveContains(query) ||
                shortcut.localizedCaseInsensitiveContains(query) ||
                command.rawValue.localizedCaseInsensitiveContains(query)
        }
    }
}
