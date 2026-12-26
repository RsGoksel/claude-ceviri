// İşlevler (Çeviri, Proof, …), kısayolları ve diske kaydı.
import AppKit
import Carbon.HIToolbox

let home = FileManager.default.homeDirectoryForCurrentUser
/// Testler gerçek ayarlara dokunmasın diye ortam değişkeniyle değiştirilebilir.
let configDir = ProcessInfo.processInfo.environment["CLAUDE_CEVIRI_CONFIG"].map { URL(fileURLWithPath: $0) }
    ?? home.appendingPathComponent(".config/claude-ceviri")

struct Failure: Error { let message: String }

struct Hotkey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon: cmdKey, controlKey, optionKey, shiftKey
    var key: String

    var label: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    func sameKeys(as other: Hotkey) -> Bool { keyCode == other.keyCode && modifiers == other.modifiers }
}

struct Action: Equatable, Identifiable {
    enum Output: String, Codable, CaseIterable {
        case replace // seçimin yerine yaz
        case popup // pencerede göster

        var title: String { self == .replace ? "Metnin üzerine yaz" : "Popup'ta göster" }
    }

    var id: String
    var name: String
    var hotkey: Hotkey?
    var output: Output
    var notifies = false // üzerine yazdıktan sonra bilgi balonu göster
    var model = "sonnet"
    var effort = "low"
    var prompt: String

    static let translate = Action(
        id: "translate", name: "Çeviri",
        hotkey: Hotkey(keyCode: UInt32(kVK_ANSI_O), modifiers: UInt32(controlKey | cmdKey), key: "O"),
        output: .replace, prompt: Prompts.translate)

    static let proof = Action(
        id: "proof", name: "Proof",
        hotkey: Hotkey(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | cmdKey), key: "P"),
        output: .replace, prompt: Prompts.proof)

    static let builtIn = [translate, proof]
}

extension Action: Codable {
    private enum Key: String, CodingKey { case id, name, hotkey, output, notifies, model, effort, prompt }

    private static func standardPrompt(for id: String) -> String? { builtIn.first { $0.id == id }?.prompt }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        hotkey = try values.decodeIfPresent(Hotkey.self, forKey: .hotkey)
        output = try values.decode(Output.self, forKey: .output)
        notifies = try values.decodeIfPresent(Bool.self, forKey: .notifies) ?? false
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? "sonnet"
        effort = try values.decodeIfPresent(String.self, forKey: .effort) ?? "low"
        let stored = try values.decodeIfPresent(String.self, forKey: .prompt)
        prompt = stored.flatMap { Prompts.isRetired($0) ? nil : $0 } ?? Action.standardPrompt(for: id) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encodeIfPresent(hotkey, forKey: .hotkey)
        try values.encode(output, forKey: .output)
        try values.encode(notifies, forKey: .notifies)
        try values.encode(model, forKey: .model)
        try values.encode(effort, forKey: .effort)
        // Varsayılan prompt yazılmaz, böylece güncellemede iyileşen hali kendiliğinden gelir.
        if prompt != Action.standardPrompt(for: id) { try values.encode(prompt, forKey: .prompt) }
    }
}

final class Store: ObservableObject {
    private struct File: Codable { var actions: [Action] }
    /// 1.0 sürümünün tek işlevli ayar dosyası.
    private struct OldFile: Codable { var model, effort, mode: String? }

    private static let fileURL = configDir.appendingPathComponent("config.json")
    private static let oldPromptURL = configDir.appendingPathComponent("prompt.md")

    @Published var actions: [Action] {
        didSet {
            guard actions != oldValue else { return }
            if actions.map(\.hotkey) != oldValue.map(\.hotkey) || actions.map(\.id) != oldValue.map(\.id) { onHotkeysChanged?() }
            scheduleSave()
        }
    }
    var onHotkeysChanged: (() -> Void)?
    private var pendingSave: DispatchWorkItem?

    init() {
        let data = try? Data(contentsOf: Store.fileURL)
        if let data, let file = try? JSONDecoder().decode(File.self, from: data), !file.actions.isEmpty {
            actions = file.actions
            return
        }
        var translate = Action.translate
        let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if let data, let object, object["actions"] == nil, let old = try? JSONDecoder().decode(OldFile.self, from: data) {
            translate.model = old.model ?? translate.model
            translate.effort = old.effort ?? translate.effort
            translate.output = old.mode == "panel" ? .popup : .replace
        } else if data != nil {
            // Okunamayan dosyanın üstüne yazma, kenara al.
            Store.setAside(Store.fileURL, as: "config.bozuk.json")
        }
        if let prompt = try? String(contentsOf: Store.oldPromptURL, encoding: .utf8), !prompt.isBlank {
            if !Prompts.isRetired(prompt) { translate.prompt = prompt }
            Store.setAside(Store.oldPromptURL, as: "prompt.eski.md")
        }
        actions = [translate, .proof]
        save()
    }

    func action(_ id: String) -> Action? { actions.first { $0.id == id } }

    func addAction() -> String {
        let action = Action(id: UUID().uuidString, name: "Yeni işlev", hotkey: nil, output: .popup, prompt: "")
        actions.append(action)
        return action.id
    }

    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
            try encoder.encode(File(actions: actions)).write(to: Store.fileURL, options: .atomic)
        } catch { NSLog("Ayarlar kaydedilemedi: \(error)") }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private static func setAside(_ url: URL, as name: String) {
        let target = configDir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: url, to: target)
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
