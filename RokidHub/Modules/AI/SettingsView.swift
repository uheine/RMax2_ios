import SwiftUI

/// Einstellungen: welche KI der Assistent nutzt und mit welchem API-Key.
struct SettingsView: View {
    @State private var settings = AISettings.shared
    @State private var testResult: String?
    @State private var testing = false
    /// Anbieter, für den gerade die Zustimmung abgefragt wird.
    @State private var askingConsent: AIProvider?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Anbieter", selection: providerSelection) {
                    ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("KI für den Assistenten")
            } footer: {
                Text(footer)
            }

            if settings.provider == .claude {
                keySection(key: $settings.claudeKey, model: $settings.claudeModel, provider: .claude,
                           consoleURL: "https://console.anthropic.com/settings/keys")
            }
            if settings.provider == .openai {
                keySection(key: $settings.openAIKey, model: $settings.openAIModel, provider: .openai,
                           consoleURL: "https://platform.openai.com/api-keys")
            }
        }
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.provider) { testResult = nil }
        .alert(consentTitle, isPresented: consentShown, presenting: askingConsent) { provider in
            Button("Zustimmen") {
                settings.setConsent(true, for: provider)
                settings.provider = provider
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { provider in
            Text(consentMessage(provider))
        }
    }

    /// Wechsel auf Claude oder OpenAI erst nach ausdrücklicher Zustimmung.
    private var providerSelection: Binding<AIProvider> {
        Binding {
            settings.provider
        } set: { new in
            if settings.hasConsent(for: new) {
                settings.provider = new
            } else {
                askingConsent = new
            }
        }
    }

    private var consentShown: Binding<Bool> {
        Binding { askingConsent != nil } set: { if !$0 { askingConsent = nil } }
    }

    private var consentTitle: String {
        "Fragen an \(askingConsent?.company ?? "") senden?"
    }

    private func consentMessage(_ provider: AIProvider) -> String {
        "Mit \(provider.title) schickt RMax2Hub alles, was du den Assistenten fragst, zusammen mit dem bisherigen "
            + "Gesprächsverlauf an \(provider.company). Dafür gelten die Datenschutzbestimmungen von \(provider.company). "
            + "Spracherkennung, Übersetzung und alle anderen Funktionen bleiben auf dem iPhone. "
            + "Du kannst jederzeit zu Apple Intelligence zurückwechseln."
    }

    private var footer: String {
        switch settings.provider {
        case .apple:
            "Läuft auf dem iPhone, ohne Konto und ohne Internet. Braucht ein iPhone mit Apple Intelligence."
        case .claude:
            "Deine Fragen und der bisherige Gesprächsverlauf gehen an Anthropic. Die Kosten rechnet Anthropic über deinen eigenen Key ab."
        case .openai:
            "Deine Fragen und der bisherige Gesprächsverlauf gehen an OpenAI. Die Kosten rechnet OpenAI über deinen eigenen Key ab."
        }
    }

    @ViewBuilder
    private func keySection(key: Binding<String>, model: Binding<String>, provider: AIProvider,
                            consoleURL: String) -> some View {
        Section {
            SecureField(provider.keyPlaceholder, text: key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Text("Modell")
                TextField(provider.defaultModel, text: model)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.secondary)
            }
            Button {
                test(provider)
            } label: {
                HStack {
                    Text("Verbindung testen")
                    Spacer()
                    if testing { ProgressView() }
                }
            }
            .disabled(testing || key.wrappedValue.isEmpty)
            if !key.wrappedValue.isEmpty {
                Button("Key löschen", role: .destructive) { key.wrappedValue = "" }
            }
            Button("Zustimmung widerrufen", role: .destructive) { settings.setConsent(false, for: provider) }
        } header: {
            Text("API-Key")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let testResult { Text(testResult) }
                Text("Der Key bleibt im Schlüsselbund dieses iPhones. Einen Key bekommst du hier: [\(consoleURL)](\(consoleURL))")
            }
        }
    }

    private func test(_ provider: AIProvider) {
        testing = true
        testResult = nil
        let stream = CloudChat.stream(provider: provider, key: settings.key(for: provider),
                                      model: settings.model(for: provider),
                                      system: "Antworte mit genau einem Wort.",
                                      history: [], prompt: "Sag Hallo.")
        Task {
            defer { testing = false }
            do {
                var answer = ""
                for try await text in stream { answer = text }
                testResult = "Verbunden. Antwort: \(answer.trimmingCharacters(in: .whitespacesAndNewlines))"
            } catch {
                testResult = "Fehler: \(error.localizedDescription)"
            }
        }
    }
}
