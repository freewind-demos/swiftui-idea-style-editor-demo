// GotoLineBarView.swift
// 内嵌跳转指定行输入条：支持 "row" 或 "row:col" 格式，输入即实时定位，回车确认并关闭，Esc 退出

import SwiftUI

struct GotoLineBarView: View {
    @ObservedObject var editorState: EditorState
    @State private var inputValue: String = ""
    @FocusState private var isInputFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("行:列")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("1 ~ \(editorState.totalLineCount)（如 18 或 18:5）", text: $inputValue)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 190)
                .focused($isInputFocused)
                .onChange(of: inputValue) { _, newValue in
                    // 输入合法 行[:列] 时实时预览定位
                    if let parsed = Self.parseLineColumn(newValue) {
                        editorState.previewGotoLine(line: parsed.line, column: parsed.column)
                    }
                }
                .onSubmit {
                    submit()
                }

            Text("共 \(editorState.totalLineCount) 行")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)

            Button("跳转") {
                submit()
            }
            .disabled(Self.parseLineColumn(inputValue) == nil)

            Spacer()

            Button {
                editorState.closeActiveOverlay()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("关闭 (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .onAppear {
            inputValue = "\(editorState.lineNumber):\(editorState.columnNumber)"
            isInputFocused = true
        }
    }

    private func submit() {
        guard let parsed = Self.parseLineColumn(inputValue) else {
            return
        }
        editorState.commitGotoLine(line: parsed.line, column: parsed.column)
    }

    // 解析 "18" 或 "18:5" 为 1-based 行号与可选列号
    private static func parseLineColumn(_ raw: String) -> (line: Int, column: Int?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2,
              let line = Int(parts[0]),
              line >= 1
        else {
            return nil
        }

        if parts.count == 2 {
            guard let col = Int(parts[1]), col >= 1 else {
                return nil
            }
            return (line, col)
        }
        return (line, nil)
    }
}
