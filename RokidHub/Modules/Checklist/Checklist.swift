import SwiftUI

struct Checklist: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var steps: [String]
}

/// Schritt-für-Schritt-Anleitungen (Rezepte, Checklisten, Montage) mit freien Händen.
/// Weiter per Sprache („weiter“, „zurück“, „wiederholen“), Lautstärketasten oder Watch.
@MainActor
@Observable
final class ChecklistModel {
    var lists: [Checklist] = Stored.codable("checklist.lists", ChecklistModel.examples) {
        didSet { Stored.setCodable(lists, "checklist.lists") }
    }
    private(set) var activeID: UUID?
    private(set) var index = 0
    var speakSteps = Stored.bool("checklist.speak", false) { didSet { Stored.set(speakSteps, "checklist.speak") } }
    var voiceLocale = Stored.string("checklist.locale", "de-DE") { didSet { Stored.set(voiceLocale, "checklist.locale") } }
    private(set) var voiceActive = false
    private(set) var errorText: String?

    private let listener = SpeechListener(pause: .seconds(0.7))
    private var handledWords = 0

    var active: Checklist? { lists.first { $0.id == activeID } }
    var currentStep: String? { active.flatMap { $0.steps.indices.contains(index) ? $0.steps[index] : nil } }
    var finished: Bool { active.map { index >= $0.steps.count } ?? false }

    var progressText: String {
        guard let active else { return "Keine Liste" }
        return finished ? "Fertig" : "Schritt \(index + 1)/\(active.steps.count)"
    }

    func begin(_ list: Checklist) {
        activeID = list.id
        index = 0
        announce()
    }

    func end() {
        stopVoice()
        activeID = nil
        index = 0
    }

    func next() {
        guard let active, index < active.steps.count else { return }
        index += 1
        announce()
    }

    func previous() {
        guard active != nil, index > 0 else { return }
        index -= 1
        announce()
    }

    func repeatStep() {
        if let step = currentStep { Speaker.shared.say(step, language: voiceLocale) }
    }

    private func announce() {
        guard speakSteps else { return }
        if finished {
            Speaker.shared.say("Fertig!", language: voiceLocale)
        } else {
            repeatStep()
        }
    }

    // MARK: Sprachsteuerung

    func toggleVoice() { voiceActive ? stopVoice() : startVoice() }

    func startVoice() {
        guard !voiceActive else { return }
        errorText = nil
        voiceActive = true
        handledWords = 0
        let handler: (SpeechListener.Event) -> Void = { [weak self] in self?.heard($0) }
        Task {
            if let error = await listener.start(locale: voiceLocale, handler: handler) {
                errorText = error
                voiceActive = false
            }
        }
    }

    func stopVoice() {
        voiceActive = false
        listener.stop()
    }

    private func heard(_ event: SpeechListener.Event) {
        let text: String
        let done: Bool
        switch event {
        case .partial(let t): (text, done) = (t, false)
        case .final(let t): (text, done) = (t, true)
        }
        let words = SpeechListener.keys(text)
        for word in words.dropFirst(handledWords) {
            switch word {
            case "weiter", "nachster", "nachste", "next", "fertig", "erledigt", "ok", "okay": next()
            case "zuruck", "back", "vorher": previous()
            case "wiederholen", "nochmal", "repeat": repeatStep()
            default: break
            }
        }
        handledWords = done ? 0 : words.count
    }

    // MARK: Bearbeiten

    func add() -> Checklist {
        let list = Checklist(title: "Neue Liste", steps: [])
        lists.append(list)
        return list
    }

    func update(_ list: Checklist) {
        guard let i = lists.firstIndex(where: { $0.id == list.id }) else { return }
        lists[i] = list
    }

    func delete(at offsets: IndexSet) {
        if let activeID, offsets.contains(where: { lists[$0].id == activeID }) { end() }
        lists.remove(atOffsets: offsets)
    }

    static let examples = [
        Checklist(title: "Pfannkuchen", steps: [
            "250 g Mehl, 500 ml Milch und 3 Eier in eine Schüssel geben",
            "Eine Prise Salz und 1 EL Zucker dazu",
            "Glatt rühren und 10 Minuten ruhen lassen",
            "Pfanne mit etwas Butter mittelheiß werden lassen",
            "Eine Kelle Teig hinein, Pfanne schwenken",
            "Nach ca. 2 Minuten wenden, noch 1 Minute backen",
        ]),
        Checklist(title: "Vor der Abfahrt", steps: [
            "Fenster schließen", "Herd und Licht aus", "Ladekabel eingepackt", "Schlüssel und Ausweis dabei", "Tür abschließen",
        ]),
    ]
}

