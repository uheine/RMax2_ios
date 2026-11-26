import PhotosUI
import SwiftUI

struct PlayerControls: View {
    @Environment(Hub.self) private var hub
    @State private var pickerItem: PhotosPickerItem?
    @State private var importing = false
    @State private var loading = false

    var body: some View {
        let model = hub.player
        Section {
            PhotosPicker(selection: $pickerItem, matching: .videos, preferredItemEncoding: .current) {
                Label("Aus Fotos wählen", systemImage: "photo.on.rectangle")
            }
            Button { importing = true } label: { Label("Aus Dateien wählen", systemImage: "folder") }
            if loading { ProgressView("Lade Video …") }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie]) { result in
            guard case .success(let url) = result else { return }
            Task { await importFile(url) }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                loading = true
                defer { loading = false }
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    await model.load(movie.url, name: "Video aus Fotos")
                } else {
                    model.reportError("Video konnte nicht aus Fotos geladen werden.")
                }
            }
        }

        if let title = model.title {
            Section {
                LabeledContent("Format", value: model.format.rawValue)
                if model.format == .spatial {
                    if model.converting {
                        ProgressView("Wandle in SBS um …", value: model.convertProgress)
                    } else {
                        Button { Task { await model.convertSpatial() } } label: {
                            Label("In 3D Side-by-Side umwandeln", systemImage: "rectangle.split.2x1")
                        }
                    }
                } else {
                    Toggle("Video ist Side-by-Side (3D)", isOn: Binding(
                        get: { model.format == .sbs }, set: { model.setFormatSBS($0) }))
                }
                if model.duration > 0 {
                    Slider(value: Binding(get: { model.current }, set: { model.seek(to: $0) }),
                           in: 0...model.duration)
                    HStack {
                        Text(Self.time(model.current))
                        Spacer()
                        Text(Self.time(model.duration))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                HStack(spacing: 32) {
                    Spacer()
                    Button { model.skip(-10) } label: { Image(systemName: "gobackward.10") }
                    Button { model.togglePlay() } label: {
                        Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.largeTitle)
                    }
                    Button { model.skip(10) } label: { Image(systemName: "goforward.10") }
                    Spacer()
                }
                .buttonStyle(.borderless)
            } header: {
                Text(title)
            } footer: {
                if model.format == .sbs {
                    Text("Für 3D an der Brille den 3D-Modus einschalten (2D/3D-Taste).")
                }
            }
        }
        if let error = model.errorText {
            Section { Text(error).foregroundStyle(.red) }
        }
    }

    private func importFile(_ url: URL) async {
        loading = true
        defer { loading = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.copyItem(at: url, to: target)
            await hub.player.load(target, name: url.deletingPathExtension().lastPathComponent)
        } catch {
            await hub.player.load(url, name: url.lastPathComponent)
        }
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct PlayerGlasses: View {
    let model: PlayerModel

    var body: some View {
        if model.title == nil {
            VStack(spacing: 16) {
                Image(systemName: "play.rectangle").font(.system(size: 90))
                Text("Video am iPhone auswählen").font(.system(size: 40, weight: .medium))
            }
            .foregroundStyle(.gray)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PlayerLayerView(player: model.player)
        }
    }
}
