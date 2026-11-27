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

    /// Für Sprachausgabe. Läuft keine Aufnahme, wird auf reine Wiedergabe umgestellt: Im
    /// Aufnahme-Modus (bei USB-Mikrofon nur 16 kHz) klingt die Stimme verzerrt.
    /// Ein laufendes Video (Kategorie .playback) bleibt unangetastet.
    /// Gibt zurück, ob umgeschaltet wurde (dann braucht die Audio-Ausgabe einen Moment).
    @discardableResult
    static func activateForSpeech(recording: Bool) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            queue.async {
                let session = AVAudioSession.sharedInstance()
                var changed = false
                if !recording && session.category != .playback {
                    try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                    changed = true
                }
                try? session.setActive(true)
                cont.resume(returning: changed)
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
