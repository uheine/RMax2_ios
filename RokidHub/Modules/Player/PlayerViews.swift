import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct PlayerControls: View {
    @Environment(Hub.self) private var hub
    @State private var pickerItem: PhotosPickerItem?
    @State private var importing = false
    @State private var importingSubtitles = false
    @State private var loading = false

    private static let subtitleTypes: [UTType] = [
        UTType(filenameExtension: "srt"), UTType(filenameExtension: "vtt"), .plainText,
    ].compactMap { $0 }

    var body: some View {
        @Bindable var model = hub.player
        Section {
            PhotosPicker(selection: $pickerItem, matching: .videos, preferredItemEncoding: .current) {
                Label("Aus Fotos wählen", systemImage: "photo.on.rectangle")
            }
            Button { importing = true } label: { Label("Aus Dateien wählen", systemImage: "folder") }
            HStack {
                TextField("Stream-Adresse (http…)", text: $model.streamAddress)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { Task { await model.openStream() } }
                Button("Öffnen") { Task { await model.openStream() } }
                    .disabled(model.streamAddress.isEmpty)
            }
            if loading { ProgressView("Lade Video …") }
        } footer: {
            Text("„Dateien“ erreicht auch Netzlaufwerke (SMB) und Cloud-Ordner. Streams: direkte MP4/MOV- oder HLS-Adresse, z. B. aus Plex oder Jellyfin.")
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
                if let resumed = model.resumedFrom {
                    HStack {
                        Text("Fortgesetzt bei \(Self.time(resumed))").foregroundStyle(.secondary)
                        Spacer()
                        Button("Von vorn") { model.restartFromBeginning() }.buttonStyle(.borderless)
                    }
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

            Section("Untertitel") {
                if let name = model.subtitleName {
                    LabeledContent("Datei", value: name)
                    LabeledContent("Größe") { Slider(value: $model.subtitleSize, in: 24...70, step: 2) }
                    Stepper("Versatz: \(model.subtitleDelay, specifier: "%+.1f") s", value: $model.subtitleDelay, in: -30...30, step: 0.5)
                    Button("Untertitel entfernen", role: .destructive) { model.removeSubtitles() }
                } else {
                    Button { importingSubtitles = true } label: { Label("SRT/VTT-Datei laden", systemImage: "captions.bubble") }
                }
            }
            .fileImporter(isPresented: $importingSubtitles, allowedContentTypes: Self.subtitleTypes) { result in
                guard case .success(let url) = result else { return }
                model.loadSubtitles(from: url)
            }

            Section("Leinwand") {
                LabeledContent("Größe \(Int(model.screenScale * 100)) %") {
                    Slider(value: $model.screenScale, in: 0.5...1, step: 0.05)
                }
                LabeledContent("Höhe") { Slider(value: $model.screenOffset, in: -200...200, step: 10) }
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
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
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
        } else if model.format == .sbs {
            // Jede Hälfte (ein Auge) wird für sich verkleinert, sonst verschöbe sich die Tiefe.
            HStack(spacing: 0) {
                eye(leading: true)
                eye(leading: false)
            }
        } else {
            ZStack(alignment: .bottom) {
                PlayerLayerView(player: model.player)
                subtitle(squeeze: 1)
            }
            .scaleEffect(model.screenScale)
            .offset(y: model.screenOffset)
        }
    }

    private func eye(leading: Bool) -> some View {
        ZStack(alignment: .bottom) {
            PlayerLayerView(player: model.player)
                .frame(width: GlassesCanvas.size.width, height: GlassesCanvas.size.height)
                .offset(x: leading ? GlassesCanvas.size.width / 4 : -GlassesCanvas.size.width / 4)
                .frame(width: GlassesCanvas.size.width / 2)
                .clipped()
            subtitle(squeeze: 0.5)
        }
        .scaleEffect(model.screenScale)
        .offset(y: model.screenOffset)
        .frame(width: GlassesCanvas.size.width / 2)
        .clipped()
    }

    @ViewBuilder
    private func subtitle(squeeze: CGFloat) -> some View {
        if let text = model.subtitle {
            Text(text)
                .font(.system(size: model.subtitleSize, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .shadow(color: .black, radius: 3)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                .frame(width: GlassesCanvas.size.width * 0.9)
                .scaleEffect(x: squeeze, y: 1)
                .padding(.bottom, 40)
        }
    }
}
