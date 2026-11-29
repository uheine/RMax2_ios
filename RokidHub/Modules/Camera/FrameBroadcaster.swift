@preconcurrency import AVFoundation
import CoreImage
import QuartzCore

/// Bildfilter für Lupe und schlechte Sicht.
enum CameraFilter: String, CaseIterable, Identifiable {
    case none = "Normal", contrast = "Kontrast", yellow = "Gelb/Schwarz", inverted = "Invertiert", bright = "Aufhellen"
    var id: String { rawValue }
}

/// Nimmt Kamerabilder entgegen, wendet den Filter an und setzt sie als Inhalt aller angemeldeten Ebenen.
/// Merkt sich das letzte Bild (für Texterkennung und Fotos) und schreibt auf Wunsch ein Video.
final class FrameBroadcaster: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let context = CIContext()
    private let lock = NSLock()
    private let layers = NSHashTable<CALayer>.weakObjects()
    private var filter: CameraFilter = .none
    private var frozen = false
    private var last: CGImage?
    private var recorder: MovieRecorder?

    func add(_ layer: CALayer) { lock.withLock { layers.add(layer) } }
    func setFilter(_ value: CameraFilter) { lock.withLock { filter = value } }
    func setFrozen(_ value: Bool) { lock.withLock { frozen = value } }
    var lastImage: CGImage? { lock.withLock { last } }

    func startRecording(to url: URL) { lock.withLock { recorder = MovieRecorder(url: url) } }

    func stopRecording() async -> URL? {
        let current = lock.withLock { () -> MovieRecorder? in
            defer { recorder = nil }
            return recorder
        }
        return await current?.finish()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let (filter, frozen, recorder) = lock.withLock { (self.filter, self.frozen, self.recorder) }
        recorder?.append(sampleBuffer)
        guard !frozen, let buffer = sampleBuffer.imageBuffer else { return }
        let image = Self.apply(filter, to: CIImage(cvPixelBuffer: buffer))
        guard let cgImage = context.createCGImage(image, from: image.extent) else { return }
        let targets = lock.withLock {
            last = cgImage
            return layers.allObjects
        }
        guard !targets.isEmpty else { return }
        DispatchQueue.main.async {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            targets.forEach { $0.contents = cgImage }
            CATransaction.commit()
        }
    }

    private static func apply(_ filter: CameraFilter, to image: CIImage) -> CIImage {
        let gray: () -> CIImage = {
            image.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0, kCIInputContrastKey: 1.9, kCIInputBrightnessKey: 0.05,
            ])
        }
        switch filter {
        case .none:
            return image
        case .contrast:
            return gray()
        case .yellow:
            return gray().applyingFilter("CIFalseColor", parameters: [
                "inputColor0": CIColor(red: 0, green: 0, blue: 0),
                "inputColor1": CIColor(red: 1, green: 0.9, blue: 0),
            ])
        case .inverted:
            return gray().applyingFilter("CIColorInvert")
        case .bright:
            return image
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 1.6])
                .applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.04, "inputSharpness": 0.6])
        }
    }
}

/// Schreibt die Kamerabilder als H.264-Film. Wird auf der Bild-Queue gefüttert.
private final class MovieRecorder: @unchecked Sendable {
    private let url: URL
    private var writer: AVAssetWriter?
    private var receiver: AVAssetWriterInput.SampleBufferReceiver?
    private let lock = NSLock()

    init(url: URL) {
        self.url = url
        try? FileManager.default.removeItem(at: url)
    }

    func append(_ sampleBuffer: CMSampleBuffer) {
        lock.withLock {
            if writer == nil { setUp(with: sampleBuffer) }
            guard let writer, let receiver, writer.status == .writing else { return }
            // Echtzeit: Ist der Encoder gerade nicht bereit, wird das Bild verworfen statt gewartet.
            _ = try? receiver.appendImmediately(CMReadySampleBuffer(unsafeBuffer: sampleBuffer))
        }
    }

    private func setUp(with sampleBuffer: CMSampleBuffer) {
        guard let format = sampleBuffer.formatDescription,
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        let size = format.dimensions
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
        ])
        guard writer.canAdd(input) else { return }
        let receiver = writer.inputReceiver(for: input)
        guard (try? writer.start()) != nil else { return }
        writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
        self.writer = writer
        self.receiver = receiver
    }

    func finish() async -> URL? {
        let (writer, receiver) = lock.withLock { (self.writer, self.receiver) }
        guard let writer, writer.status == .writing else { return nil }
        receiver?.finish()
        await writer.finishWriting()
        return writer.status == .completed ? url : nil
    }
}
