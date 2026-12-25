// Pano ve klavye yardımcıları.
import AppKit
import Carbon.HIToolbox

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

/// Genel kısayolları kaydeder ve basılanı işlev kimliğiyle bildirir.
final class HotkeyCenter {
    var onPress: ((String) -> Void)?
    private var refs: [EventHotKeyRef] = []
    private var ids: [UInt32: String] = [:]

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let center = Unmanaged<HotkeyCenter>.fromOpaque(context!).takeUnretainedValue()
            if let id = center.ids[pressed.id] { center.onPress?(id) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Eskileri bırakıp verilenleri kaydeder; alınamayanları döndürür.
    @discardableResult
    func register(_ actions: [Action]) -> [Action] {
        unregisterAll()
        var failed: [Action] = []
        for (index, action) in actions.enumerated() {
            guard let hotkey = action.hotkey else { continue }
            let number = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, EventHotKeyID(signature: 0x434C4356, id: number),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                ids[number] = action.id
            } else { failed.append(action) }
        }
        return failed
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        ids = [:]
    }
}

extension Hotkey {
    private static let specialKeys: [Int: String] = [
        kVK_Space: "Boşluk", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// Basılan tuştan kısayol üretir; kısayol olamayacaksa nedenini fırlatır.
    init(event: NSEvent) throws {
        let flags = event.modifierFlags
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        let code = Int(event.keyCode)
        let special = Hotkey.specialKeys[code]
        let isFunctionKey = special?.first == "F"
        guard isFunctionKey || modifiers & (controlKey | optionKey | cmdKey) != 0 else {
            throw Failure(message: "⌃, ⌥ veya ⌘ ile birlikte bas")
        }
        if modifiers == cmdKey, [kVK_ANSI_C, kVK_ANSI_V].contains(code) {
            throw Failure(message: "⌘C ve ⌘V kullanılamaz")
        }
        let letter = (event.characters(byApplyingModifiers: []) ?? "").uppercased(with: .current)
        guard let key = special ?? (letter.isBlank ? nil : letter) else { throw Failure(message: "Bu tuş kullanılamaz") }
        self.init(keyCode: UInt32(code), modifiers: UInt32(modifiers), key: key)
    }
}
