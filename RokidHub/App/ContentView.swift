import SwiftUI
import Translation

struct ContentView: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var hub = hub
        TabView(selection: $hub.mode) {
            ForEach(HubMode.allCases) { mode in
                Tab(mode.title, systemImage: mode.symbol, value: mode) {
                    ModuleScreen(mode: mode) { Self.controls(for: mode) }
                }
            }
        }
        .background {
            ZStack {
                GlassesRegistration()
                if hub.volumeButtons { VolumeButtonsHost() }
            }
            .frame(width: 0, height: 0)
        }
        // Übersetzungen hängen an der Wurzel, damit sie beim Tab-Wechsel nicht abbrechen.
        .translationTask(hub.captions.translationConfig) { session in
            await hub.captions.runTranslation(with: session)
        }
        .translationTask(hub.camera.translationConfig) { session in
            await hub.camera.runTranslation(with: session)
        }
        .onAppear { hub.launch() }
    }

    @ViewBuilder
    private static func controls(for mode: HubMode) -> some View {
        switch mode {
        case .captions: CaptionsControls()
        case .prompter: PrompterControls()
        case .player: PlayerControls()
        case .camera: CameraControls()
        case .navigation: NavigationControls()
        case .dashboard: DashboardControls()
        case .assistant: AssistantControls()
        case .checklist: ChecklistControls()
        case .browser: BrowserControls()
        }
    }
}

/// Gemeinsamer Rahmen: Statuszeile, Brillen-Vorschau, darunter die Bedienung des Moduls.
private struct ModuleScreen<Controls: View>: View {
    @Environment(Hub.self) private var hub
    let mode: HubMode
    @ViewBuilder var controls: Controls

    var body: some View {
        @Bindable var hub = hub
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Label(hub.glassesConnected ? "Brille verbunden" : "Keine Brille",
                              systemImage: hub.glassesConnected ? "eyeglasses" : "cable.connector.slash")
                            .foregroundStyle(hub.glassesConnected ? .green : .secondary)
                        Spacer()
                        Toggle("Vorschau", isOn: $hub.showPreview).labelsHidden()
                    }
                    if hub.showPreview {
                        GlassesView(isPreview: true)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    }
                    Toggle("3D-Modus der Brille (Side-by-Side)", isOn: $hub.sbsDuplicate)
                    Toggle("Lautstärketasten steuern", isOn: $hub.volumeButtons)
                } footer: {
                    if !hub.glassesConnected {
                        Text("Rokid Max 2 per USB-C anstecken. Die Brille zeigt dann eigenen Inhalt, das iPhone bleibt Fernbedienung.")
                    } else if hub.volumeButtons {
                        Text("Lauter/Leiser blättert im Prompter, Player, Browser und bei Schritten. Die Lautstärke bleibt dabei auf der Mitte.")
                    }
                }
                controls
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
        }
        // Ab sechs Tabs landen Funktionen unter „Mehr“; dort meldet TabView die Auswahl
        // nicht zuverlässig. Deshalb setzt der sichtbare Tab den Modus selbst.
        .onAppear { if hub.mode != mode { hub.mode = mode } }
    }
}