struct ChecklistControls: View {
    @Environment(Hub.self) private var hub
    @State private var newList: Checklist?

    var body: some View {
        @Bindable var model = hub.checklist
        if let active = model.active {
            Section(active.title) {
                Text(model.finished ? "Alle Schritte erledigt 🎉" : (model.currentStep ?? ""))
                    .font(.headline)
                HStack(spacing: 32) {
                    Button { model.previous() } label: { Image(systemName: "chevron.left.circle.fill").font(.largeTitle) }
                    Spacer()
                    Text(model.progressText).monospacedDigit()
                    Spacer()
                    Button { model.next() } label: { Image(systemName: "chevron.right.circle.fill").font(.largeTitle) }
                }
                .buttonStyle(.borderless)
                Button { model.toggleVoice() } label: {
                    Label(model.voiceActive ? "Sprachsteuerung aus" : "Sprachsteuerung an",
                          systemImage: model.voiceActive ? "mic.slash" : "mic")
                }
                Button("Beenden", role: .destructive) { model.end() }
            }
        }
        Section {
            ForEach(model.lists) { list in
                HStack {
                    Button { model.begin(list) } label: {
                        VStack(alignment: .leading) {
                            Text(list.title)
                            Text("\(list.steps.count) Schritte").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    NavigationLink { ChecklistEditor(list: list) } label: { Image(systemName: "pencil") }
                        .fixedSize()
                }
            }
            .onDelete { model.delete(at: $0) }
            Button { newList = model.add() } label: {
                Label("Neue Liste", systemImage: "plus")
            }
        } header: {
            Text("Listen")
        } footer: {
            Text("Antippen startet die Liste. Sprachsteuerung: „weiter“, „zurück“, „wiederholen“. Die Lautstärketasten blättern, wenn sie oben eingeschaltet sind.")
        }
        Section {
            Toggle("Schritte vorlesen", isOn: $model.speakSteps)
            Picker("Sprache", selection: $model.voiceLocale) {
                ForEach(CaptionsModel.sourceLanguages, id: \.self) { Text(CaptionsControls.name($0)).tag($0) }
            }
        } footer: {
            if let error = model.errorText { Text(error).foregroundStyle(.red) }
        }
        .navigationDestination(item: $newList) { ChecklistEditor(list: $0) }
    }
}

private struct ChecklistEditor: View {
    @Environment(Hub.self) private var hub
    @State var list: Checklist
    @State private var stepsText = ""

    var body: some View {
        Form {
            TextField("Titel", text: $list.title)
            Section {
                TextEditor(text: $stepsText).frame(minHeight: 300)
            } header: {
                Text("Schritte")
            } footer: {
                Text("Ein Schritt pro Zeile. Rezepte oder Anleitungen lassen sich hier einfach einfügen.")
            }
        }
        .navigationTitle(list.title)
        .onAppear { stepsText = list.steps.joined(separator: "\n") }
        .onDisappear {
            list.steps = stepsText.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            hub.checklist.update(list)
        }
    }
}

struct ChecklistGlasses: View {
    let model: ChecklistModel

    var body: some View {
        if let active = model.active {
            VStack(alignment: .leading, spacing: 30) {
                HStack {
                    Text(active.title)
                    Spacer()
                    if model.voiceActive { Image(systemName: "mic.fill").foregroundStyle(.green) }
                    Text(model.progressText).monospacedDigit()
                }
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                ProgressView(value: Double(model.index), total: Double(max(active.steps.count, 1)))
                    .tint(.cyan)
                Spacer(minLength: 0)
                if model.finished {
                    Label("Fertig!", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 90, weight: .bold))
                        .foregroundStyle(.green)
                } else {
                    Text(model.currentStep ?? "")
                        .font(.system(size: 64, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(4)
                        .minimumScaleFactor(0.6)
                    if active.steps.indices.contains(model.index + 1) {
                        Text("Danach: \(active.steps[model.index + 1])")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 50)
        } else {
            VStack(spacing: 16) {
                Image(systemName: "checklist").font(.system(size: 90))
                Text("Liste am iPhone wählen").font(.system(size: 40, weight: .medium))
            }
            .foregroundStyle(.gray)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
