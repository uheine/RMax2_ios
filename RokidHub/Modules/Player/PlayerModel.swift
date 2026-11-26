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

    private var sourceURL: URL?
    private var timeObserver: Any?
    private var converter: SpatialConverter?

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.current = time.seconds
                self.isPlaying = self.player.rate != 0
            }
        }
    }

    func load(_ url: URL, name: String) async {
        errorText = nil
        pause()
        sourceURL = url
        title = name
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
    }

    func reportError(_ text: String) { errorText = text }

    func setFormatSBS(_ on: Bool) {
        guard format != .spatial else { return }
        format = on ? .sbs : .flat
    }

    /// Spatial Video → Full-SBS (links | rechts), danach Wiedergabe der neuen Datei.
    func convertSpatial() async {
        guard let sourceURL, format == .spatial, !converting else { return }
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

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard player.currentItem != nil else { return }
        isPlaying = true
        Task {
            try? await AudioSessionControl.activate(.playback, mode: .moviePlayback)
            guard isPlaying else { return }
            player.play()
        }
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        let target = max(0, min(seconds, duration))
        current = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ delta: Double) { seek(to: current + delta) }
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
