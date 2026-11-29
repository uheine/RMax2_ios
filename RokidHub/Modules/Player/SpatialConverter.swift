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
    private let context = CIContext()

    func convert(from input: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: input)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw ConvertError.noVideoTrack }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let size = try await videoTrack.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        let transform = try await videoTrack.load(.preferredTransform)

        try? FileManager.default.removeItem(at: output)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)

        let videoOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            AVVideoDecompressionPropertiesKey: [
                kVTDecompressionPropertyKey_RequestedMVHEVCVideoLayerIDs as String: [0, 1],
            ],
        ])
        let videoProvider = reader.outputProvider(for: videoOut)

        let width = Int(size.width) * 2, height = Int(size.height)
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 30_000_000],
        ])
        videoIn.transform = transform
        let videoReceiver = writer.inputPixelBufferReceiver(for: videoIn, pixelBufferAttributes: CVPixelBufferCreationAttributes(
            pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
            size: CVImageSize(width: width, height: height)
        ))

        var audioProvider: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>?
        var audioReceiver: AVAssetWriterInput.SampleBufferReceiver?
        if let audioTrack {
            audioProvider = reader.outputProvider(for: AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil))
            audioReceiver = writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: nil))
        }

        do {
            try reader.start()
        } catch {
            throw ConvertError.readerFailed(error.localizedDescription)
        }
        do {
            try writer.start()
        } catch {
            throw ConvertError.writerFailed(error.localizedDescription)
        }
        writer.startSession(atSourceTime: .zero)

        let context = context
        do {
            // Video und Audio laufen parallel: Der Writer verschachtelt beide Spuren und wartet sonst aufeinander.
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    while let sample = try await videoProvider.next() {
                        try Task.checkCancellation()
                        let time = sample.presentationTimeStamp
                        let frame = try Self.sideBySide(sample, pool: videoReceiver.pixelBufferPool, context: context,
                                                        width: width, height: height)
                        try await videoReceiver.append(frame, with: time)
                        if duration > 0 { progress(min(time.seconds / duration, 1)) }
                    }
                    videoReceiver.finish()
                }
                if let audioProvider, let audioReceiver {
                    group.addTask {
                        while let sample = try await audioProvider.next() {
                            try Task.checkCancellation()
                            try await audioReceiver.append(sample)
                        }
                        audioReceiver.finish()
                    }
                }
                try await group.waitForAll()
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            if error is CancellationError || error is ConvertError { throw error }
            throw ConvertError.readerFailed(error.localizedDescription)
        }

        await writer.finishWriting()
        guard writer.status == .completed else {
            throw ConvertError.writerFailed(writer.error?.localizedDescription ?? "unbekannt")
        }
        progress(1)
    }

    /// Setzt linkes und rechtes Auge nebeneinander in einen neuen Pixelpuffer.
    private static func sideBySide(_ sample: CMReadySampleBuffer<CMSampleBuffer.DynamicContent>,
                                   pool: CVMutablePixelBuffer.Pool?, context: CIContext,
                                   width: Int, height: Int) throws -> CVReadOnlyPixelBuffer {
        let eyes = sample.withUnsafeSampleBuffer { buffer -> (CIImage, CIImage)? in
            guard let tagged = buffer.taggedBuffers else { return nil }
            var left: CIImage?, right: CIImage?
            for item in tagged {
                guard case .pixelBuffer(let pixels) = item.buffer else { continue }
                if item.tags.contains(.stereoView(.leftEye)) { left = CIImage(cvPixelBuffer: pixels) }
                if item.tags.contains(.stereoView(.rightEye)) { right = CIImage(cvPixelBuffer: pixels) }
            }
            guard let left, let right else { return nil }
            return (left, right)
        }
        guard let (left, right) = eyes else { throw ConvertError.notStereo }
        let out = try pool?.makeMutablePixelBuffer() ?? CVMutablePixelBuffer(CVPixelBufferCreationAttributes(
            pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
            size: CVImageSize(width: width, height: height)
        ))
        let eyeWidth = CGFloat(width / 2)
        let combined = right.transformed(by: CGAffineTransform(translationX: eyeWidth, y: 0)).composited(over: left)
        out.withUnsafeBuffer { buffer in
            context.render(combined, to: buffer, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
        return CVReadOnlyPixelBuffer(out)
    }
}
