import FoundationModels
import SwiftUI

/// Sprachassistent: Frage per Stimme oder Tastatur, Antwort erscheint in der Brille.
/// Nutzt Apple Intelligence auf dem iPhone oder, je nach Einstellung, Claude bzw. OpenAI mit eigenem API-Key.
@MainActor
@Observable
final class AssistantModel {
    var question = ""
    var locale = Stored.string("assistant.locale", "de-DE") { didSet { Stored.set(locale, "assistant.locale") } }
    var speakAnswers = Stored.bool("assistant.speak", false) { didSet { Stored.set(speakAnswers, "assistant.speak") } }
    /// Freihändig: hört automatisch zu, sobald der Assistent aktiv ist, und nach jeder Antwort erneut.
    var handsFree = Stored.bool("assistant.handsFree", true) {
        didSet {
            Stored.set(handsFree, "assistant.handsFree")
            if handsFree && active && !busy { startListening() }
        }
    }
    private(set) var answer = ""
    private(set) var listening = false
    private(set) var busy = false
    private(set) var errorText: String?
    private(set) var exchanges: [(question: String, answer: String)] = []

    private let listener = SpeechListener(pause: .seconds(1.2))
    private var session: LanguageModelSession?
    private var answerTask: Task<Void, Never>?
    /// true, solange der Assistent in der Brille angezeigt wird.
    private var active = false
    /// Beim ersten Wort einer neuen Frage die alte Antwort ausblenden.
    private var clearOnSpeech = false

    private static let instructions = """
        Du bist ein hilfreicher Assistent. Deine Antworten erscheinen in einer Datenbrille. \
        Antworte kurz und klar in höchstens drei Sätzen, ohne Markdown, ohne Aufzählungszeichen. \
        Antworte in der Sprache der Frage.
        """

    var provider: AIProvider { AISettings.shared.provider }

