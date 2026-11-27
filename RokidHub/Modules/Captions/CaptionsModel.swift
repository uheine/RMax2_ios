import Foundation
import FoundationModels
import SwiftUI
import Translation

/// Live-Untertitel: Mikrofon → Spracherkennung (auf dem Gerät) → optional Übersetzung.
@MainActor
@Observable
final class CaptionsModel {
    static let sourceLanguages = ["en-US", "de-DE", "fr-FR", "es-ES", "it-IT", "pl-PL", "ru-RU", "tr-TR"]
    static let targetLanguages = ["", "de", "en", "fr", "es", "it", "pl", "ru", "tr"]

    enum Position: String, CaseIterable, Identifiable {
        case bottom = "Unten", center = "Mitte", top = "Oben"
        var id: String { rawValue }
    }

    struct Entry: Codable, Identifiable {
        var id = UUID()
        var date = Date()
        var text: String
        var translation: String?
    }

    var sourceLocale = Stored.string("captions.source", "en-US") {
        didSet {
            Stored.set(sourceLocale, "captions.source")
            if running { restart() }
            updateTranslationConfig()
        }
    }
    /// Leer = keine Übersetzung.
    var targetLanguage = Stored.string("captions.target", "de") {
        didSet {
            Stored.set(targetLanguage, "captions.target")
            updateTranslationConfig()
        }
    }
    var fontSize = Stored.double("captions.font", 54) { didSet { Stored.set(fontSize, "captions.font") } }
    var position = Stored.value("captions.position", Position.bottom) { didSet { Stored.set(position, "captions.position") } }
    /// Wie viele fertige Zeilen über dem aktuellen Satz stehen bleiben.
    var contextLines = Stored.double("captions.context", 2) { didSet { Stored.set(contextLines, "captions.context") } }
    var showSummaryInGlasses = false

    private(set) var running = false
    private(set) var history: [Entry] = Stored.codable("captions.history", [])
    private(set) var partial = ""
    private(set) var errorText: String?
    private(set) var translationConfig: TranslationSession.Configuration?
    private(set) var summary: String?
    private(set) var summarizing = false

    private let listener = SpeechListener()
    private var translationQueue: AsyncStream<(UUID, String)>.Continuation?

    init() { updateTranslationConfig() }

    var lines: [String] { history.map(\.text) }
    var lastTranslation: String? { history.last(where: { $0.translation != nil })?.translation }

    func toggle() {
        if running { stop() } else { Task { await start() } }
    }

    func clear() {
        history = []
        partial = ""
        summary = nil
        save()
    }

    func start() async {
        errorText = nil
        if let error = await listener.start(locale: sourceLocale, handler: { [weak self] in self?.heard($0) }) {
            errorText = error
            return
        }
        running = true
    }

    func stop() {
        guard running else { return }
        running = false
        listener.stop()
        partial = ""
        save()
    }

    private func restart() {
        stop()
        Task { await start() }
    }

    private func heard(_ event: SpeechListener.Event) {
        switch event {
        case .partial(let text): partial = text
        case .final(let text):
            partial = ""
            let entry = Entry(text: text)
            history.append(entry)
            if history.count > 500 { history.removeFirst(history.count - 500) }
            translationQueue?.yield((entry.id, text))
            if history.count % 10 == 0 { save() }
        }
    }

    private func save() { Stored.setCodable(history, "captions.history") }

    /// Mitschrift als Text zum Teilen.
    var transcript: String {
        history.map { entry in
            var line = "[\(entry.date.formatted(date: .omitted, time: .shortened))] \(entry.text)"
            if let translation = entry.translation { line += "\n    → \(translation)" }
            return line
        }
        .joined(separator: "\n")
    }

    // MARK: Zusammenfassung (Sprachmodell auf dem Gerät)

    var summaryAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    func summarize() async {
        guard !history.isEmpty, !summarizing else { return }
        guard summaryAvailable else {
            errorText = "Apple Intelligence ist auf diesem iPhone nicht verfügbar oder nicht eingeschaltet."
            return
        }
        summarizing = true
        defer { summarizing = false }
        let session = LanguageModelSession(instructions: """
            Du fasst Mitschriften von Gesprächen zusammen. Antworte auf Deutsch in höchstens fünf kurzen \
            Stichpunkten, die mit „• “ beginnen. Kein Markdown.
            """)
        let text = history.suffix(200).map(\.text).joined(separator: "\n")
        do {
            summary = try await session.respond(to: text).content
        } catch {
            errorText = "Zusammenfassung fehlgeschlagen: \(error.localizedDescription)"
        }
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
        translationConfig = .init(source: source, target: target)
    }

    /// Läuft, solange die Konfiguration gilt; übersetzt jede fertige Zeile.
    func runTranslation(with session: TranslationSession) async {
        let (stream, continuation) = AsyncStream<(UUID, String)>.makeStream()
        translationQueue = continuation
        for await (id, line) in stream {
            do {
                let response = try await session.translate(line)
                if let index = history.firstIndex(where: { $0.id == id }) {
                    history[index].translation = response.targetText
                }
            } catch {
                errorText = "Übersetzung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }
}
