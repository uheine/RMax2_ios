import AVFoundation
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Video-Player für 2D, Side-by-Side-3D und Apple-Spatial-Videos (werden nach SBS umgewandelt).
@MainActor
@Observable
final class PlayerModel {
    enum Format: String { case flat = "2D", sbs = "3D Side-by-Side", spatial = "Spatial Video" }

    let player = AVPlayer()
    private(set) var title: String?
    private(set) var format: Format = .flat
    private(set) var isPlaying = false
    private(set) var current: Double = 0
    private(set) var duration: Double = 0
    private(set) var converting = false
    private(set) var convertProgress: Double = 0
    private(set) var errorText: String?
    private(set) var resumedFrom: Double?

    // Untertitel
    private(set) var cues: [SubtitleCue] = []
    private(set) var subtitleName: String?
    var subtitleSize = Stored.double("player.subSize", 40) { didSet { Stored.set(subtitleSize, "player.subSize") } }
    var subtitleDelay: Double = 0

    // Virtuelle Leinwand
    var screenScale = Stored.double("player.scale", 1) { didSet { Stored.set(screenScale, "player.scale") } }
    var screenOffset = Stored.double("player.offset", 0) { didSet { Stored.set(screenOffset, "player.offset") } }

    var streamAddress = Stored.string("player.stream", "") { didSet { Stored.set(streamAddress, "player.stream") } }

    private var sourceURL: URL?
    private var timeObserver: Any?
    private var converter: SpatialConverter?
    private var lastSavedSecond = -1

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    private func tick(_ seconds: Double) {
        current = seconds
        isPlaying = player.rate != 0
        let second = Int(seconds)
        if isPlaying, second % 5 == 0, second != lastSavedSecond {
            lastSavedSecond = second
            savePosition()
            updateNowPlaying()
        }
    }

    var subtitle: String? {
        let t = current - subtitleDelay
        return cues.first { $0.start <= t && t <= $0.end }?.text
    }

    func load(_ url: URL, name: String) async {
        errorText = nil
        pause()
        savePosition()
        sourceURL = url
        title = name
        resumedFrom = nil
        cues = []
        subtitleName = nil
        let asset = AVURLAsset(url: url)
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                errorText = "Keine Videospur gefunden."
                return
            }
            let traits = try await track.load(.mediaCharacteristics)
            let size = try await track.load(.naturalSize)
            if traits.contains(.containsStereoMultiviewVideo) {
                format = .spatial
            } else {
                // Breite ≥ 2× Höhe deutet auf Full-SBS hin.
                format = size.width >= size.height * 2 ? .sbs : .flat
            }
            duration = try await asset.load(.duration).seconds
        } catch {
            errorText = error.localizedDescription
            return
        }
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        current = 0
        // Dort weitermachen, wo zuletzt aufgehört wurde.
        let saved = Self.positions[name] ?? 0
        if saved > 10, duration.isFinite, saved < duration - 10 {
            seek(to: saved)
            resumedFrom = saved
        }
        updateNowPlaying()
    }

    /// Video aus dem Netz (MP4, MOV oder HLS-Stream, z. B. aus Plex oder Jellyfin).
    func openStream() async {
        let text = streamAddress.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: text), url.scheme?.hasPrefix("http") == true else {
            errorText = "Bitte eine gültige http(s)-Adresse eingeben."
            return
        }
        await load(url, name: url.deletingPathExtension().lastPathComponent)
    }

    func reportError(_ text: String) { errorText = text }

    func setFormatSBS(_ on: Bool) {
        guard format != .spatial else { return }
        format = on ? .sbs : .flat
    }

    func restartFromBeginning() {
        seek(to: 0)
        resumedFrom = nil
    }

    /// Spatial Video → Full-SBS (links | rechts), danach Wiedergabe der neuen Datei.
    func convertSpatial() async {
        guard let sourceURL, sourceURL.isFileURL, format == .spatial, !converting else {
            if sourceURL?.isFileURL == false { errorText = "Streams lassen sich nicht umwandeln – Datei vorher laden." }
            return
        }
        converting = true
        convertProgress = 0
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent + "-SBS.mov")
        let converter = SpatialConverter()
        self.converter = converter
        do {
            try await converter.convert(from: sourceURL, to: output) { [weak self] value in
                Task { @MainActor in self?.convertProgress = value }
            }
            converting = false
            await load(output, name: (title ?? "Video") + " (SBS)")
            format = .sbs
        } catch {
            converting = false
            errorText = error.localizedDescription
        }
        self.converter = nil
    }

    // MARK: Untertitel

    func loadSubtitles(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            errorText = "Untertitel konnten nicht gelesen werden."
            return
        }
        cues = SubtitleCue.parse(text)
        subtitleName = cues.isEmpty ? nil : url.lastPathComponent
        if cues.isEmpty { errorText = "Keine Untertitel in der Datei gefunden (SRT oder WebVTT)." }
    }

    func removeSubtitles() {
        cues = []
        subtitleName = nil
    }

    // MARK: Wiedergabe

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard player.currentItem != nil else { return }
        isPlaying = true
        Task {
            try? await AudioSessionControl.activate(.playback, mode: .moviePlayback)
            guard isPlaying else { return }
            player.play()
            updateNowPlaying()
        }
    }

    func pause() {
        player.pause()
        isPlaying = false
        savePosition()
        updateNowPlaying()
    }

    func seek(to seconds: Double) {
        let target = max(0, min(seconds, duration))
        current = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    func skip(_ delta: Double) { seek(to: current + delta) }

    private func updateNowPlaying() {
        RemoteCommands.updateNowPlaying(title: title, duration: duration.isFinite ? duration : 0,
                                        position: current, playing: isPlaying)
    }

    // MARK: Position merken

    private static var positions: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "player.positions") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "player.positions") }
    }

    private func savePosition() {
        guard let title, duration > 0 else { return }
        var all = Self.positions
        all[title] = current > duration - 10 ? 0 : current
        if all.count > 100 { all = all.filter { $0.value > 0 } }
        Self.positions = all
    }
}

/// Ein Untertitel-Eintrag aus SRT oder WebVTT.
struct SubtitleCue {
    let start: Double
    let end: Double
    let text: String

    static func parse(_ source: String) -> [SubtitleCue] {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        var cues: [SubtitleCue] = []
        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeIndex].components(separatedBy: "-->")
            guard parts.count == 2, let start = time(parts[0]), let end = time(parts[1]) else { continue }
            let text = lines[(timeIndex + 1)...].joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if !text.isEmpty { cues.append(SubtitleCue(start: start, end: end, text: text)) }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// „00:01:02,500“ oder „01:02.500“ → Sekunden.
    private static func time(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        let fields = value.replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap { Double($0) }
        guard (2...3).contains(fields.count) else { return nil }
        return fields.reduce(0) { $0 * 60 + $1 }
    }
}

/// Video aus der Fotomediathek, als Datei in den temporären Ordner kopiert.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: target)
            return Self(url: target)
        }
    }
}

/// UIKit-Hülle für AVPlayerLayer (mehrere Ebenen können denselben Player zeigen).
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        view.playerLayer.player = player
    }

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
