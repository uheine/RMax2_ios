@preconcurrency import AVFoundation
import Photos
import SwiftUI
import Translation
import UIKit
import Vision

/// Kamera-Monitor und Lupe: das Livebild der iPhone-Kamera erscheint in der Brille.
/// Eine Session bedient nur eine Vorschau-Ebene zuverlässig. Deshalb werden die Bilder über
/// einen Video-Output gelesen und an beliebig viele Ansichten verteilt (iPhone-Vorschau, Brille, SBS).
@MainActor
@Observable
final class CameraModel {
    private(set) var running = false
    private(set) var errorText: String?
    var useFrontCamera = false { didSet { if running { configure() } } }
    var zoom: Double = 1 { didSet { applyZoom() } }
    private(set) var maxZoom: Double = 5
    var mirrored = Stored.bool("camera.mirrored", false) { didSet { Stored.set(mirrored, "camera.mirrored") } }
    var showGrid = Stored.bool("camera.grid", false) { didSet { Stored.set(showGrid, "camera.grid") } }
    /// Drehung des Bildes in Grad (0 = Querformat).
    var rotation = Stored.double("camera.rotation", 0) {
        didSet {
            Stored.set(rotation, "camera.rotation")
            applyRotation()
        }
    }
    var filter = Stored.value("camera.filter", CameraFilter.none) {
        didSet {
            Stored.set(filter, "camera.filter")
            frames.setFilter(filter)
        }
    }
    /// Standbild: das aktuelle Bild bleibt stehen (zum Lesen).
    var frozen = false { didSet { frames.setFrozen(frozen) } }

    // Texterkennung
    private(set) var recognizedText: String?
    private(set) var translatedText: String?
    private(set) var recognizing = false
    var showTextInGlasses = true
    var readAloud = Stored.bool("camera.readAloud", false) { didSet { Stored.set(readAloud, "camera.readAloud") } }
    /// Leer = nicht übersetzen.
    var translateTo = Stored.string("camera.translateTo", "") { didSet { Stored.set(translateTo, "camera.translateTo") } }
    var continuousText = false { didSet { continuousText ? startContinuous() : (continuousTask?.cancel()) } }
    private(set) var translationConfig: TranslationSession.Configuration?
    private var pendingTranslation: String?
    private var continuousTask: Task<Void, Never>?

    // Aufnahme
    private(set) var recording = false
    private(set) var savedMessage: String?

    let frames = FrameBroadcaster()
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "camera.session")
    private let frameQueue = DispatchQueue(label: "camera.frames", qos: .userInteractive)
    private var device: AVCaptureDevice?
    private var outputAdded = false

    init() { frames.setFilter(filter) }

    func start() {
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                errorText = "Kamerazugriff nicht erlaubt (Einstellungen → 3dMax GlassCast)."
                return
            }
            configure()
        }
    }

    func stop() {
        if recording { Task { await toggleRecording() } }
        continuousText = false
        frozen = false
        running = false
        let session = session
        queue.async { session.stopRunning() }
    }

    private func configure() {
        errorText = nil
        let position: AVCaptureDevice.Position = useFrontCamera ? .front : .back
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device) else {
            errorText = "Keine Kamera verfügbar."
            return
        }
        self.device = device
        maxZoom = min(Double(device.maxAvailableVideoZoomFactor), 10)
        zoom = min(zoom, maxZoom)

        if !outputAdded {
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(frames, queue: frameQueue)
        }
        let session = session, output = output, addOutput = !outputAdded
        let angle = CGFloat(rotation)
        outputAdded = true
        queue.async {
            session.beginConfiguration()
            session.sessionPreset = .hd1920x1080
            session.inputs.forEach { session.removeInput($0) }
            if session.canAddInput(input) { session.addInput(input) }
            if addOutput, session.canAddOutput(output) { session.addOutput(output) }
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
        }
        running = true
        applyZoom()
    }

    private func applyRotation() {
        let output = output, angle = CGFloat(rotation)
        queue.async {
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }

    private func applyZoom() {
        guard let device else { return }
        let factor = CGFloat(max(1, min(zoom, maxZoom)))
        queue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            device.videoZoomFactor = factor
            device.unlockForConfiguration()
        }
    }

    // MARK: Text erkennen, übersetzen, vorlesen

    func recognizeText() async {
        guard !recognizing, let image = frames.lastImage else { return }
        recognizing = true
        defer { recognizing = false }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        do {
            let observations = try await request.perform(on: image)
            let text = observations
                .sorted { $0.boundingBox.origin.y > $1.boundingBox.origin.y }
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
            guard text != recognizedText else { return }
            recognizedText = text.isEmpty ? nil : text
            translatedText = nil
            guard !text.isEmpty else { return }
            if translateTo.isEmpty {
                if readAloud { Speaker.shared.say(text) }
            } else {
                requestTranslation(text)
            }
        } catch {
            errorText = "Texterkennung fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func clearText() {
        recognizedText = nil
        translatedText = nil
        Speaker.shared.stop()
    }

    private func startContinuous() {
        continuousTask?.cancel()
        continuousTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.recognizeText()
                try? await Task.sleep(for: .seconds(2.5))
            }
        }
    }

    private func requestTranslation(_ text: String) {
        pendingTranslation = text
        let target = Locale.Language(identifier: translateTo)
        if translationConfig?.target == target {
            translationConfig?.invalidate()
        } else {
            translationConfig = .init(source: nil, target: target)
        }
    }

    func runTranslation(with session: TranslationSession) async {
        guard let text = pendingTranslation else { return }
        pendingTranslation = nil
        do {
            let result = try await session.translate(text).targetText
            translatedText = result
            if readAloud { Speaker.shared.say(result, language: translateTo) }
        } catch {
            errorText = "Übersetzung fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    // MARK: Foto und Video

    func savePhoto() async {
        guard let image = frames.lastImage else { return }
        let uiImage = UIImage(cgImage: image)
        await saveToPhotos(message: "Foto gesichert") {
            PHAssetChangeRequest.creationRequestForAsset(from: uiImage)
        }
    }

    func toggleRecording() async {
        if recording {
            recording = false
            guard let url = await frames.stopRecording() else {
                savedMessage = "Aufnahme fehlgeschlagen"
                return
            }
            await saveToPhotos(message: "Video gesichert") {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        } else {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("GlassCast-\(UUID().uuidString).mov")
            frames.startRecording(to: url)
            recording = true
            savedMessage = nil
        }
    }

    private func saveToPhotos(message: String, _ change: @escaping @Sendable () -> Void) async {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            savedMessage = "Kein Zugriff auf Fotos (Einstellungen → 3dMax GlassCast)."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges { change() }
            savedMessage = message
        } catch {
            savedMessage = "Sichern fehlgeschlagen: \(error.localizedDescription)"
        }
    }
}
