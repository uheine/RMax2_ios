import SwiftUI

struct CaptionsControls: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var model = hub.captions
        Section {
            Button {
                model.toggle()
            } label: {
                Label(model.running ? "Stoppen" : "Zuhören starten",
                      systemImage: model.running ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.headline)
            }
            Picker("Gesprochene Sprache", selection: $model.sourceLocale) {
                ForEach(CaptionsModel.sourceLanguages, id: \.self) { Text(Self.name($0)).tag($0) }
            }
            Picker("Übersetzen nach", selection: $model.targetLanguage) {
                ForEach(CaptionsModel.targetLanguages, id: \.self) { code in
                    Text(code.isEmpty ? "Keine Übersetzung" : Self.name(code)).tag(code)
                }
            }
            LabeledContent("Schriftgröße") {
                Slider(value: $model.fontSize, in: 30...90, step: 2)
            }
            Button("Verlauf löschen", role: .destructive) { model.clear() }
        } footer: {
            if let error = model.errorText {
                Text(error).foregroundStyle(.red)
            } else {
                Text("Die Erkennung läuft auf dem iPhone. Für Übersetzungen lädt iOS beim ersten Mal das Sprachpaket.")
            }
        }
        if !model.lines.isEmpty {
            Section("Verlauf") {
                ForEach(Array(model.lines.enumerated().reversed()), id: \.offset) { _, line in
                    Text(line)
                }
            }
        }
    }

    static func name(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

struct CaptionsGlasses: View {
    let model: CaptionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            if !model.running && model.lines.isEmpty {
                Text("Untertitel bereit – am iPhone starten")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(.gray)
            }
            ForEach(Array(model.lines.suffix(2).enumerated()), id: \.offset) { _, line in
                Text(line).foregroundStyle(.white.opacity(0.55))
            }
            if !model.partial.isEmpty {
                Text(model.partial).foregroundStyle(.white)
            }
            if model.translationConfig != nil, let last = model.translations.last {
                Text(last)
                    .foregroundStyle(.yellow)
                    .padding(.top, 8)
            }
        }
        .font(.system(size: model.fontSize, weight: .semibold))
        .lineLimit(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.horizontal, 80)
        .padding(.bottom, 60)
        .animation(.easeOut(duration: 0.15), value: model.partial)
    }
}
