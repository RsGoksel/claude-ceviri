// Claude Çeviri: ⌃⌘O ile seçili metni Claude aboneliği üzerinden çevirir.
// Hız için arkada her zaman bir `claude -p` süreci hazır bekler; her çeviri
// yeni bir süreç kullanır, böylece metinler birbirinin bağlamına karışmaz.
import AppKit
import Carbon.HIToolbox

// MARK: - Ayarlar

let home = FileManager.default.homeDirectoryForCurrentUser
let configDir = home.appendingPathComponent(".config/claude-ceviri")
let promptURL = configDir.appendingPathComponent("prompt.md")
let settingsURL = configDir.appendingPathComponent("config.json")
let workDir = configDir.appendingPathComponent("workdir")

struct Settings: Codable, Equatable {
    var model = "sonnet"
    var effort = "low"
    var mode = "replace" // "replace": seçimin yerine yaz, "panel": pencerede göster + panoya kopyala

    static func load() -> Settings {
        guard let data = try? Data(contentsOf: settingsURL),
              let value = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return value
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(self).write(to: settingsURL, options: .atomic)
    }
}

struct Failure: Error { let message: String }

/// Claude Code'un resmi kurucu, Homebrew ve npm ile kurulduğu yerler.
func findClaude() -> URL? {
    ["\(home.path)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
        .map { URL(fileURLWithPath: $0) }
}

// MARK: - Claude süreci

final class Worker {
    struct Recipe: Equatable { let prompt, model, effort: String }

    let recipe: Recipe
    let born = Date()
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private var completion: ((Result<String, Failure>) -> Void)?

    var isAlive: Bool { process.isRunning }

    static func currentRecipe() throws -> Recipe {
        guard let prompt = try? String(contentsOf: promptURL, encoding: .utf8),
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure(message: "Prompt dosyası yok: \(promptURL.path)")
        }
        let settings = Settings.load()
        return Recipe(prompt: prompt, model: settings.model, effort: settings.effort)
    }

    init() throws {
        recipe = try Worker.currentRecipe()
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        guard let claude = findClaude() else { throw Failure(message: "Claude Code bulunamadı, önce onu kur") }
        process.executableURL = claude
        process.currentDirectoryURL = workDir
        process.arguments = [
            "-p", "--model", recipe.model, "--effort", recipe.effort,
            "--tools", "", "--strict-mcp-config", "--setting-sources", "",
            "--disable-slash-commands", "--no-session-persistence",
            "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--system-prompt", recipe.prompt,
        ]
        // Ortam sıfırdan kurulur: API anahtarı sızmaz, hep abonelik girişi kullanılır.
        let inherited = ProcessInfo.processInfo.environment
        var env = [
            "HOME": home.path,
            "PATH": "\(home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "DISABLE_AUTOUPDATER": "1",
        ]
        for key in ["USER", "LOGNAME", "TMPDIR"] { env[key] = inherited[key] }
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self?.finish(.failure(Failure(message: "Claude beklenmedik şekilde kapandı")))
            }
        }
        try process.run()
    }

    func translate(_ text: String, completion: @escaping (Result<String, Failure>) -> Void) {
        self.completion = completion
        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": "<text>\n\(text)\n</text>"],
        ]
        do {
            var line = try JSONSerialization.data(withJSONObject: message)
            line.append(0x0A)
            try input.fileHandleForWriting.write(contentsOf: line)
        } catch {
            finish(.failure(Failure(message: "Claude'a yazılamadı")))
            return
        }
        // Uzun metinlere daha çok süre tanı.
        let limit = 30 + Double(text.count) / 100
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
            self?.finish(.failure(Failure(message: "Zaman aşımı, internet bağlantısını kontrol et")))
        }
    }

    func stop() {
        completion = nil
        if process.isRunning { process.terminate() }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let object, object["type"] as? String == "result" else { continue }
            let text = (object["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if object["is_error"] as? Bool == true || text.isEmpty {
                finish(.failure(Failure(message: text.isEmpty ? "Claude boş yanıt verdi" : text)))
            } else {
                finish(.success(text))
            }
        }
    }

    private func finish(_ result: Result<String, Failure>) {
        guard let done = completion else { return }
        completion = nil
        done(result)
        stop()
    }
}

