// Ayarlar penceresi: solda işlevler, sağda seçili işlevin ayarları.
// Not: `@State` yeni SDK'larda tam Xcode ister; yalnızca komut satırı araçlarıyla
// derlenebilsin diye pencere durumu ObservableObject'lerde tutulur.
import SwiftUI

final class SettingsState: ObservableObject {
    @Published var selection: String?
    @Published var confirmsDeletion = false
}

private final class RecorderState: ObservableObject {
    @Published var monitor: Any?
    @Published var problem: String?
}

struct SettingsView: View {
    @ObservedObject var store: Store
    let hotkeys: HotkeyCenter
    @StateObject private var state = SettingsState()

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 200)
            Divider()
            if let id = state.selection, store.action(id) != nil {
                ActionForm(action: binding(id), store: store, hotkeys: hotkeys).id(id)
            } else {
                Text("Soldan bir işlev seç").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 740, idealWidth: 780, minHeight: 540, idealHeight: 600)
        .onAppear { state.selection = state.selection ?? store.actions.first?.id }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(store.actions, selection: $state.selection) { action in
                HStack {
                    Text(action.name.isBlank ? "Adsız" : action.name).lineLimit(1)
                    Spacer()
                    Text(action.hotkey?.label ?? "").foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 4) {
                Button { state.selection = store.addAction() } label: { Image(systemName: "plus").frame(width: 24, height: 24) }
                    .help("Yeni işlev ekle")
                Button { state.confirmsDeletion = true } label: { Image(systemName: "minus").frame(width: 24, height: 24) }
                    .help("Seçili işlevi sil")
                    .disabled(state.selection == nil || store.actions.count < 2)
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
        .confirmationDialog("\"\(state.selection.flatMap(store.action)?.name ?? "")\" silinsin mi?", isPresented: $state.confirmsDeletion) {
            Button("Sil", role: .destructive) {
                let removed = state.selection
                state.selection = store.actions.first { $0.id != removed }?.id
                store.actions.removeAll { $0.id == removed }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Kısayolu ve prompt'u da silinir.")
        }
    }

    private func binding(_ id: String) -> Binding<Action> {
        // Silinme anında form hâlâ ekranda olabilir; dizin yerine kimlikle eriş.
        Binding(
            get: { store.action(id) ?? .translate },
            set: { value in
                if let index = store.actions.firstIndex(where: { $0.id == id }) { store.actions[index] = value }
            })
    }
}

private struct ActionForm: View {
    @Binding var action: Action
    let store: Store
    let hotkeys: HotkeyCenter

    private static let models = [("sonnet", "Sonnet (önerilen)"), ("haiku", "Haiku"), ("opus", "Opus"), ("fable", "Fable")]
    private static let efforts = [("low", "Düşük (en hızlı)"), ("medium", "Orta"), ("high", "Yüksek"),
                                  ("xhigh", "Çok yüksek"), ("max", "En yüksek (en yavaş)")]
    private var defaultPrompt: String? { Action.builtIn.first { $0.id == action.id }?.prompt }

    var body: some View {
        Form {
            Section {
                TextField("Ad", text: $action.name)
                LabeledContent("Kısayol") { HotkeyRecorder(action: $action, store: store, hotkeys: hotkeys) }
                Picker("Sonuç", selection: $action.output) {
                    ForEach(Action.Output.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if action.output == .replace {
                    Toggle("Bitince bildirim göster", isOn: $action.notifies)
                }
                Picker("Model", selection: $action.model) {
                    ForEach(Self.models, id: \.0) { Text($0.1).tag($0.0) }
                    if !Self.models.contains(where: { $0.0 == action.model }) { Text(action.model).tag(action.model) }
                }
                Picker("Reasoning", selection: $action.effort) {
                    ForEach(Self.efforts, id: \.0) { Text($0.1).tag($0.0) }
                }
            } footer: {
                Text("Sonuç her iki durumda da panoya kopyalanır.").foregroundStyle(.secondary)
            }
            Section {
                TextEditor(text: $action.prompt)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 240)
            } header: {
                HStack {
                    Text("Prompt")
                    Spacer()
                    if let defaultPrompt, defaultPrompt != action.prompt {
                        Button("Varsayılana dön") { action.prompt = defaultPrompt }.controlSize(.small)
                    }
                }
            } footer: {
                Text("Seçili metne ne yapılacağını yaz, Türkçe de olur. Değişiklikler hemen geçerli olur.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Tıklayınca dinlemeye başlar, basılan tuşları kısayol olarak kaydeder.
private struct HotkeyRecorder: View {
    @Binding var action: Action
    let store: Store
    let hotkeys: HotkeyCenter
    @StateObject private var state = RecorderState()

    var body: some View {
        HStack(spacing: 8) {
            if let problem = state.problem { Text(problem).font(.callout).foregroundStyle(.red) }
            Button(state.monitor != nil ? "Tuşlara bas…" : action.hotkey?.label ?? "Kısayol ata") {
                state.monitor == nil ? start() : stop()
            }
            .help("Tıkla, sonra yeni kısayola bas. Vazgeçmek için Esc.")
            if action.hotkey != nil, state.monitor == nil {
                Button { action.hotkey = nil; state.problem = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Kısayolu kaldır")
            }
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        state.problem = nil
        hotkeys.unregisterAll() // var olan kısayollar kayıt sırasında çalışmasın
        state.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            record(event)
            return nil
        }
    }

    private func stop() {
        guard let monitor = state.monitor else { return }
        NSEvent.removeMonitor(monitor)
        state.monitor = nil
        if hotkeys.register(store.actions).contains(where: { $0.id == action.id }) {
            state.problem = "Bu kısayol alınamadı"
        }
    }

    private func record(_ event: NSEvent) {
        if event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty { return stop() }
        do {
            let hotkey = try Hotkey(event: event)
            if let other = store.actions.first(where: { $0.id != action.id && $0.hotkey?.sameKeys(as: hotkey) == true }) {
                throw Failure(message: "\(hotkey.label) zaten \"\(other.name)\" için kullanılıyor")
            }
            state.problem = nil
            action.hotkey = hotkey
            stop()
        } catch {
            state.problem = (error as? Failure)?.message
        }
    }
}
