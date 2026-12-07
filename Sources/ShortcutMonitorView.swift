// ShortcutMonitorView.swift
// 本地 NSEvent.keyDown 拦截器：同时服务“快捷键录制模式”与能力裁剪后的 33 命令分发，并避开中文输入法组合态

import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ShortcutMonitorView: NSViewRepresentable {
    @EnvironmentObject private var editorState: EditorState

    func makeNSView(context: Context) -> ShortcutMonitorNSView {
        let view = ShortcutMonitorNSView()
        view.handler = handle
        return view
    }

    func updateNSView(_ nsView: ShortcutMonitorNSView, context: Context) {
        nsView.handler = handle
    }

    @MainActor
    private func handle(_ event: NSEvent) -> Bool {
        // 1. 若正处于快捷键录制态，优先捕获一次真实按键写回 KeymapStore
        if let recordingCommand = editorState.recordingCommand {
            let mods = KeyModifier.normalize(event.modifierFlags)
            if event.keyCode == UInt16(kVK_Escape), mods.isEmpty {
                editorState.recordingCommand = nil
                return true
            }

            if let newBinding = KeyBinding.from(event: event) {
                editorState.keymapStore.setBinding(newBinding, for: recordingCommand)
                editorState.recordingCommand = nil
            }
            return true
        }

        // 2. 独立快捷键设置弹窗打开时，放行界面原生键盘事件
        if editorState.isKeymapSheetPresented {
            return false
        }

        let mods = KeyModifier.normalize(event.modifierFlags)

        // 3. 浮层上下文开启时，无修饰 Escape 优先关闭激活浮层
        if editorState.activeOverlay != .none,
           event.keyCode == UInt16(kVK_Escape),
           mods.isEmpty
        {
            editorState.closeActiveOverlay()
            return true
        }

        // 4. 在当前语言能力允许的命令集合内做“精确优先 + 跳转选中控制符剥离”匹配
        let activeCommands = editorState.activeCommands
        if let matched = editorState.keymapStore.matchCommand(event: event, activeCommands: activeCommands) {
            // 大纲弹窗开启时允许再次按 showOutline 关闭，其余导航键交由弹窗自身处理
            if editorState.activeOverlay == .outline {
                if matched.command == .showOutline {
                    editorState.execute(.showOutline)
                    return true
                }
                return false
            }

            // 面板级命令（查找 / 替换 / 跳转到行 / 显示大纲）在窗口任意焦点下均可触发
            if !matched.command.requiresEditorFocus {
                editorState.execute(matched.command, extendSelection: matched.extendSelection)
                return true
            }

            // 其余编辑与导航命令要求 STTextView 为第一响应者且未处于输入法组合态
            guard let textView = editorState.textView,
                  textView.window?.firstResponder === textView,
                  !textView.hasMarkedText()
            else {
                return false
            }

            // 单折叠光标且无浮层时，放行 Escape
            if matched.command == .collapseToSingleCursor {
                let hasSelection = editorState.selections.contains { !$0.isCollapsed }
                if editorState.activeOverlay == .none && !hasSelection && editorState.selections.count <= 1 {
                    return false
                }
            }

            editorState.execute(matched.command, extendSelection: matched.extendSelection)
            return true
        }

        // 5. IDEA 风格 ⌘C / ⌘X：STTextView 的 copy/cut 在无选区时被 validateUserInterfaceItem 判为禁用，
        //    因此在 responder 链与菜单 performKeyEquivalent 之前直接接管，保证折叠光标也能写系统剪贴板
        if let clipboardKind = ClipboardCommands.kind(for: event) {
            guard let textView = editorState.textView,
                  textView.window?.firstResponder === textView,
                  !textView.hasMarkedText()
            else {
                return false
            }

            return editorState.performClipboardCommand(clipboardKind)
        }

        // 6. 未被自定义命令占用的 Cmd+, 默认打开快捷键设置面板
        if event.keyCode == UInt16(kVK_ANSI_Comma), mods == [.command] {
            editorState.isKeymapSheetPresented = true
            return true
        }

        return false
    }
}

// 挂载和销毁本地键盘事件监视器的轻量 NSView
final class ShortcutMonitorNSView: NSView {
    var handler: ((NSEvent) -> Bool)?
    private var monitor: Any?

    deinit {
        removeMonitor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            removeMonitor()
        } else {
            installMonitorIfNeeded()
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else {
            return
        }

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let handler = self.handler else {
                return event
            }
            return handler(event) ? nil : event
        }
    }

    private func removeMonitor() {
        guard let monitor else {
            return
        }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
    }
}