/// Bir süreci hep hazır tutar; kullanılanın yerine hemen yenisini açar.
final class WorkerPool {
    private var idle: Worker?

    func warmUp() {
        if let idle, idle.isAlive, Date().timeIntervalSince(idle.born) < 4 * 3600,
           (try? Worker.currentRecipe()) == idle.recipe { return }
        idle?.stop()
        idle = try? Worker()
    }

    func translate(_ text: String, completion: @escaping (Result<String, Failure>) -> Void) {
        warmUp()
        do {
            let worker = try idle ?? Worker()
            idle = nil
            // Kapanış worker'ı iş bitene kadar canlı tutar.
            worker.translate(text) { result in
                withExtendedLifetime(worker) { completion(result) }
            }
        } catch {
            completion(.failure(error as? Failure ?? Failure(message: "claude başlatılamadı: \(error.localizedDescription)")))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.warmUp() }
    }

    func shutDown() { idle?.stop() }
}

// MARK: - Pano ve tuşlar

struct ClipboardSnapshot {
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    init(_ pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        })
    }
}

func pressCommand(_ key: Int) {
    let source = CGEventSource(stateID: .privateState)
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
        event?.flags = .maskCommand
        event?.post(tap: .cgAnnotatedSessionEventTap)
    }
}

/// Koşul sağlanınca ya da süre dolunca `then` çağrılır (sağlandı mı bilgisiyle).
func wait(upTo seconds: Double, for condition: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
    let deadline = Date().addingTimeInterval(seconds)
    func poll() {
        if condition() { then(true) }
        else if Date() > deadline { then(false) }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: poll) }
    }
    poll()
}

// MARK: - Bilgi balonu

final class HUD {
    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        background.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(hide)))
        label.font = .systemFont(ofSize: 13)
        label.textColor = .labelColor
        background.addSubview(label)
        panel.contentView = background
    }

    func show(_ text: String, for seconds: Double?) {
        hideWork?.cancel()
        label.stringValue = text
        let size = label.sizeThatFits(NSSize(width: 460, height: 600))
        let frame = NSSize(width: ceil(size.width) + 32, height: min(ceil(size.height), 600) + 20)
        label.frame = NSRect(x: 16, y: 10, width: frame.width - 32, height: frame.height - 20)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrame(NSRect(x: area.midX - frame.width / 2, y: area.minY + 48, width: frame.width, height: frame.height), display: true)
        }
        panel.orderFrontRegardless()
        if let seconds {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    @objc func hide() { panel.orderOut(nil) }
}

