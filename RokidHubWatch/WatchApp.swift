import SwiftUI
import WatchConnectivity

@main
struct RokidHubWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            WatchRemote().environment(model)
        }
    }
}

/// Fernbedienung: zeigt den aktiven Modus der iPhone-App und schickt Befehle.
@MainActor
@Observable
final class WatchModel: NSObject, WCSessionDelegate {
    struct Mode: Identifiable, Hashable {
        let id: String
        let title: String
        let symbol: String
    }

    private(set) var mode = ""
    private(set) var status = "Verbinde …"
    private(set) var modes: [Mode] = []
    private(set) var reachable = false

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var currentMode: Mode? { modes.first { $0.id == mode } }

    func send(_ command: String) {
        guard WCSession.default.isReachable else {
            status = "iPhone-App öffnen"
            return
        }
        WCSession.default.sendMessage(["command": command]) { reply in
            nonisolated(unsafe) let reply = reply
            Task { @MainActor in self.apply(reply) }
        } errorHandler: { error in
            let text = error.localizedDescription
            Task { @MainActor in self.status = text }
        }
    }

    func refresh() { send("status") }

    private func apply(_ state: [String: Any]) {
        mode = state["mode"] as? String ?? mode
        status = state["status"] as? String ?? status
        if let list = state["modes"] as? [[String: String]] {
            modes = list.compactMap { item in
                guard let id = item["id"], let title = item["title"], let symbol = item["symbol"] else { return nil }
                return Mode(id: id, title: title, symbol: symbol)
            }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        nonisolated(unsafe) let context = session.receivedApplicationContext
        let reachable = session.isReachable
        Task { @MainActor in
            self.apply(context)
            self.reachable = reachable
            if reachable { self.refresh() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        nonisolated(unsafe) let context = applicationContext
        Task { @MainActor in self.apply(context) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in
            self.reachable = reachable
            if reachable { self.refresh() }
        }
    }
}

struct WatchRemote: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Text(model.status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Button { model.send("toggle") } label: {
                    Image(systemName: "playpause.fill").font(.title)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .tint(.cyan)
                HStack {
                    Button { model.send("previous") } label: { Image(systemName: "backward.fill") }
                    Button { model.send("next") } label: { Image(systemName: "forward.fill") }
                }
                NavigationLink {
                    ModePicker()
                } label: {
                    Label(model.currentMode?.title ?? "Modus", systemImage: model.currentMode?.symbol ?? "eyeglasses")
                }
            }
            .navigationTitle("3DMX2 GlassCast")
            .onAppear { model.refresh() }
        }
    }
}

private struct ModePicker: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(model.modes) { mode in
            Button {
                model.send("mode:\(mode.id)")
                dismiss()
            } label: {
                Label(mode.title, systemImage: mode.symbol)
                    .foregroundStyle(mode.id == model.mode ? .cyan : .primary)
            }
        }
        .navigationTitle("Modus")
    }
}
