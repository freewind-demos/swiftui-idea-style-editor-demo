// KeymapStore.swift
// 管理 33 个命令的快捷键绑定、跳转选中修饰键配置、能力过滤匹配、冲突检测与仓库根目录 keymap.json 持久化

import AppKit
import Combine
import Foundation

// 键盘匹配结果：命中的命令以及是否触发了“跳转时同时选中”
struct MatchedKeyCommand {
    let command: EditorCommand
    let extendSelection: Bool
}

// 持久化到 keymap.json 的完整键位配置结构
private struct PersistedKeymapConfig: Codable {
    var selectionModifier: KeyModifier?
    var bindings: [String: KeyBinding]
}

@MainActor
final class KeymapStore: ObservableObject {
    // 使用字典保存每个命令当前的按键绑定（nil 表示已清除）
    @Published private(set) var bindings: [EditorCommand: KeyBinding]
    // “跳转时同时选中”控制修饰键（默认 Shift，nil 表示关闭）
    @Published private(set) var selectionModifier: KeyModifier?

    // 实际读写的配置文件路径（默认指向仓库根目录下的 keymap.json）
    let configFileURL: URL

    // 通过编译期 #filePath 向上定位包含 project.yml 的仓库根目录
    static let defaultConfigFileURL: URL = {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            let projectFile = dir.appendingPathComponent("project.yml")
            if FileManager.default.fileExists(atPath: projectFile.path) {
                return dir.appendingPathComponent("keymap.json")
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path {
                break
            }
            dir = parent
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("keymap.json")
    }()

    init(configFileURL: URL = KeymapStore.defaultConfigFileURL) {
        self.configFileURL = configFileURL
        if let loaded = Self.load(from: configFileURL) {
            self.bindings = loaded.bindings
            self.selectionModifier = loaded.selectionModifier
        } else {
            self.bindings = Self.defaultBindings()
            self.selectionModifier = .shift
            save()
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

    // 恢复单个命令为出厂默认快捷键
    func resetBindingToDefault(for command: EditorCommand) {
        bindings[command] = command.defaultShortcut
        save()
    }

    // 更新“跳转时同时选中”控制符并持久化
    func setSelectionModifier(_ modifier: KeyModifier?) {
        selectionModifier = modifier
        save()
    }

    // 清空全部绑定与选中控制符
    func clearAll() {
        bindings = [:]
        selectionModifier = nil
        save()
    }

    // 恢复全部为出厂默认快捷键与 Shift 选中控制符
    func resetToDefaults() {
        bindings = Self.defaultBindings()
        selectionModifier = .shift
        save()
    }

    // 按精确优先 + 可选控制符剥离规则匹配键盘事件（仅检索当前激活命令集）
    func matchCommand(event: NSEvent, activeCommands: Set<EditorCommand>) -> MatchedKeyCommand? {
        // 1. 优先精确匹配（保证 ⇧⌘[ 优先命中内收左括号，不会被拆成 ⌘[ + Shift）
        for command in EditorCommand.allCases where activeCommands.contains(command) {
            if let binding = bindings[command], binding.matches(event) {
                return MatchedKeyCommand(command: command, extendSelection: false)
            }
        }

        // 2. 若启用了跳转选中控制符，剥离该控制符后匹配支持延伸选区的跳转命令
        if let selectionModifier {
            for command in EditorCommand.allCases where activeCommands.contains(command) && command.supportsSelectionExtension {
                if let binding = bindings[command], binding.matches(event, withExtraModifier: selectionModifier) {
                    return MatchedKeyCommand(command: command, extendSelection: true)
                }
            }
        }

        return nil
    }

    // 检测某个命令的快捷键是否与其他当前启用命令冲突，返回冲突命令列表
    func conflictingCommands(for command: EditorCommand, activeCommands: Set<EditorCommand>) -> [EditorCommand] {
        guard activeCommands.contains(command),
              let target = bindings[command]
        else {
            return []
        }

        return EditorCommand.allCases.filter { other in
            other != command && activeCommands.contains(other) && bindings[other] == target
        }
    }

    // 生成默认映射表
    private static func defaultBindings() -> [EditorCommand: KeyBinding] {
        var result: [EditorCommand: KeyBinding] = [:]
        for command in EditorCommand.allCases {
            result[command] = command.defaultShortcut
        }
        return result
    }

    // 将完整配置编码为格式化 JSON 写入仓库根目录 keymap.json
    private func save() {
        let rawDict = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
        let payload = PersistedKeymapConfig(selectionModifier: selectionModifier, bindings: rawDict)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload) else {
            return
        }
        let parentDir = configFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        try? data.write(to: configFileURL, options: .atomic)
    }

    // 从指定 JSON 文件反序列化保存的键位配置
    private static func load(from fileURL: URL) -> (bindings: [EditorCommand: KeyBinding], selectionModifier: KeyModifier?)? {
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? JSONDecoder().decode(PersistedKeymapConfig.self, from: data)
        else {
            return nil
        }

        var restored: [EditorCommand: KeyBinding] = [:]
        for (rawCommand, binding) in payload.bindings {
            if let command = EditorCommand(rawValue: rawCommand) {
                restored[command] = binding
            }
        }
        return (restored, payload.selectionModifier)
    }
}
