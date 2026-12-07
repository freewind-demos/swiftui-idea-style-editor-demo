// KeymapStore.swift
// 管理全部快捷键绑定的读写、修改、清除、冲突检测与恢复默认

import AppKit
import Combine
import Foundation

@MainActor
final class KeymapStore: ObservableObject {
    // 使用字典保存每个命令当前的按键绑定（nil 表示已清除）
    @Published private(set) var bindings: [EditorCommand: KeyBinding]

    // 持久化键名
    private let storageKey = "com.freewind.SwiftUIIdeaStyleEditorDemo.keymap.v1"

    init() {
        if let loaded = Self.loadFromUserDefaults(key: storageKey) {
            self.bindings = loaded
        } else {
            self.bindings = Self.defaultBindings()
        }
    }

    // 读取某个命令当前绑定
    func binding(for command: EditorCommand) -> KeyBinding? {
        bindings[command]
    }

    // 更新某条命令的按键绑定并持久化
    func setBinding(_ binding: KeyBinding?, for command: EditorCommand) {
        if let binding {
            bindings[command] = binding
        } else {
            bindings.removeValue(forKey: command)
        }
        save()
    }

    // 清除某条命令的快捷键
    func clearBinding(for command: EditorCommand) {
        bindings.removeValue(forKey: command)
        save()
    }

    // 恢复全部为出厂默认快捷键
    func resetToDefaults() {
        bindings = Self.defaultBindings()
        save()
    }

    // 查找与当前事件匹配的第一个命令
    func match(event: NSEvent) -> EditorCommand? {
        for command in EditorCommand.allCases {
            if let binding = bindings[command], binding.matches(event) {
                return command
            }
        }
        return nil
    }

    // 检测某个命令的快捷键是否与其他命令冲突，返回冲突命令列表
    func conflictingCommands(for command: EditorCommand) -> [EditorCommand] {
        guard let target = bindings[command] else {
            return []
        }

        return EditorCommand.allCases.filter { other in
            other != command && bindings[other] == target
        }
    }

    // 生成默认映射表
    private static func defaultBindings() -> [EditorCommand: KeyBinding] {
        var result: [EditorCommand: KeyBinding] = [:]
        for command in EditorCommand.allCases {
            if let shortcut = command.defaultShortcut {
                result[command] = shortcut
            }
        }
        return result
    }

    // 将映射表编码成 JSON 存入 UserDefaults
    private func save() {
        let rawDict = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(rawDict) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    // 从 UserDefaults 反序列化保存的键位表
    private static func loadFromUserDefaults(key: String) -> [EditorCommand: KeyBinding]? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let rawDict = try? JSONDecoder().decode([String: KeyBinding].self, from: data)
        else {
            return nil
        }

        var restored: [EditorCommand: KeyBinding] = [:]
        for (rawCommand, binding) in rawDict {
            if let command = EditorCommand(rawValue: rawCommand) {
                restored[command] = binding
            }
        }
        return restored
    }
}
