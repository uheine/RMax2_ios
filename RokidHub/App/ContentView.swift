import SwiftUI
import Translation

struct ContentView: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var hub = hub
        TabView(selection: $hub.mode) {
            Tab(HubMode.captions.title, systemImage: HubMode.captions.symbol, value: HubMode.captions) {
                ModuleScreen { CaptionsControls() }
            }
            Tab(HubMode.prompter.title, systemImage: HubMode.prompter.symbol, value: HubMode.prompter) {
                ModuleScreen { PrompterControls() }
            }
            Tab(HubMode.player.title, systemImage: HubMode.player.symbol, value: HubMode.player) {
                ModuleScreen { PlayerControls() }
            }
            Tab(HubMode.camera.title, systemImage: HubMode.camera.symbol, value: HubMode.camera) {
                ModuleScreen { CameraControls() }
            }
            Tab(HubMode.navigation.title, systemImage: HubMode.navigation.symbol, value: HubMode.navigation) {
                ModuleScreen { NavigationControls() }
            }
        }
        .background(GlassesRegistration().frame(width: 0, height: 0))
        // Übersetzung hängt an der Wurzel, damit sie beim Tab-Wechsel nicht abbricht.
        .translationTask(hub.captions.translationConfig) { session in
            await hub.captions.runTranslation(with: session)
        }
    }
}

/// Gemeinsamer Rahmen: Statuszeile, Brillen-Vorschau, darunter die Bedienung des Moduls.
private struct ModuleScreen<Controls: View>: View {
    @Environment(Hub.self) private var hub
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
                        GlassesView()
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    }
                    Toggle("3D-Modus der Brille (Side-by-Side)", isOn: $hub.sbsDuplicate)
                } footer: {
                    if !hub.glassesConnected {
                        Text("Rokid Max 2 per USB-C anstecken. Die Brille zeigt dann eigenen Inhalt, das iPhone bleibt Fernbedienung.")
                    }
                }
                controls
            }
            .navigationTitle(hub.mode.title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