    var availabilityText: String? {
        if provider != .apple {
            if !AISettings.shared.hasConsent(for: provider) {
                return "Für \(provider.title) fehlt deine Zustimmung (Mehr → Einstellungen)."
            }
            return AISettings.shared.key(for: provider).isEmpty
                ? "Für \(provider.title) fehlt der API-Key (Mehr → Einstellungen)." : nil
        }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence in den Einstellungen einschalten."
        case .unavailable(.modelNotReady): return "Das Sprachmodell wird noch geladen. Bitte später erneut versuchen."
        case .unavailable(.deviceNotEligible): return "Dieses iPhone unterstützt Apple Intelligence nicht."
        case .unavailable: return "Das Sprachmodell ist gerade nicht verfügbar."
        }
    }

    /// Assistent wird angezeigt: freihändig sofort zuhören.
    func activate() {
        active = true
        if handsFree { startListening() }
    }

    func deactivate() {
        active = false
        stopListening()
        Speaker.shared.stop()
    }

    func toggleListening() { listening ? stopListening() : startListening() }

    func startListening() {
        guard !listening, !busy else { return }
        Speaker.shared.stop()
        errorText = nil
        clearOnSpeech = true
        listening = true
        let handler: (SpeechListener.Event) -> Void = { [weak self] in self?.heard($0) }
        Task {
            if let error = await listener.start(locale: locale, handler: handler) {
                errorText = error
                listening = false
            }
        }
    }

    func stopListening() {
        listening = false
        listener.stop()
    }

    private func heard(_ event: SpeechListener.Event) {
        switch event {
        case .partial(let text):
            if clearOnSpeech {
                clearOnSpeech = false
                answer = ""
            }
            question = text
        case .final(let text):
            question = text
            stopListening()
            if SpeechListener.keys(text) == ["neues", "gesprach"] {
                newConversation()
                listenAgain()
            } else {
                ask()
            }
        }
    }

    /// Freihändig: nach der Antwort (bzw. nach dem Vorlesen) wieder zuhören.
    private func listenAgain() {
        guard handsFree, active else { return }
        startListening()
    }

    func ask() {
        let prompt = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !busy else { return }
        if let unavailable = availabilityText {
            errorText = unavailable
            return
        }
        answerTask?.cancel()
        busy = true
        answer = ""
        errorText = nil
        let stream = responseStream(for: prompt)
        answerTask = Task {
            defer { busy = false }
            do {
                for try await text in stream {
                    answer = text
                }
                exchanges.append((prompt, answer))
                busy = false
                if speakAnswers {
                    Speaker.shared.say(answer, language: locale) { self.listenAgain() }
                } else {
                    listenAgain()
                }
            } catch {
                errorText = "Keine Antwort: \(error.localizedDescription)"
                busy = false
                listenAgain()
            }
        }
    }

    /// Antwort als Stream des bisherigen Gesamttexts, vom eingestellten Anbieter.
    private func responseStream(for prompt: String) -> AsyncThrowingStream<String, Error> {
        let settings = AISettings.shared
        if provider != .apple {
            return CloudChat.stream(provider: provider, key: settings.key(for: provider),
                                    model: settings.model(for: provider), system: Self.instructions,
                                    history: exchanges.map { CloudChat.Turn(question: $0.question, answer: $0.answer) },
                                    prompt: prompt)
        }
        let session = session ?? LanguageModelSession(instructions: Self.instructions)
        self.session = session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await snapshot in session.streamResponse(to: prompt) {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func newConversation() {
        answerTask?.cancel()
        session = nil
        exchanges = []
        question = ""
        answer = ""
        Speaker.shared.stop()
    }
}

struct AssistantControls: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var model = hub.assistant
        Section {
            Button { model.toggleListening() } label: {
                Label(model.listening ? "Zuhören beenden" : "Frage stellen",
                      systemImage: model.listening ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.headline)
            }
            HStack {
                TextField("Oder hier tippen …", text: $model.question, axis: .vertical)
                    .submitLabel(.send)
                    .onSubmit { model.ask() }
                Button { model.ask() } label: { Image(systemName: "paperplane.fill") }
                    .disabled(model.question.isEmpty || model.busy)
            }
            Picker("Sprache", selection: $model.locale) {
                ForEach(CaptionsModel.sourceLanguages, id: \.self) { Text(CaptionsControls.name($0)).tag($0) }
            }
            Toggle("Freihändig (hört automatisch zu)", isOn: $model.handsFree)
            Toggle("Antworten vorlesen", isOn: $model.speakAnswers)
            NavigationLink {
                SettingsView()
            } label: {
                LabeledContent("KI", value: model.provider.title)
            }
            Button("Neues Gespräch", role: .destructive) { model.newConversation() }
                .disabled(model.exchanges.isEmpty && model.answer.isEmpty)
        } footer: {
            if let error = model.errorText ?? model.availabilityText {
                Text(error).foregroundStyle(.red)
            } else {
                Text("Freihändig hört der Assistent zu, sobald er angezeigt wird, und nach jeder Antwort erneut. „Neues Gespräch“ sagen setzt zurück. "
                     + (model.provider == .apple ? "Läuft komplett auf dem iPhone, ohne Cloud."
                                                 : "Fragen gehen an \(model.provider.title)."))
            }
        }
        if !model.exchanges.isEmpty {
            Section("Verlauf") {
                ForEach(Array(model.exchanges.enumerated().reversed()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.question).font(.headline)
                        Text(item.answer).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct AssistantGlasses: View {
    let model: AssistantModel

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if model.question.isEmpty && model.answer.isEmpty {
                Label("Frage am iPhone stellen", systemImage: "sparkles")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 18) {
                    Image(systemName: model.listening ? "waveform" : "person.fill")
                        .symbolEffect(.variableColor, isActive: model.listening)
                    Text(model.question).lineLimit(2)
                }
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                if model.busy && model.answer.isEmpty {
                    ProgressView().controlSize(.extraLarge).tint(.white)
                }
                Text(model.answer)
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(8)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 80)
        .padding(.vertical, 60)
    }
}
