import AVFoundation
import Speech

/// Fortlaufende Spracherkennung auf dem Gerät.
/// Liefert Zwischenstände und nach einer Sprechpause einen fertigen Abschnitt.
/// Genutzt von Untertiteln, Prompter, Assistent und Schritt-Modus.
@MainActor
final class SpeechListener {
    enum Event {
        case partial(String)
        case final(String)
    }

    private(set) var running = false { didSet { if running != oldValue { Self.activeCount += running ? 1 : -1 } } }
    /// Wie viele Erkennungen gerade das Mikrofon nutzen (für die Sprachausgabe).
    static var activeCount = 0
    /// Nach dieser Pause gilt ein Abschnitt als fertig.
    var pause: Duration

    private var engine = AVAudioEngine()
    private var starting = false
    private let box = SpeechRequestBox()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Task<Void, Never>?
    private var partial = ""
    private var handler: ((Event) -> Void)?

    init(pause: Duration = .seconds(1.4)) {
        self.pause = pause
    }

    /// Startet das Zuhören. Gibt bei einem Fehler eine Meldung zurück, sonst nil.
    func start(locale: String, handler: @escaping (Event) -> Void) async -> String? {
        guard !running else { return nil }
        guard await Self.authorize() else {
            return "Mikrofon oder Spracherkennung nicht erlaubt (Einstellungen → RMax2Hub)."
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
            return "Spracherkennung für \(locale) nicht verfügbar."
        }
        guard !starting else { return nil }
        starting = true
        defer { starting = false }
        self.recognizer = recognizer
        self.handler = handler
        do {
            try await AudioSessionControl.activate(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker])
            // Nach Sprachausgabe oder Wechsel des Mikrofons (z. B. Brille per USB-C) ändert sich das
            // Hardware-Format. Eine wiederverwendete Engine kennt noch das alte und der Tap stürzt ab.
            // Deshalb jedes Mal eine frische Engine und das aktuelle Format der Hardware.
            engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.inputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                return "Kein Mikrofon verfügbar."
            }
            let box = box
            // Die werfende Variante hat noch keine eigene Swift-Hülle. Weil der Fehler-Parameter nicht
            // am Ende steht, importiert Swift ihn als Platzhalter `error: ()`; geworfen wird trotzdem.
            try input.__installTap(onBus: 0, bufferSize: 1024, format: format, error: ()) { buffer, _ in
                box.append(buffer)
            }
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            return "Audio konnte nicht gestartet werden: \(error.localizedDescription)"
        }
        running = true
        beginSegment()
        return nil
    }

    /// Beendet das Zuhören; ein angefangener Abschnitt wird noch als fertig gemeldet.
    func stop() {
        guard running else { return }
        running = false
        silenceTimer?.cancel()
        task?.cancel()
        task = nil
        box.set(nil)
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        finish()
        handler = nil
        AudioSessionControl.deactivate()
    }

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
        if let text, text != partial {
            partial = text
            handler?(.partial(text))
        }
        if isFinal || failed {
            silenceTimer?.cancel()
            finish()
            beginSegment()
            return
        }
        silenceTimer?.cancel()
        let pause = pause
        silenceTimer = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.box.endAudio()
        }
    }

    private func finish() {
        let text = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        partial = ""
        if !text.isEmpty { handler?(.final(text)) }
    }

    private static func authorize() async -> Bool {
        let speech = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// Zerlegt Text in vergleichbare Wörter (klein, ohne Akzente und Satzzeichen).
    nonisolated static func keys(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}

/// Hält die aktuelle Erkennungsanfrage; der Audio-Tap läuft auf einem fremden Thread.
private final class SpeechRequestBox: @unchecked Sendable {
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
