@preconcurrency import AVFoundation
import CoreImage
import VideoToolbox

enum ConvertError: LocalizedError {
    case noVideoTrack
    case notStereo
    case readerFailed(String)
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: "Keine Videospur gefunden"
        case .notStereo: "Das Video enthält keine zwei Augenansichten (kein Spatial Video)"
        case .readerFailed(let t): "Lesen fehlgeschlagen: \(t)"
        case .writerFailed(let t): "Schreiben fehlgeschlagen: \(t)"
        }
    }
}

/// Wandelt ein Apple-Spatial-Video (MV-HEVC) in ein Full-SBS-Video (links | rechts, HEVC) um.
/// Audio wird unverändert übernommen.
final class SpatialConverter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "SpatialConverter")
    private let context = CIContext()
    private var reader: AVAssetReader?
    private var writer: AVAssetWriter?

    func convert(from input: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: input)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw ConvertError.noVideoTrack }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let size = try await videoTrack.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        let transform = try await videoTrack.load(.preferredTransform)

        try? FileManager.default.removeItem(at: output)
        let reader = try AVAssetReader(asset: asset)
        nonisolated(unsafe) let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        self.reader = reader
        self.writer = writer

        nonisolated(unsafe) let videoOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            AVVideoDecompressionPropertiesKey: [
                kVTDecompressionPropertyKey_RequestedMVHEVCVideoLayerIDs as String: [0, 1],
            ],
        ])
        reader.add(videoOut)

        let width = Int(size.width) * 2, height = Int(size.height)
        nonisolated(unsafe) let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 30_000_000],
        ])
        videoIn.transform = transform
        videoIn.expectsMediaDataInRealTime = false
        nonisolated(unsafe) let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(videoIn)

        var audioOut: AVAssetReaderTrackOutput?
        var audioIn: AVAssetWriterInput?
        if let audioTrack {
            let out = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            reader.add(out)
            let inp = AVAssetWriterInput(mediaType: .audio, outputSettings: nil)
            inp.expectsMediaDataInRealTime = false
            writer.add(inp)
            audioOut = out
            audioIn = inp
        }

        guard reader.startReading() else { throw ConvertError.readerFailed(reader.error?.localizedDescription ?? "unbekannt") }
        guard writer.startWriting() else { throw ConvertError.writerFailed(writer.error?.localizedDescription ?? "unbekannt") }
        writer.startSession(atSourceTime: .zero)

        let state = Pump()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let group = DispatchGroup()
                group.enter()
                videoIn.requestMediaDataWhenReady(on: queue) { [self] in
                    while videoIn.isReadyForMoreMediaData {
                        guard !state.failed, let sample = videoOut.copyNextSampleBuffer() else {
                            videoIn.markAsFinished()
                            group.leave()
                            return
                        }
                        do {
                            try append(sample, to: adaptor, width: width, height: height)
                            if duration > 0 { progress(min(sample.presentationTimeStamp.seconds / duration, 1)) }
                        } catch {
                            state.fail(error)
                            videoIn.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
                if let input = audioIn, let output = audioOut {
                    // Zugriff nur seriell auf `queue`.
                    nonisolated(unsafe) let audioIn = input, audioOut = output
                    group.enter()
                    audioIn.requestMediaDataWhenReady(on: queue) {
                        while audioIn.isReadyForMoreMediaData {
                            guard !state.failed, let sample = audioOut.copyNextSampleBuffer() else {
                                audioIn.markAsFinished()
                                group.leave()
                                return
                            }
                            audioIn.append(sample)
                        }
                    }
                }
                group.notify(queue: queue) {
                    if let error = state.error {
                        reader.cancelReading()
                        writer.cancelWriting()
                        continuation.resume(throwing: error)
                    } else if reader.status == .failed {
                        writer.cancelWriting()
                        continuation.resume(throwing: ConvertError.readerFailed(reader.error?.localizedDescription ?? "unbekannt"))
                    } else {
                        writer.finishWriting {
                            if writer.status == .completed {
                                continuation.resume()
                            } else {
                                continuation.resume(throwing: ConvertError.writerFailed(writer.error?.localizedDescription ?? "unbekannt"))
                            }
                        }
                    }
                }
            }
        } onCancel: {
            state.fail(CancellationError())
        }
        self.reader = nil
        self.writer = nil
        progress(1)
    }

    private func append(_ sample: CMSampleBuffer, to adaptor: AVAssetWriterInputPixelBufferAdaptor,
                        width: Int, height: Int) throws {
        guard let tagged = sample.taggedBuffers else { throw ConvertError.notStereo }
        var left: CVPixelBuffer?, right: CVPixelBuffer?
        for item in tagged {
            guard case .pixelBuffer(let buffer) = item.buffer else { continue }
            if item.tags.contains(.stereoView(.leftEye)) { left = buffer }
            if item.tags.contains(.stereoView(.rightEye)) { right = buffer }
        }
        guard let left, let right else { throw ConvertError.notStereo }
        guard let pool = adaptor.pixelBufferPool else { throw ConvertError.writerFailed("kein Pixelpuffer-Pool") }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { throw ConvertError.writerFailed("kein Pixelpuffer") }
        let eyeWidth = CGFloat(width / 2)
        let rightShifted = CIImage(cvPixelBuffer: right).transformed(by: CGAffineTransform(translationX: eyeWidth, y: 0))
        let combined = rightShifted.composited(over: CIImage(cvPixelBuffer: left))
        context.render(combined, to: out, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        guard adaptor.append(out, withPresentationTime: sample.presentationTimeStamp) else {
            throw ConvertError.writerFailed(writer?.error?.localizedDescription ?? "unbekannt")
        }
    }
}

/// Gemeinsamer Fehlerzustand von Video- und Audio-Schleife.
private final class Pump: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Error?
    var error: Error? { lock.withLock { stored } }
    var failed: Bool { error != nil }
    func fail(_ error: Error) { lock.withLock { if stored == nil { stored = error } } }
}
