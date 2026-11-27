import SwiftUI
import UIKit

/// Teleprompter: Text läuft in der Brille, das iPhone steuert.
/// Mit „Folgt der Stimme“ scrollt der Text genau so weit, wie bereits gesprochen wurde.
@MainActor
@Observable
final class PrompterModel {
    static let textWidth: CGFloat = 1100

    var text: String = Stored.string("prompter.text",
        "Hier steht dein Text.\n\nTippe am iPhone auf Start – der Text läuft dann gleichmäßig durch die Brille.\n\nMit „Folgt der Stimme“ läuft er genau so schnell, wie du sprichst.")
    {
        didSet {
            Stored.set(text, "prompter.text")
            rebuildWords()
        }
    }
    var speed = Stored.double("prompter.speed", 40) { didSet { Stored.set(speed, "prompter.speed") } } // Punkte pro Sekunde
    var fontSize = Stored.double("prompter.font", 56) {
        didSet {
            Stored.set(fontSize, "prompter.font")
            layout = nil
            updateVoiceOffset()
        }
    }
    var mirrored = Stored.bool("prompter.mirrored", false) { didSet { Stored.set(mirrored, "prompter.mirrored") } }
    var voiceFollow = Stored.bool("prompter.voice", false) {
        didSet {
            Stored.set(voiceFollow, "prompter.voice")
            if playing { pause() }
        }
    }
    var speechLocale = Stored.string("prompter.locale", "de-DE") { didSet { Stored.set(speechLocale, "prompter.locale") } }

    private(set) var playing = false
    private(set) var errorText: String?
    var offset: Double = 0
    /// Bereits gesprochener Teil (UTF-16-Länge), wird in der Brille abgedunkelt.
    private(set) var readLength = 0

    private var ticker: Task<Void, Never>?
    private let listener = SpeechListener(pause: .seconds(0.8))
    private var words: [(key: String, end: Int)] = []
    private var cursor = 0
    private var segmentStart = 0
    private var layout: PrompterLayout?

    init() { rebuildWords() }

    func toggle() { playing ? pause() : play() }

    func play() {
        guard !playing else { return }
        errorText = nil
        playing = true
        if voiceFollow {
            let handler: (SpeechListener.Event) -> Void = { [weak self] in self?.heard($0) }
            Task {
                if let error = await listener.start(locale: speechLocale, handler: handler) {
                    errorText = error
                    playing = false
                }
            }
            return
        }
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
        listener.stop()
    }

    func reset() {
        offset = 0
        cursor = 0
        segmentStart = 0
        readLength = 0
    }

    func jump(_ delta: Double) {
        if voiceFollow {
            cursor = max(0, min(words.count, cursor + (delta > 0 ? 12 : -12)))
            segmentStart = cursor
            updateVoiceOffset()
        } else {
            offset = max(0, offset + delta)
        }
    }

    // MARK: Stimme verfolgen

    private func rebuildWords() {
        layout = nil
        var list: [(String, Int)] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
            guard let word, let key = SpeechListener.keys(word).first else { return }
            list.append((key, range.upperBound.utf16Offset(in: self.text)))
        }
        words = list
        cursor = min(cursor, words.count)
        segmentStart = min(segmentStart, cursor)
    }

    private func heard(_ event: SpeechListener.Event) {
        switch event {
        case .partial(let spoken): align(spoken)
        case .final(let spoken):
            align(spoken)
            segmentStart = cursor
        }
    }

    /// Ordnet die gesprochenen Wörter dem Skript zu. Kleine Lücken (verschluckte oder
    /// falsch erkannte Wörter) werden übersprungen, rückwärts geht es nie.
    private func align(_ spoken: String) {
        var position = segmentStart
        for key in SpeechListener.keys(spoken) {
            let upper = min(words.count, position + 8)
            guard position < upper else { break }
            if let hit = (position..<upper).first(where: { words[$0].key == key }) {
                position = hit + 1
            }
        }
        guard position > cursor else { return }
        cursor = position
        updateVoiceOffset()
    }

    private func updateVoiceOffset() {
        guard voiceFollow else { return }
        readLength = cursor > 0 ? words[cursor - 1].end : 0
        if layout == nil { layout = PrompterLayout(text: text, fontSize: fontSize, width: Self.textWidth) }
        offset = layout?.lineTop(atUTF16: readLength) ?? 0
    }
}

/// Misst mit TextKit, in welcher Höhe eine Textstelle steht (gleiche Schrift wie in der Brille).
private struct PrompterLayout {
    private let manager = NSLayoutManager()
    private let storage: NSTextStorage
    private let length: Int

    init(text: String, fontSize: Double, width: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = fontSize * 0.25
        storage = NSTextStorage(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
            .paragraphStyle: style,
        ])
        length = storage.length
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
    }

    func lineTop(atUTF16 position: Int) -> Double {
        guard length > 0 else { return 0 }
        let glyph = manager.glyphIndexForCharacter(at: max(0, min(position, length - 1)))
        return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }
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
            Toggle("Folgt der Stimme", isOn: $model.voiceFollow)
            if model.voiceFollow {
                Picker("Sprache", selection: $model.speechLocale) {
                    ForEach(CaptionsModel.sourceLanguages, id: \.self) { Text(CaptionsControls.name($0)).tag($0) }
                }
            } else {
                LabeledContent("Tempo") { Slider(value: $model.speed, in: 5...150) }
            }
            LabeledContent("Schrift") { Slider(value: $model.fontSize, in: 30...100, step: 2) }
            Toggle("Spiegeln", isOn: $model.mirrored)
        } footer: {
            if let error = model.errorText {
                Text(error).foregroundStyle(.red)
            } else if model.voiceFollow {
                Text("Der Text rückt weiter, sobald du ihn vorliest. Bereits Gelesenes wird abgedunkelt.")
            }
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
            Text(attributed)
                .font(.system(size: model.fontSize, weight: .semibold))
                .lineSpacing(model.fontSize * 0.25)
                .frame(width: PrompterModel.textWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: 300 - model.offset)
                .animation(model.voiceFollow ? .easeOut(duration: 0.35) : nil, value: model.offset)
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

    private var attributed: AttributedString {
        var result = AttributedString(model.text)
        result.foregroundColor = .white
        if model.voiceFollow, model.readLength > 0,
           let range = Range(NSRange(location: 0, length: model.readLength), in: result) {
            result[range].foregroundColor = .white.opacity(0.4)
        }
        return result
    }
}
