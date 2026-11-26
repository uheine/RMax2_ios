import SwiftUI

/// Die fünf Funktionen der App. Was gerade gewählt ist, zeigt die Brille an.
enum HubMode: String, CaseIterable, Identifiable {
    case captions, prompter, player, camera, navigation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captions: "Untertitel"
        case .prompter: "Prompter"
        case .player: "Player"
        case .camera: "Kamera"
        case .navigation: "Navigation"
        }
    }

    var symbol: String {
        switch self {
        case .captions: "captions.bubble"
        case .prompter: "text.alignleft"
        case .player: "play.rectangle"
        case .camera: "camera"
        case .navigation: "location.north.line"
        }
    }
}

/// Gemeinsamer Zustand für iPhone-Oberfläche und Brillen-Szene.
@MainActor
@Observable
final class Hub {
    static let shared = Hub()

    var mode: HubMode = .captions {
        didSet { if mode != oldValue { modeChanged(from: oldValue) } }
    }
    /// true, sobald die Brille als externes Display verbunden ist.
    var glassesConnected = false
    /// Inhalt für den 3D-Modus der Brille doppelt (Side-by-Side) ausgeben.
    var sbsDuplicate = false
    var showPreview = true

    let captions = CaptionsModel()
    let prompter = PrompterModel()
    let player = PlayerModel()
    let camera = CameraModel()
    let navigation = NavigationModel()

    private init() {}

    private func modeChanged(from old: HubMode) {
        switch old {
        case .captions: captions.stop()
        case .prompter: prompter.pause()
        case .player: player.pause()
        case .camera: camera.stop()
        case .navigation: break // Navigation läuft im Hintergrund weiter
        }
        if mode == .camera { camera.start() }
    }
}
