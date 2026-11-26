import AVFoundation
import Speech
import SwiftUI
import Translation

/// Live-Untertitel: Mikrofon → Spracherkennung (auf dem Gerät) → optional Übersetzung.
@MainActor
@Observable
final class CaptionsModel {
    static let sourceLanguages = ["de-DE", "en-US", "fr-FR", "es-ES", "it-IT", "tr-TR"]
    static let targetLanguages = ["", "de", "en", "fr", "es", "it", "tr"]

    var sourceLocale = "de-DE" { didSet { if running { restart() } } }
    /// Leer = keine Übersetzung.
    var targetLanguage = "" { didSet { updateTranslationConfig() } }
    var fontSize: Double = 54
    private(set) var running = false
    private(set) var lines: [String] = []
    private(set) var partial = ""
    private(set) var translations: [String] = []
    private(set) var errorText: String?
    private(set) var translationConfig: TranslationSession.Configuration?

    private let engine = AVAudioEngine()
    private let box = RequestBox()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Task<Void, Never>?
    private var translationQueue: AsyncStream<String>.Continuation?

    func toggle() {
        if running { stop() } else { Task { await start() } }
    }

    func clear() {
        lines = []
        translations = []
        partial = ""
    }

    func start() async {
        errorText = nil
        guard await Self.authorize() else {
            errorText = "Mikrofon oder Spracherkennung nicht erlaubt (Einstellungen → RokidHub)."
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: sourceLocale)), recognizer.isAvailable else {
            errorText = "Spracherkennung für \(sourceLocale) nicht verfügbar."
            return
        }
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            let box = box
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                box.append(buffer)
            }
            engine.prepare()
            try engine.start()
        } catch {
            errorText = "Audio konnte nicht gestartet werden: \(error.localizedDescription)"
            return
        }
        running = true
        updateTranslationConfig()
        beginSegment()
    }

    func stop() {
        guard running else { return }
        running = false
        silenceTimer?.cancel()
        task?.cancel()
        task = nil
        box.set(nil)
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        commit(partial)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func restart() {
        stop()
        Task { await start() }
    }

    /// Ein Segment = eine Erkennungsanfrage. Nach einer Sprechpause wird es abgeschlossen,
    /// damit Zeilen zügig fertig werden (und übersetzt werden können).
    private func beginSegment() {
        guard running, let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        box.set(request)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in self?.handle(text: text, isFinal: isFinal, failed: failed) }
        }
    }

    private func handle(text: String?, isFinal: Bool, failed: Bool) {
        guard running else { return }
        if let text { partial = text }
        if isFinal || failed {
            silenceTimer?.cancel()
            commit(partial)
            beginSegment()
            return
        }
        silenceTimer?.cancel()
        silenceTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            self?.box.endAudio()
        }
    }

    private func commit(_ text: String) {
        partial = ""
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        lines.append(line)
        if lines.count > 20 { lines.removeFirst(lines.count - 20) }
        translationQueue?.yield(line)
    }

    // MARK: Übersetzung

    private func updateTranslationConfig() {
        guard !targetLanguage.isEmpty else {
            translationConfig = nil
            return
        }
        let source = Locale.Language(identifier: String(sourceLocale.prefix(2)))
        let target = Locale.Language(identifier: targetLanguage)
        guard source.minimalIdentifier != target.minimalIdentifier else {
            translationConfig = nil
            return
        }
        translations = []
        translationConfig = .init(source: source, target: target)
    }

    /// Läuft, solange die Konfiguration gilt; übersetzt jede fertige Zeile.
    func runTranslation(with session: TranslationSession) async {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        translationQueue = continuation
        for await line in stream {
            do {
                let response = try await session.translate(line)
                translations.append(response.targetText)
                if translations.count > 20 { translations.removeFirst(translations.count - 20) }
            } catch {
                errorText = "Übersetzung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    private static func authorize() async -> Bool {
        let speech = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}

/// Hält die aktuelle Erkennungsanfrage; der Audio-Tap läuft auf einem fremden Thread.
private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ new: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock {
            request?.endAudio()
            request = new
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) { lock.withLock { request?.append(buffer) } }
    func endAudio() { lock.withLock { request?.endAudio() } }
}
