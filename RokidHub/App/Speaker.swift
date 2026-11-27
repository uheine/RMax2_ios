import AVFoundation

/// Sprachausgabe für Navigationsansagen, vorgelesenen Text und Antworten des Assistenten.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()

    private let synthesizer = AVSpeechSynthesizer()
    private var completion: (() -> Void)?

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// `completion` läuft, wenn fertig gesprochen wurde (nicht bei Abbruch).
    func say(_ text: String, language: String = "de-DE", completion: (() -> Void)? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            completion?()
            return
        }
        self.completion = nil
        synthesizer.stopSpeaking(at: .immediate)
        self.completion = completion
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        Task {
            await AudioSessionControl.activateForSpeech()
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        completion = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            let done = self.completion
            self.completion = nil
            done?()
        }
    }
}
