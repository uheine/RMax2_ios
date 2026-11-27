import AVFoundation

/// Aktiviert/deaktiviert die Audio-Session abseits des Main-Threads.
/// `setActive` kann blockieren und so die Oberfläche einfrieren lassen.
enum AudioSessionControl {
    private static let queue = DispatchQueue(label: "audio.session", qos: .userInitiated)

    static func activate(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                         options: AVAudioSession.CategoryOptions = []) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(category, mode: mode, options: options)
                    try session.setActive(true)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Für Sprachausgabe: nur umstellen, wenn gerade weder aufgenommen noch abgespielt wird.
    static func activateForSpeech() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                let session = AVAudioSession.sharedInstance()
                if session.category != .playAndRecord && session.category != .playback {
                    try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
                }
                try? session.setActive(true)
                cont.resume()
            }
        }
    }

    /// Für die Lautstärketasten muss die Session aktiv sein; andere Audio-Apps laufen weiter.
    static func activateForVolumeButtons() {
        queue.async {
            let session = AVAudioSession.sharedInstance()
            if session.category == .soloAmbient {
                try? session.setCategory(.ambient, options: .mixWithOthers)
            }
            try? session.setActive(true)
        }
    }

    static func deactivate() {
        queue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
