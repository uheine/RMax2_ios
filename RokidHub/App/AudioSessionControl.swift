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

    static func deactivate() {
        queue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
