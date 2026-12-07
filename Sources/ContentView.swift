// ContentView.swift
// 主界面：顶部状态操作栏（语言/能力标签/浮层入口）+ 内嵌查找替换/跳行条 + STTextView 编辑器 + 右侧能力裁剪快捷键速览与就地录制面板

import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var editorState: EditorState
    @ObservedObject var keymapStore: KeymapStore

    private var activeCommands: Set<EditorCommand> {
        editorState.activeCommands
    }

    private var activeCapabilities: Set<EditorCapability> {
        editorState.activeCapabilities
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topBar

            if editorState.activeOverlay == .gotoLine {
                GotoLineBarView(editorState: editorState)
            }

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
        .sheet(isPresented: Binding(
            get: { editorState.activeOverlay == .outline },
            set: { if !$0 { editorState.closeActiveOverlay() } }
        )) {
            OutlinePopoverView(editorState: editorState)
        }
        .sheet(isPresented: $editorState.isKeymapSheetPresented) {
            KeymapSettingsView(editorState: editorState, keymapStore: keymapStore)
        }
    }

    // 顶部栏：实时呈现行列、选区数、AST/能力状态、语言切换与主要操作入口
    private var topBar: some View {
        HStack(spacing: 10) {
            Text("Ln \(editorState.lineNumber), Col \(editorState.columnNumber)")
                .monospacedDigit()

            Text("光标 \(editorState.cursorCount)")
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    editorState.cursorCount > 1 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 4)
                )

            Text(activeCapabilities.contains(.ast) ? "AST: \(editorState.astNodeType)" : "区间: \(editorState.astNodeType)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(capabilitySummaryText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))

            Text(editorState.lastActionTitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Picker("语言", selection: Binding(
                get: { editorState.languageMode },
                set: { editorState.switchLanguage(to: $0) }
            )) {
                ForEach(editorState.pluginRegistry.languages) { lang in
                    Text(lang.label).tag(lang.id)
                }
            }
            .labelsHidden()
            .frame(width: 112)

            if activeCapabilities.contains(.outline) {
                Button("大纲") {
                    editorState.execute(.showOutline, fromSidebar: true)
                }
            }

            Button("跳行") {
                editorState.execute(.gotoLine, fromSidebar: true)
            }

            Button("查找") {
                editorState.execute(.openFind, fromSidebar: true)
            }

            Button("替换") {
                editorState.execute(.openReplace, fromSidebar: true)
            }

            Button("快捷键") {
                editorState.isKeymapSheetPresented = true
            }

            Button("重置") {
                editorState.resetSample()
            }
        }
    }

    private var capabilitySummaryText: String {
        let activeCaps = EditorCapability.allCases
            .filter { activeCapabilities.contains($0) }
            .map(\.label)
        let capText = activeCaps.isEmpty ? "纯文本" : activeCaps.joined(separator: "·")
        return "\(activeCommands.count)/\(EditorCommand.allCases.count) · \(capText)"
    }

    // 右侧紧凑命令与就地快捷键录制面板：点击命令名直接执行，点击按键徽章现场录制
    private var quickKeymapSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // 顶部通用控制区（同步 React 版布局）
                HStack(spacing: 6) {
                    Text("通用控制")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button("清空") {
                        editorState.recordingCommand = nil
                        keymapStore.clearAll()
                        editorState.focusEditor()
                    }
                    .controlSize(.mini)

                    Button("默认") {
                        editorState.recordingCommand = nil
                        keymapStore.resetToDefaults()
                        editorState.focusEditor()
                    }
                    .controlSize(.mini)
                }

                HStack {
                    Text("跳转时同时选中")
                        .font(.system(size: 12))
                    Spacer()
                    Picker("跳转时同时选中", selection: Binding<KeyModifier?>(
                        get: { keymapStore.selectionModifier },
                        set: {
                            keymapStore.setSelectionModifier($0)
                            editorState.focusEditor()
                        }
                    )) {
                        ForEach(KeyModifier.allCases) { mod in
                            Text(mod.dropdownLabel).tag(Optional(mod))
                        }
                        Text("无（关闭）").tag(Optional<KeyModifier>.none)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 104)
                }

                HStack {
                    Button("取消选区/多光标") {
                        editorState.execute(.collapseToSingleCursor, fromSidebar: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))

                    Spacer()

                    Picker("取消选区/多光标", selection: Binding<String>(
                        get: {
                            let current = keymapStore.binding(for: .collapseToSingleCursor)
                            return CancelKeyPreset.allCases.first { $0.binding == current }?.rawValue ?? ""
                        },
                        set: { raw in
                            if let preset = CancelKeyPreset(rawValue: raw) {
                                keymapStore.setBinding(preset.binding, for: .collapseToSingleCursor)
                            } else {
                                keymapStore.clearBinding(for: .collapseToSingleCursor)
                            }
                            editorState.focusEditor()
                        }
                    )) {
                        ForEach(CancelKeyPreset.allCases) { preset in
                            Text(preset.label).tag(preset.rawValue)
                        }
                        Text("无（关闭）").tag("")
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 104)
                }

                Divider()

                // 按语言能力裁剪后的命令分组列表
                ForEach(EditorCommandGroup.bodyGroups) { group in
                    let groupCommands = EditorCommand.allCases.filter {
                        $0.group == group && activeCommands.contains($0)
                    }
                    if !groupCommands.isEmpty {
                        Text(group == .astAndBrackets && !activeCapabilities.contains(.ast) ? "选区与括号" : group.rawValue)
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)

                        ForEach(groupCommands) { command in
                            HStack(spacing: 6) {
                                Button {
                                    editorState.execute(command, fromSidebar: true)
                                } label: {
                                    Text(command.displayTitle(capabilities: activeCapabilities))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                ShortcutRecorderControl(
                                    command: command,
                                    editorState: editorState,
                                    keymapStore: keymapStore,
                                    activeCommands: activeCommands,
                                    showResetButton: false
                                )
                            }
                        }
                    }
                }
            }
            .padding(.trailing, 4)
        }
        .frame(width: 268, alignment: .topLeading)
    }
}
