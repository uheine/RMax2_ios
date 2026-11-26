@preconcurrency import AVFoundation
import CoreImage
import SwiftUI

/// Kamera-Monitor: das Livebild der iPhone-Kamera erscheint in der Brille.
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
    var mirrored = false
    var showGrid = false
    /// Drehung des Bildes in Grad (0 = Querformat).
    var rotation: Double = 0 { didSet { applyRotation() } }

    let frames = FrameBroadcaster()
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "camera.session")
    private let frameQueue = DispatchQueue(label: "camera.frames", qos: .userInteractive)
    private var device: AVCaptureDevice?
    private var outputAdded = false

    func start() {
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                errorText = "Kamerazugriff nicht erlaubt (Einstellungen → RokidHub)."
                return
            }
            configure()
        }
    }

    func stop() {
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
}

/// Nimmt Kamerabilder entgegen und setzt sie als Inhalt aller angemeldeten Ebenen.
final class FrameBroadcaster: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let context = CIContext()
    private let lock = NSLock()
    private let layers = NSHashTable<CALayer>.weakObjects()

    func add(_ layer: CALayer) { lock.withLock { layers.add(layer) } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = sampleBuffer.imageBuffer else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = context.createCGImage(image, from: image.extent) else { return }
        let targets = lock.withLock { layers.allObjects }
        guard !targets.isEmpty else { return }
        DispatchQueue.main.async {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            targets.forEach { $0.contents = cgImage }
            CATransaction.commit()
        }
    }
}

struct CameraControls: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var model = hub.camera
        Section {
            Toggle("Frontkamera", isOn: $model.useFrontCamera)
            LabeledContent("Zoom \(model.zoom, specifier: "%.1f")×") {
                Slider(value: $model.zoom, in: 1...max(model.maxZoom, 1.1))
            }
            Picker("Drehung", selection: $model.rotation) {
                Text("0°").tag(0.0)
                Text("90°").tag(90.0)
                Text("180°").tag(180.0)
                Text("270°").tag(270.0)
            }
            .pickerStyle(.segmented)
            Toggle("Spiegeln", isOn: $model.mirrored)
            Toggle("Raster einblenden", isOn: $model.showGrid)
        } footer: {
            if let error = model.errorText {
                Text(error).foregroundStyle(.red)
            } else {
                Text("Nützlich als Sucher, Blick um die Ecke oder Rückfahrhilfe. Die Kamera läuft nur in diesem Tab.")
            }
        }
    }
}

struct CameraGlasses: View {
    let model: CameraModel

    var body: some View {
        ZStack {
            CameraFrameView(frames: model.frames)
                .scaleEffect(x: model.mirrored ? -1 : 1)
            if model.showGrid {
                GridOverlay().stroke(.white.opacity(0.35), lineWidth: 2)
            }
            if !model.running {
                Text(model.errorText ?? "Kamera startet …")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(.gray)
            }
        }
    }
}

private struct GridOverlay: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let x = rect.width * CGFloat(i) / 3, y = rect.height * CGFloat(i) / 3
            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: rect.height))
            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return p
    }
}

/// Zeigt die verteilten Kamerabilder an.
struct CameraFrameView: UIViewRepresentable {
    let frames: FrameBroadcaster

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.layer.contentsGravity = .resizeAspect
        frames.add(view.layer)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
