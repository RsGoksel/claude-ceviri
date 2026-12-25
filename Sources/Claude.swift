// Claude Code'u abonelik girişiyle arka planda çalıştırır.
import Foundation

/// Claude Code'un resmi kurucu, Homebrew ve npm ile kurulduğu yerler.
func findClaude() -> URL? {
    ["\(home.path)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
        .map { URL(fileURLWithPath: $0) }
}

final class Worker {
    struct Recipe: Hashable { let model, effort: String }

    let recipe: Recipe
    let born = Date()
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private var completion: ((Result<String, Failure>) -> Void)?

    var isAlive: Bool { process.isRunning }

    init(_ recipe: Recipe) throws {
        self.recipe = recipe
        let workDir = configDir.appendingPathComponent("workdir")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        guard let claude = findClaude() else { throw Failure(message: "Claude Code bulunamadı, önce onu kur") }
        process.executableURL = claude
        process.currentDirectoryURL = workDir
        process.arguments = [
            "-p", "--model", recipe.model, "--effort", recipe.effort,
            "--tools", "", "--strict-mcp-config", "--setting-sources", "",
            "--disable-slash-commands", "--no-session-persistence",
            "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--system-prompt", Prompts.system,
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

    func run(prompt: String, on text: String, completion: @escaping (Result<String, Failure>) -> Void) {
        self.completion = completion
        let content = "<instructions>\n\(prompt)\n</instructions>\n\n<text>\n\(text)\n</text>"
        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": content],
        ]
        do {
            var line = try JSONSerialization.data(withJSONObject: message)
            line.append(0x0A)
            try input.fileHandleForWriting.write(contentsOf: line)
        } catch {
            finish(.failure(Failure(message: "Claude'a yazılamadı")))
            return
        }
        // Uzun metinlere ve yüksek reasoning düzeylerine daha çok süre tanı.
        let patience: Double = ["high": 2.0, "xhigh": 4.0, "max": 8.0][recipe.effort] ?? 1
        let limit = (30 + Double(text.count) / 100) * patience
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

/// Her model için bir süreci hep hazır tutar; kullanılanın yerine hemen yenisini açar.
/// Prompt mesajla birlikte gittiği için aynı modeli kullanan işlevler tek süreci paylaşır.
final class WorkerPool {
    var recipes: () -> Set<Worker.Recipe> = { [] }
    private var idle: [Worker.Recipe: Worker] = [:]

    func warmUp() {
        let wanted = recipes()
        for (recipe, worker) in idle where !wanted.contains(recipe) || !worker.isAlive || Date().timeIntervalSince(worker.born) > 4 * 3600 {
            worker.stop()
            idle[recipe] = nil
        }
        for recipe in wanted where idle[recipe] == nil { idle[recipe] = try? Worker(recipe) }
    }

    func run(_ action: Action, on text: String, completion: @escaping (Result<String, Failure>) -> Void) {
        guard !action.prompt.isBlank else {
            completion(.failure(Failure(message: "\"\(action.name)\" için prompt boş, Ayarlar'dan yaz")))
            return
        }
        warmUp()
        do {
            let worker = try idle.removeValue(forKey: action.recipe) ?? Worker(action.recipe)
            // Kapanış worker'ı iş bitene kadar canlı tutar.
            worker.run(prompt: action.prompt, on: text) { result in
                withExtendedLifetime(worker) { completion(result) }
            }
        } catch {
            completion(.failure(error as? Failure ?? Failure(message: "claude başlatılamadı: \(error.localizedDescription)")))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.warmUp() }
    }

    func shutDown() { idle.values.forEach { $0.stop() } }
}

extension Action {
    var recipe: Worker.Recipe { Worker.Recipe(model: model, effort: effort) }
}
