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
        } footer: {
            if let error = model.errorText {
                Text(error).foregroundStyle(.red)
            } else {
                Text("Die Erkennung läuft auf dem iPhone. Für Übersetzungen lädt iOS beim ersten Mal das Sprachpaket.")
            }
        }
        Section("Darstellung") {
            LabeledContent("Schriftgröße") {
                Slider(value: $model.fontSize, in: 30...90, step: 2)
            }
            Picker("Position", selection: $model.position) {
                ForEach(CaptionsModel.Position.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Stepper("Vorherige Zeilen: \(Int(model.contextLines))", value: $model.contextLines, in: 0...4)
        }
        Section {
            Button {
                Task { await model.summarize() }
            } label: {
                if model.summarizing {
                    ProgressView()
                } else {
                    Label("Gespräch zusammenfassen", systemImage: "sparkles")
                }
            }
            .disabled(model.history.isEmpty || model.summarizing)
            if let summary = model.summary {
                Text(summary)
                Toggle("Zusammenfassung in der Brille", isOn: $model.showSummaryInGlasses)
            }
            ShareLink(item: model.transcript) {
                Label("Mitschrift teilen", systemImage: "square.and.arrow.up")
            }
            .disabled(model.history.isEmpty)
            Button("Verlauf löschen", role: .destructive) { model.clear() }
                .disabled(model.history.isEmpty)
        } header: {
            Text("Mitschrift (\(model.history.count) Zeilen)")
        } footer: {
            Text("Der Verlauf bleibt gespeichert, bis du ihn löschst. Die Zusammenfassung erstellt Apple Intelligence auf dem iPhone.")
        }
        if !model.history.isEmpty {
            Section("Verlauf") {
                ForEach(model.history.suffix(30).reversed()) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.text)
                        if let translation = entry.translation {
                            Text(translation).foregroundStyle(.secondary)
                        }
                    }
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
        if model.showSummaryInGlasses, let summary = model.summary {
            Text(summary)
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(70)
        } else {
            captions
        }
    }

    private var alignment: Alignment {
        switch model.position {
        case .bottom: .bottomLeading
        case .center: .leading
        case .top: .topLeading
        }
    }

    private var captions: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.running && model.history.isEmpty {
                Text("Untertitel bereit – am iPhone starten")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(.gray)
            }
            ForEach(Array(model.lines.suffix(Int(model.contextLines)).enumerated()), id: \.offset) { _, line in
                Text(line).foregroundStyle(.white.opacity(0.55))
            }
            if !model.partial.isEmpty {
                Text(model.partial).foregroundStyle(.white)
            }
            if model.translationConfig != nil, let last = model.lastTranslation {
                Text(last)
                    .foregroundStyle(.yellow)
                    .padding(.top, 8)
            }
        }
        .font(.system(size: model.fontSize, weight: .semibold))
        .lineLimit(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .padding(.horizontal, 80)
        .padding(.vertical, 60)
        .animation(.easeOut(duration: 0.15), value: model.partial)
    }
}
