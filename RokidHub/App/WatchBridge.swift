import WatchConnectivity

/// Verbindung zur Watch-App: nimmt Befehle entgegen und meldet Modus und Zustand zurück.
@MainActor
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    private override init() {}

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Aktueller Zustand als Wörterbuch (Modus, Liste aller Modi, Statuszeile).
    var state: [String: Any] {
        let hub = Hub.shared
        return [
            "mode": hub.mode.rawValue,
            "status": hub.status,
            "modes": HubMode.allCases.map { ["id": $0.rawValue, "title": $0.title, "symbol": $0.symbol] },
        ]
    }

    func push() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isWatchAppInstalled else { return }
        try? WCSession.default.updateApplicationContext(state)
    }

    private func perform(_ command: String) {
        let hub = Hub.shared
        switch command {
        case "toggle": hub.handleToggle()
        case "next": hub.handleStep(1)
        case "previous": hub.handleStep(-1)
        default:
            if command.hasPrefix("mode:"), let mode = HubMode(rawValue: String(command.dropFirst(5))) {
                hub.mode = mode
            }
        }
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let command = message["command"] as? String ?? ""
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            self.perform(command)
            // Kurz warten, damit z. B. „läuft“ schon im Status steht.
            try? await Task.sleep(for: .milliseconds(150))
            reply(self.state)
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.push() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }
}
