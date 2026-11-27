import SwiftUI

/// Wurzelansicht für die Brille (und die Vorschau auf dem iPhone).
struct GlassesView: View {
    @Environment(Hub.self) private var hub
    /// true für die kleine Vorschau auf dem iPhone.
    var isPreview = false

    var body: some View {
        // Echte Ansichten (Web) gehören in die Brille; ohne Brille in die Vorschau.
        let primary = isPreview ? !hub.glassesConnected : true
        ZStack {
            Color.black
            // SBS-Videos sind bereits Side-by-Side und werden nicht verdoppelt.
            if hub.sbsDuplicate && hub.mode != .player {
                HStack(spacing: 0) {
                    GlassesCanvas(squeeze: true).environment(\.glassesPrimary, primary)
                    GlassesCanvas(squeeze: true).environment(\.glassesPrimary, false)
                }
            } else {
                GlassesCanvas(squeeze: false).environment(\.glassesPrimary, primary)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

/// Zeichnet den Modus-Inhalt auf einer festen 1280×720-Fläche und skaliert sie auf die verfügbare Größe.
/// Bei `squeeze` wird horizontal gestaucht (halbe Breite je Auge im SBS-Modus).
struct GlassesCanvas: View {
    static let size = CGSize(width: 1280, height: 720)
    let squeeze: Bool

    var body: some View {
        GeometryReader { geo in
            let sx = geo.size.width / Self.size.width
            let sy = geo.size.height / Self.size.height
            let fit = min(sx, sy)
            ModeContent()
                .frame(width: Self.size.width, height: Self.size.height)
                .clipped()
                .scaleEffect(x: squeeze ? sx : fit, y: squeeze ? sy : fit)
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

private struct ModeContent: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        switch hub.mode {
        case .captions: CaptionsGlasses(model: hub.captions)
        case .prompter: PrompterGlasses(model: hub.prompter)
        case .player: PlayerGlasses(model: hub.player)
        case .camera: CameraGlasses(model: hub.camera)
        case .navigation: NavigationGlasses(model: hub.navigation)
        case .dashboard: DashboardGlasses(model: hub.dashboard)
        case .assistant: AssistantGlasses(model: hub.assistant)
        case .checklist: ChecklistGlasses(model: hub.checklist)
        case .browser: BrowserGlasses(model: hub.browser)
        }
    }
}
