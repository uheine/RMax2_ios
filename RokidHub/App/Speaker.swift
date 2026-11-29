@preconcurrency import AVFoundation

/// Sprachausgabe für Navigationsansagen, vorgelesenen Text und Antworten des Assistenten.
///
/// Die Stimme wird nicht direkt vom Synthesizer ausgegeben, sondern als Audio berechnet und über
/// eine eigene Engine abgespielt. Grund: Die Audio-Ausgabe (v. a. die Brille per USB-C) schaltet
/// bei digitaler Stille stumm und braucht beim Anlaufen einen Moment – dabei ging der Anfang
/// verloren („Hallo“ → „o“). Vor jede Ansage kommt deshalb ein unhörbar leises Rauschen,
/// das die Ausgabe weckt, bevor das erste Wort kommt.
@MainActor
final class Speaker {
    static let shared = Speaker()

    private let synthesizer = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var connectedFormat: AVAudioFormat?
    private var completion: (() -> Void)?
    /// Erhöht sich bei jeder neuen Ansage und bei Stopp; alte Rückmeldungen werden ignoriert.
    private var generation = 0
    private var pending = 0
    private var finishedWriting = false

    private init() {
        engine.attach(player)
    }

    /// `completion` läuft, wenn fertig gesprochen wurde (nicht bei Abbruch).
    func say(_ text: String, language: String = "de-DE", completion: (() -> Void)? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        guard !text.isEmpty else {
            completion?()
            return
        }
        self.completion = completion
        generation += 1
        let current = generation
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        Task {
            // Nach dem Umschalten Aufnahme → Wiedergabe stellt die Brille ihre Abtastrate um
            // (16 → 48 kHz). Bis das durch ist, kommt nichts an.
            let switched = await AudioSessionControl.activateForSpeech(recording: SpeechListener.activeCount > 0)
            if switched { try? await Task.sleep(for: .milliseconds(500)) }
            guard current == generation else { return }
            pending = 0
            finishedWriting = false
            var first = true
            synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                nonisolated(unsafe) let pcm2 = pcm
                let isFirst = first
                first = false
                Task { @MainActor in Speaker.shared.received(pcm2, first: isFirst, generation: current) }
            }
        }
    }

    func stop() {
        generation += 1
        completion = nil
        synthesizer.stopSpeaking(at: .immediate)
        player.stop()
    }

    private func received(_ buffer: AVAudioPCMBuffer, first: Bool, generation current: Int) {
        guard current == generation else { return }
        // Ein leerer Puffer markiert das Ende der Ansage.
        guard buffer.frameLength > 0 else {
            finishedWriting = true
            finishIfDone()
            return
        }
        guard let floatBuffer = Self.floatBuffer(from: buffer) else { return }
        if first {
            guard prepare(for: floatBuffer.format) else { return }
            schedule(Self.wakeUpNoise(format: floatBuffer.format, seconds: 0.6), generation: current)
        }
        schedule(floatBuffer, generation: current)
        if !player.isPlaying { try? player.playAudio() }
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, generation current: Int) {
        pending += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, current == self.generation else { return }
                self.pending -= 1
                self.finishIfDone()
            }
        }
    }

    private func finishIfDone() {
        guard finishedWriting, pending == 0 else { return }
        let done = completion
        completion = nil
        player.stop()
        engine.pause()
        done?()
    }

    private func prepare(for format: AVAudioFormat) -> Bool {
        if connectedFormat != format {
            engine.stop()
            engine.disconnectNodeOutput(player)
            do {
                try engine.connectNode(player, to: engine.mainMixerNode, format: format)
            } catch {
                connectedFormat = nil
                return false
            }
            connectedFormat = format
        }
        if !engine.isRunning {
            do {
                engine.prepare()
                try engine.start()
            } catch {
                return false
            }
        }
        return true
    }

    /// Sehr leises Rauschen (−60 dB): weckt die Ausgabe, ist aber praktisch nicht zu hören.
    private static func wakeUpNoise(format: AVAudioFormat, seconds: Double) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(format.sampleRate * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<Int(format.channelCount) {
            guard let data = buffer.floatChannelData?[channel] else { continue }
            for i in 0..<Int(frames) { data[i] = Float.random(in: -0.001...0.001) }
        }
        return buffer
    }

    /// Der Synthesizer liefert je nach Stimme Int16 oder Float32; abgespielt wird Float32.
    private static func floatBuffer(from buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format.commonFormat == .pcmFormatFloat32 { return buffer }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate,
                                         channels: buffer.format.channelCount, interleaved: false),
              let converter = AVAudioConverter(from: buffer.format, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return nil }
        do {
            try converter.convert(to: output, from: buffer)
            return output
        } catch {
            return nil
        }
    }
}
