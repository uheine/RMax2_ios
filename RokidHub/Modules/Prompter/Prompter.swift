import SwiftUI

/// Teleprompter: Text läuft in der Brille, das iPhone steuert.
@MainActor
@Observable
final class PrompterModel {
    var text: String = UserDefaults.standard.string(forKey: "prompter.text")
        ?? "Hier steht dein Text.\n\nTippe am iPhone auf Start – der Text läuft dann gleichmäßig durch die Brille.\n\nTempo und Schriftgröße lassen sich jederzeit ändern."
    {
        didSet { UserDefaults.standard.set(text, forKey: "prompter.text") }
    }
    var speed: Double = 40 // Punkte pro Sekunde
    var fontSize: Double = 56
    var mirrored = false
    private(set) var playing = false
    var offset: Double = 0

    private var ticker: Task<Void, Never>?

    func toggle() { playing ? pause() : play() }

    func play() {
        guard !playing else { return }
        playing = true
        ticker = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                let now = ContinuousClock.now
                let dt = (now - last) / .seconds(1)
                last = now
                guard let self else { return }
                self.offset += self.speed * dt
            }
        }
    }

    func pause() {
        playing = false
        ticker?.cancel()
        ticker = nil
    }

    func reset() { offset = 0 }
    func jump(_ delta: Double) { offset = max(0, offset + delta) }
}

struct PrompterControls: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var model = hub.prompter
        Section {
            HStack(spacing: 24) {
                Button { model.jump(-150) } label: { Image(systemName: "backward.fill") }
                Button { model.toggle() } label: {
                    Image(systemName: model.playing ? "pause.circle.fill" : "play.circle.fill").font(.largeTitle)
                }
                Button { model.jump(150) } label: { Image(systemName: "forward.fill") }
                Spacer()
                Button("Anfang") { model.reset() }
            }
            .buttonStyle(.borderless)
            LabeledContent("Tempo") { Slider(value: $model.speed, in: 5...150) }
            LabeledContent("Schrift") { Slider(value: $model.fontSize, in: 30...100, step: 2) }
            Toggle("Spiegeln", isOn: $model.mirrored)
        }
        Section("Text") {
            TextEditor(text: $model.text)
                .frame(minHeight: 220)
        }
    }
}

struct PrompterGlasses: View {
    let model: PrompterModel

    var body: some View {
        ZStack(alignment: .top) {
            Text(model.text)
                .font(.system(size: model.fontSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineSpacing(model.fontSize * 0.25)
                .frame(width: 1100, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: 300 - model.offset)
            // Lesemarke
            Rectangle()
                .fill(.yellow.opacity(0.6))
                .frame(width: 14, height: model.fontSize)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 30)
                .offset(y: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .scaleEffect(x: model.mirrored ? -1 : 1)
    }
}
