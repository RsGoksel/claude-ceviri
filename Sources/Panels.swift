// Alttaki bilgi balonu ve sonuç popup'ı.
import AppKit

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

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true } // metin seçilip kopyalanabilsin
}

/// Sonucu imlecin yanında gösterir. Dışarı tıklayınca ya da Esc ile kapanır.
final class ResultPopup {
    private static let width: CGFloat = 480
    private let panel: NSPanel
    private let title = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var monitors: [Any] = []

    init() {
        panel = KeyablePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Kapat")!, target: self, action: #selector(hide))
        close.isBordered = false
        close.contentTintColor = .secondaryLabelColor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        textView.isEditable = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 14)
        textView.textColor = .labelColor
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0

        for view in [title, close, scroll, note] {
            view.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            title.topAnchor.constraint(equalTo: background.topAnchor, constant: 12),
            close.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            close.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -8),
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: note.topAnchor, constant: -8),
            note.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            note.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            note.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -12),
        ])
        panel.contentView = background
    }

    func show(_ text: String, title: String, note: String) {
        self.title.stringValue = title
        self.note.stringValue = note
        textView.string = text
        textView.scroll(.zero)
        let bounds = NSAttributedString(string: text, attributes: [.font: textView.font!])
            .boundingRect(with: NSSize(width: Self.width - 32, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let size = NSSize(width: Self.width, height: min(max(ceil(bounds.height) + 4, 20), 420) + 72)

        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(mouse.x + 8, area.minX + 8), area.maxX - size.width - 8)
        let y = min(max(mouse.y - size.height - 16, area.minY + 8), area.maxY - size.height - 8)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        panel.orderFrontRegardless()
        watchForDismissal()
    }

    var contentView: NSView { panel.contentView! }

    @objc func hide() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel.orderOut(nil)
    }

    private func watchForDismissal() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.hide() },
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { self?.hide() }
            },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53, self?.panel.isKeyWindow == true else { return event }
                self?.hide()
                return nil
            },
        ].compactMap { $0 }
    }
}