// MARK: - Uygulama

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let pool = WorkerPool()
    private let hud = HUD()
    private var statusItem: NSStatusItem!
    private var modeItem: NSMenuItem!
    private var hotKey: EventHotKeyRef?
    private var busy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        registerHotKey()
        pool.warmUp()
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.pool.warmUp() }
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    func applicationWillTerminate(_ notification: Notification) { pool.shutDown() }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "translate", accessibilityDescription: "Claude Çeviri")
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Seçili metni çevir: ⌃⌘O", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        modeItem = menu.addItem(withTitle: "Çeviriyi seçimin yerine yaz", action: #selector(toggleMode), keyEquivalent: "")
        menu.addItem(withTitle: "Prompt'u düzenle…", action: #selector(editPrompt), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Çıkış", action: #selector(quit), keyEquivalent: "")
        for item in menu.items where item.action != nil { item.target = self }
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) { modeItem.state = Settings.load().mode == "replace" ? .on : .off }

    @objc private func toggleMode() {
        var settings = Settings.load()
        settings.mode = settings.mode == "replace" ? "panel" : "replace"
        settings.save()
    }

    @objc private func editPrompt() {
        NSWorkspace.shared.open([promptURL], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            Unmanaged<App>.fromOpaque(context!).takeUnretainedValue().hotKeyPressed()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: 0x434C4356, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_O), UInt32(controlKey | cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { hud.show("⌃⌘O alınamadı, başka bir uygulama kullanıyor (\(status))", for: 8) }
    }

    private func hotKeyPressed() {
        guard !busy else { return }
        guard AXIsProcessTrusted() else {
            hud.show("Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik'te Claude Çeviri'yi aç", for: 6)
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
            return
        }
        busy = true
        // ⌃ hâlâ basılıyken ⌘C göndermek ⌃⌘C sayılır, bırakılmasını bekle.
        wait(upTo: 1.5, for: { !CGEventSource.flagsState(.hidSystemState).contains(.maskControl) }) { _ in self.copySelection() }
    }

    private func copySelection() {
        let pasteboard = NSPasteboard.general
        let snapshot = ClipboardSnapshot(pasteboard)
        let before = pasteboard.changeCount
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        pressCommand(kVK_ANSI_C)
        wait(upTo: 0.8, for: { pasteboard.changeCount != before }) { copied in
            let text = copied ? pasteboard.string(forType: .string) ?? "" : ""
            if copied { snapshot.restore(to: pasteboard) }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.busy = false
                self.hud.show("Önce çevrilecek metni seç", for: 2)
                return
            }
            self.hud.show("Çevriliyor…", for: nil)
            self.pool.translate(text) { result in
                self.busy = false
                switch result {
                case .success(let translation): self.deliver(translation, original: text, target: target)
                case .failure(let failure): self.hud.show("Çevrilemedi: \(failure.message)", for: 6)
                }
            }
        }
    }

    private func deliver(_ translation: String, original: String, target: pid_t?) {
        let pasteboard = NSPasteboard.general
        let sameApp = NSWorkspace.shared.frontmostApplication?.processIdentifier == target
        guard Settings.load().mode == "replace", sameApp else {
            pasteboard.clearContents()
            pasteboard.setString(translation, forType: .string)
            let note = sameApp ? "" : "Pencere değişti, çeviri panoda (⌘V):\n\n"
            hud.show(note + translation, for: min(30, max(5, Double(translation.count) / 14)))
            return
        }
        // Seçimin başındaki ve sonundaki boşlukları koru.
        let leading = original.prefix { $0.isWhitespace }
        let trailing = String(original.reversed().prefix { $0.isWhitespace }.reversed())
        pasteboard.clearContents()
        pasteboard.setString(leading + translation + trailing, forType: .string)
        pressCommand(kVK_ANSI_V)
        // Çeviri panoda kalır: seçim yazılamayan bir yerdeyse de kaybolmaz.
        let preview = translation.count > 300 ? translation.prefix(300) + "…" : translation[...]
        hud.show("✓ Çevrildi ve panoya kopyalandı\n\n\(preview)", for: min(8, max(3, Double(preview.count) / 25)))
    }
}

// MARK: - Giriş

signal(SIGPIPE, SIG_IGN)

if CommandLine.arguments.contains("--translate") {
    // Test modu: stdin'i uygulamayla aynı yoldan çevirir.
    let text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let pool = WorkerPool()
    pool.warmUp()
    let warm = CommandLine.arguments.contains("--warm") ? 4.0 : 0
    DispatchQueue.main.asyncAfter(deadline: .now() + warm) {
        let start = Date()
        pool.translate(text) { result in
            pool.shutDown()
            FileHandle.standardError.write(Data(String(format: "[%.2f sn]\n", Date().timeIntervalSince(start)).utf8))
            switch result {
            case .success(let translation): print(translation); exit(0)
            case .failure(let failure): print("HATA: \(failure.message)"); exit(1)
            }
        }
    }
    dispatchMain()
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
