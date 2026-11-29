import SwiftUI
import Translation

struct ContentView: View {
    @Environment(Hub.self) private var hub

    private enum TabID: Hashable {
        case mode(HubMode)
        case more
    }

    @State private var tab: TabID = .more
    @State private var morePath: [HubMode] = []

    var body: some View {
        // Das iPhone zeigt höchstens fünf Tabs, deshalb ein eigenes „Mehr“ für den Rest.
        TabView(selection: $tab) {
            ForEach(HubMode.main) { mode in
                Tab(mode.title, systemImage: mode.symbol, value: TabID.mode(mode)) {
                    NavigationStack {
                        ModuleScreen(mode: mode) { Self.controls(for: mode) }
                    }
                }
            }
            Tab("Mehr", systemImage: "ellipsis.circle", value: TabID.more) {
                NavigationStack(path: $morePath) {
                    List {
                        ForEach(HubMode.more) { mode in
                            NavigationLink(value: mode) {
                                Label(mode.title, systemImage: mode.symbol)
                            }
                        }
                        Section {
                            NavigationLink {
                                SettingsView()
                            } label: {
                                Label("Einstellungen", systemImage: "gearshape")
                            }
                        }
                    }
                    .navigationTitle("Mehr")
                    .navigationDestination(for: HubMode.self) { mode in
                        ModuleScreen(mode: mode) { Self.controls(for: mode) }
                    }
                }
            }
        }
        .onChange(of: tab) { _, new in
            if case .mode(let mode) = new { hub.mode = mode }
        }
        // Wechsel von außen (Watch, Siri) auf den passenden Bildschirm übertragen.
        .onChange(of: hub.mode, initial: true) { _, mode in
            if HubMode.main.contains(mode) {
                tab = .mode(mode)
            } else {
                tab = .more
                if morePath.last != mode { morePath = [mode] }
            }
        }
        .background {
            ZStack {
                GlassesRegistration()
                if VolumeButtons.isAvailable && hub.volumeButtons { VolumeButtonsHost() }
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
                    if VolumeButtons.isAvailable {
                        Toggle("Lautstärketasten steuern", isOn: $hub.volumeButtons)
                    }
                } footer: {
                    if !hub.glassesConnected {
                        Text("Brille (z. B. Rokid Max 2) per USB-C anstecken. Die Brille zeigt dann eigenen Inhalt, das iPhone bleibt Fernbedienung.")
                    } else if VolumeButtons.isAvailable && hub.volumeButtons {
                        Text("Lauter/Leiser blättert im Prompter, Player, Browser und bei Schritten. Die Lautstärke bleibt dabei auf der Mitte.")
                    }
                }
                controls
        }
        .navigationTitle(mode.title)
        .navigationBarTitleDisplayMode(.inline)
        // Der sichtbare Bildschirm bestimmt, was die Brille zeigt.
        .onAppear { if hub.mode != mode { hub.mode = mode } }
    }
}
