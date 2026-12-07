// ShortcutMonitorView.swift
// 本地 NSEvent.keyDown 拦截器：同时服务“快捷键录制模式”与“编辑器快捷键分发”，并避开中文输入法组合态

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
            // 单独按 Escape 时取消录制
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

        // 2. 设置弹窗打开时不拦截界面快捷键
        if editorState.isKeymapSheetPresented {
            return false
        }

        // 3. 搜索框聚焦时按 Escape 关闭搜索栏
        if editorState.isSearchBarVisible,
           event.keyCode == UInt16(kVK_Escape),
           KeyModifier.normalize(event.modifierFlags).isEmpty
        {
            editorState.closeSearchBar()
            return true
        }

        guard let matchedCommand = editorState.keymapStore.match(event: event) else {
            return false
        }

        // 面板级快捷键（查找/替换/设置）在窗口任意焦点下均可触发
        if matchedCommand == .openFind || matchedCommand == .openReplace || matchedCommand == .openKeymap {
            editorState.execute(matchedCommand)
            return true
        }

        // 4. 其余编辑命令要求 STTextView 是当前第一响应者，且未处于中文输入法 markedText 组合态
        guard let textView = editorState.textView,
              textView.window?.firstResponder === textView,
              !textView.hasMarkedText()
        else {
            return false
        }

        // 若单光标且没有打开查找条，放行 Escape
        if matchedCommand == .collapseToSingleCursor, editorState.cursorCount <= 1 {
            return false
        }

        editorState.execute(matchedCommand)
        return true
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
