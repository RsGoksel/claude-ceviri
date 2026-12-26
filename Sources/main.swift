// Claude Çeviri: seçili metni kısayolla Claude aboneliği üzerinden işler.
// Her işlevin (Çeviri, Proof, …) kendi kısayolu, prompt'u ve sonuç şekli vardır.
import AppKit
import SwiftUI
import Carbon.HIToolbox

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = Store()
    private let pool = WorkerPool()
    private let hotkeys = HotkeyCenter()
    private let hud = HUD()
    private let popup = ResultPopup()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var busy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prompt yazarken tırnak ve tireler kendiliğinden değişmesin.
        UserDefaults.standard.register(defaults: [
            "NSAutomaticQuoteSubstitutionEnabled": false, "NSAutomaticDashSubstitutionEnabled": false,
        ])
        NSApp.mainMenu = makeMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "translate", accessibilityDescription: "Claude Çeviri")
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self

        hotkeys.onPress = { [weak self] id in self?.run(id) }
        store.onHotkeysChanged = { [weak self] in self?.registerHotkeys() }
        registerHotkeys()

        pool.recipes = { [store] in Set(store.actions.map(\.recipe)) }
        pool.warmUp()
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.pool.warmUp() }
        askForPermission()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.save()
        pool.shutDown()
    }

    /// Uygulama açıkken Finder'dan yeniden açılırsa ayarları göster.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: Menüler

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for action in store.actions {
            let item = NSMenuItem(title: action.name, action: #selector(runFromMenu), keyEquivalent: "")
            item.representedObject = action.id
            if let hotkey = action.hotkey { item.badge = NSMenuItemBadge(string: hotkey.label) }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Ayarlar…", action: #selector(showSettings), keyEquivalent: "")
        menu.addItem(withTitle: "Çıkış", action: #selector(quit), keyEquivalent: "")
        for item in menu.items where item.action != nil { item.target = self }
    }

    /// Menü çubuğu uygulamasında bu menü görünmez ama ⌘C, ⌘V, ⌘Z gibi tuşlar ayarlar penceresinde bunun sayesinde çalışır.
    private func makeMainMenu() -> NSMenu {
        let edit = NSMenu(title: "Düzen")
        edit.addItem(withTitle: "Geri Al", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Yinele", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Kes", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopyala", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Yapıştır", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Tümünü Seç", action: #selector(NSText.selectAll), keyEquivalent: "a")
        edit.addItem(withTitle: "Pencereyi Kapat", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        let main = NSMenu()
        main.addItem(NSMenuItem()) // ilk sıra uygulama menüsüne ayrılır
        main.items[0].submenu = NSMenu()
        main.addItem(NSMenuItem())
        main.items[1].submenu = edit
        return main
    }

    @objc private func runFromMenu(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        // Menü kapanıp klavye önceki uygulamaya dönsün.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.run(id) }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store, hotkeys: hotkeys)))
            window.title = "Claude Çeviri Ayarları"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Kısayol ve izin

    private func registerHotkeys() {
        let failed = hotkeys.register(store.actions)
        if !failed.isEmpty {
            let names = failed.map { "\($0.hotkey?.label ?? "") (\($0.name))" }.joined(separator: ", ")
            hud.show("Kısayol alınamadı, başka bir uygulama kullanıyor: \(names)", for: 8)
        }
    }

    @discardableResult
    private func askForPermission() -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    // MARK: İşlem

    private func run(_ id: String) {
        guard !busy, let action = store.action(id) else { return }
        guard AXIsProcessTrusted() else {
            hud.show("Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik'te Claude Çeviri'yi aç", for: 6)
            askForPermission()
            return
        }
        busy = true
        popup.hide()
        // Örneğin ⌃ basılıyken ⌘C göndermek ⌃⌘C sayılır, bırakılmasını bekle.
        let released = { CGEventSource.flagsState(.hidSystemState).isDisjoint(with: [.maskControl, .maskAlternate, .maskShift]) }
        wait(upTo: 1.5, for: released) { _ in self.copySelection(for: action) }
    }

    private func copySelection(for action: Action) {
        let pasteboard = NSPasteboard.general
        let snapshot = ClipboardSnapshot(pasteboard)
        let before = pasteboard.changeCount
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        pressCommand(kVK_ANSI_C)
        wait(upTo: 0.8, for: { pasteboard.changeCount != before }) { copied in
            let text = copied ? pasteboard.string(forType: .string) ?? "" : ""
            if copied { snapshot.restore(to: pasteboard) }
            guard !text.isBlank else {
                self.busy = false
                self.hud.show("Önce bir metin seç", for: 2)
                return
            }
            self.hud.show("\(action.name) hazırlanıyor…", for: nil)
            self.pool.run(action, on: text) { result in
                self.busy = false
                switch result {
                case .success(let output): self.deliver(output, of: action, original: text, target: target)
                case .failure(let failure): self.hud.show("\(action.name) olmadı: \(failure.message)", for: 6)
                }
            }
        }
    }

    private func deliver(_ output: String, of action: Action, original: String, target: pid_t?) {
        // Sonuç hep panoda kalır: seçim yazılamayan bir yerdeyse de kaybolmaz.
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let sameApp = NSWorkspace.shared.frontmostApplication?.processIdentifier == target
        guard action.output == .replace, sameApp else {
            pasteboard.setString(output, forType: .string)
            hud.hide()
            popup.show(output, title: action.name,
                       note: action.output == .popup ? "Panoya kopyalandı" : "Pencere değiştiği için yapıştırılmadı, panoya kopyalandı")
            return
        }
        // Seçimin başındaki ve sonundaki boşlukları koru.
        let leading = original.prefix { $0.isWhitespace }
        let trailing = String(original.reversed().prefix { $0.isWhitespace }.reversed())
        pasteboard.setString(leading + output + trailing, forType: .string)
        pressCommand(kVK_ANSI_V)
        guard action.notifies else { return hud.hide() }
        let preview = output.count > 300 ? output.prefix(300) + "…" : output[...]
        hud.show("✓ \(action.name) tamam, panoya da kopyalandı\n\n\(preview)", for: min(8, max(3, Double(preview.count) / 25)))
    }
}

// MARK: - Giriş

signal(SIGPIPE, SIG_IGN)

// Test modu: `--run proof` stdin'i uygulamayla aynı yoldan işler.
if let flag = CommandLine.arguments.firstIndex(of: "--run"), CommandLine.arguments.count > flag + 1 {
    let wanted = CommandLine.arguments[flag + 1]
    guard let action = Store().actions.first(where: { $0.id == wanted || $0.name == wanted }) else {
        print("HATA: \"\(wanted)\" adında işlev yok")
        exit(1)
    }
    let text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let pool = WorkerPool()
    pool.recipes = { [action.recipe] }
    pool.warmUp()
    DispatchQueue.main.asyncAfter(deadline: .now() + (CommandLine.arguments.contains("--warm") ? 4 : 0)) {
        let start = Date()
        pool.run(action, on: text) { result in
            pool.shutDown()
            FileHandle.standardError.write(Data(String(format: "[%.2f sn]\n", Date().timeIntervalSince(start)).utf8))
            switch result {
            case .success(let output): print(output); exit(0)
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
