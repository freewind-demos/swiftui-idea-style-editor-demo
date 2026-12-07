// AppMain.swift
// 应用入口：创建主窗口与共享 EditorState

import AppKit
import SwiftUI

@main
struct SwiftUIIdeaStyleEditorDemoApp: App {
    @StateObject private var editorState = EditorState()

    // 确保命令行运行也能激活为正常桌面应用窗口
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("SwiftUI IDEA Style Editor") {
            ContentView(keymapStore: editorState.keymapStore)
                .environmentObject(editorState)
        }
        .defaultSize(width: 1160, height: 780)
    }
}
