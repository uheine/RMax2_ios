import AppIntents

/// Kurzbefehle und Siri: Funktionen öffnen und steuern. Über die Kurzbefehle-App
/// lassen sie sich auch auf die Action-Taste legen.
extension HubMode: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Funktion" }

    static var caseDisplayRepresentations: [HubMode: DisplayRepresentation] {
        [
            .captions: DisplayRepresentation(title: "Translate", image: .init(systemName: "captions.bubble")),
            .prompter: DisplayRepresentation(title: "Prompter", image: .init(systemName: "text.alignleft")),
            .player: DisplayRepresentation(title: "Player", image: .init(systemName: "play.rectangle")),
            .camera: DisplayRepresentation(title: "Kamera", image: .init(systemName: "camera")),
            .navigation: DisplayRepresentation(title: "Navigation", image: .init(systemName: "location.north.line")),
            .dashboard: DisplayRepresentation(title: "Info", image: .init(systemName: "clock")),
            .assistant: DisplayRepresentation(title: "Assistent", image: .init(systemName: "sparkles")),
            .checklist: DisplayRepresentation(title: "Schritte", image: .init(systemName: "checklist")),
            .browser: DisplayRepresentation(title: "Browser", image: .init(systemName: "safari")),
        ]
    }
}

struct OpenModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Funktion öffnen"
    static let description = IntentDescription("Zeigt die gewählte Funktion in der Rokid-Brille.")
    static let openAppWhenRun = true

    @Parameter(title: "Funktion") var mode: HubMode

    @MainActor
    func perform() async throws -> some IntentResult {
        Hub.shared.mode = mode
        return .result()
    }
}

struct StartCaptionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Untertitel starten"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let hub = Hub.shared
        hub.mode = .captions
        if !hub.captions.running { await hub.captions.start() }
        return .result()
    }
}

struct AskAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Assistent fragen"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let hub = Hub.shared
        hub.mode = .assistant
        hub.assistant.startListening()
        return .result()
    }
}

struct TogglePlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "Start/Pause"
    static let description = IntentDescription("Startet oder pausiert die aktive Funktion (Prompter, Player, Untertitel …).")

    @MainActor
    func perform() async throws -> some IntentResult {
        Hub.shared.handleToggle()
        return .result()
    }
}

struct NextStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Weiter"
    static let description = IntentDescription("Nächster Schritt, weiterblättern oder vorspulen.")

    @MainActor
    func perform() async throws -> some IntentResult {
        Hub.shared.handleStep(1)
        return .result()
    }
}

struct PreviousStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Zurück"

    @MainActor
    func perform() async throws -> some IntentResult {
        Hub.shared.handleStep(-1)
        return .result()
    }
}

struct RokidShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartCaptionsIntent(),
                    phrases: ["Starte Übersetzung in \(.applicationName)", "Starte Untertitel in \(.applicationName)", "\(.applicationName) Translate"],
                    shortTitle: "Translate", systemImageName: "captions.bubble")
        AppShortcut(intent: OpenModeIntent(),
                    phrases: ["Öffne \(\.$mode) in \(.applicationName)", "\(.applicationName) \(\.$mode)"],
                    shortTitle: "Funktion öffnen", systemImageName: "eyeglasses")
        AppShortcut(intent: AskAssistantIntent(),
                    phrases: ["Frag \(.applicationName)", "Assistent in \(.applicationName)"],
                    shortTitle: "Assistent", systemImageName: "sparkles")
        AppShortcut(intent: TogglePlaybackIntent(),
                    phrases: ["Pause in \(.applicationName)", "Start in \(.applicationName)"],
                    shortTitle: "Start/Pause", systemImageName: "playpause")
        AppShortcut(intent: NextStepIntent(),
                    phrases: ["Weiter in \(.applicationName)"],
                    shortTitle: "Weiter", systemImageName: "forward")
    }
}
