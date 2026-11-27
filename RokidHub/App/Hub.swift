import SwiftUI

/// Die Funktionen der App. Was gerade gewählt ist, zeigt die Brille an.
enum HubMode: String, CaseIterable, Identifiable, Sendable {
    case dashboard, assistant, captions, player, camera, prompter, navigation, checklist, browser

    /// Direkt in der Tab-Leiste; der Rest steht unter „Mehr“.
    static let main: [HubMode] = [.dashboard, .assistant, .captions, .player]
    static let more: [HubMode] = allCases.filter { !main.contains($0) }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captions: "Translate"
        case .prompter: "Prompter"
        case .player: "Player"
        case .camera: "Kamera"
        case .navigation: "Navigation"
        case .dashboard: "Info"
        case .assistant: "Assistent"
        case .checklist: "Schritte"
        case .browser: "Browser"
        }
    }

    var symbol: String {
        switch self {
        case .captions: "captions.bubble"
        case .prompter: "text.alignleft"
        case .player: "play.rectangle"
        case .camera: "camera"
        case .navigation: "location.north.line"
        case .dashboard: "clock"
        case .assistant: "sparkles"
        case .checklist: "checklist"
        case .browser: "safari"
        }
    }
}

/// Gemeinsamer Zustand für iPhone-Oberfläche und Brillen-Szene.
@MainActor
@Observable
final class Hub {
    static let shared = Hub()

    var mode: HubMode = Stored.value("hub.mode", HubMode.captions) {
        didSet {
            guard mode != oldValue else { return }
            Stored.set(mode, "hub.mode")
            modeChanged(from: oldValue)
        }
    }
    /// true, sobald die Brille als externes Display verbunden ist.
    var glassesConnected = false
    /// Inhalt für den 3D-Modus der Brille doppelt (Side-by-Side) ausgeben.
    var sbsDuplicate = Stored.bool("hub.sbs", false) { didSet { Stored.set(sbsDuplicate, "hub.sbs") } }
    var showPreview = Stored.bool("hub.preview", true) { didSet { Stored.set(showPreview, "hub.preview") } }
    /// Lautstärketasten blättern im Prompter, im Player und im Schritt-Modus.
    var volumeButtons = Stored.bool("hub.volumeButtons", false) {
        didSet {
            Stored.set(volumeButtons, "hub.volumeButtons")
            volumeButtons ? VolumeButtons.shared.start() : VolumeButtons.shared.stop()
        }
    }

    let captions = CaptionsModel()
    let prompter = PrompterModel()
    let player = PlayerModel()
    let camera = CameraModel()
    let navigation = NavigationModel()
    let dashboard = DashboardModel()
    let assistant = AssistantModel()
    let checklist = ChecklistModel()
    let browser = BrowserModel()

    private var launched = false

    private init() {}

    /// Einmal beim Start der Oberfläche: Fernbedienungen anmelden, gemerkten Modus aktivieren.
    func launch() {
        guard !launched else { return }
        launched = true
        RemoteCommands.setup()
        WatchBridge.shared.activate()
        VolumeButtons.shared.onPress = { [weak self] in self?.handleStep($0) }
        if volumeButtons { VolumeButtons.shared.start() }
        enter(mode)
    }

    private func modeChanged(from old: HubMode) {
        switch old {
        case .captions: captions.stop()
        case .prompter: prompter.pause()
        case .player: player.pause()
        case .camera: camera.stop()
        case .navigation: break // Navigation läuft im Hintergrund weiter
        case .dashboard: dashboard.stop()
        case .assistant: assistant.deactivate()
        case .checklist: checklist.stopVoice()
        case .browser: browser.stopSnapshots()
        }
        enter(mode)
        WatchBridge.shared.push()
    }

    private func enter(_ mode: HubMode) {
        switch mode {
        case .camera: camera.start()
        case .dashboard: dashboard.start()
        case .browser: browser.startSnapshots()
        case .assistant: assistant.activate()
        default: break
        }
    }

    // MARK: Fernbedienung (Sperrbildschirm, Lautstärketasten, Watch, Kurzbefehle)

    func handleToggle(forcePlay: Bool = false) {
        switch mode {
        case .captions: if !(forcePlay && captions.running) { captions.toggle() }
        case .prompter: forcePlay ? prompter.play() : prompter.toggle()
        case .player: forcePlay ? player.play() : player.togglePlay()
        case .camera: camera.frozen.toggle()
        case .navigation: navigation.repeatAnnouncement()
        case .dashboard: Task { await dashboard.refresh() }
        case .assistant: assistant.toggleListening()
        case .checklist: checklist.next()
        case .browser: browser.scroll(by: 500)
        }
    }

    func handlePause() {
        switch mode {
        case .captions: captions.stop()
        case .prompter: prompter.pause()
        case .player: player.pause()
        case .assistant: assistant.stopListening()
        default: break
        }
    }

    func handleStep(_ delta: Int) {
        switch mode {
        case .prompter: prompter.jump(Double(delta) * 150)
        case .player: player.skip(Double(delta) * 10)
        case .checklist: delta > 0 ? checklist.next() : checklist.previous()
        case .navigation: navigation.skipStep(delta)
        case .browser: browser.scroll(by: CGFloat(delta) * 400)
        case .camera: camera.zoom = max(1, min(camera.maxZoom, camera.zoom + Double(delta)))
        default: break
        }
    }

    /// Kurzer Zustand für die Watch.
    var status: String {
        switch mode {
        case .captions: captions.running ? "Hört zu" : "Bereit"
        case .prompter: prompter.playing ? "Läuft" : "Pausiert"
        case .player: player.title.map { (player.isPlaying ? "▶︎ " : "❙❙ ") + $0 } ?? "Kein Video"
        case .camera: camera.frozen ? "Eingefroren" : "Live"
        case .navigation: navigation.currentStep?.instructions ?? "Keine Route"
        case .dashboard: Date().formatted(date: .omitted, time: .shortened)
        case .assistant: assistant.listening ? "Hört zu" : (assistant.busy ? "Denkt nach" : "Bereit")
        case .checklist: checklist.progressText
        case .browser: browser.title ?? "Browser"
        }
    }
}
