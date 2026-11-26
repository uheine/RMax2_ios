@preconcurrency import AVFoundation
import SwiftUI

/// Kamera-Monitor: das Livebild der iPhone-Kamera erscheint in der Brille.
@MainActor
@Observable
final class CameraModel {
    let session = AVCaptureSession()
    private(set) var running = false
    private(set) var errorText: String?
    var useFrontCamera = false { didSet { if running { configure() } } }
    var zoom: Double = 1 { didSet { applyZoom() } }
    private(set) var maxZoom: Double = 5
    var mirrored = false
    var showGrid = false
    /// Drehung des Bildes in Grad (0 = Querformat, iPhone links gedreht).
    var rotation: Double = 0

    private let queue = DispatchQueue(label: "camera.session")
    private var device: AVCaptureDevice?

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
        let session = session
        queue.async {
            session.beginConfiguration()
            session.sessionPreset = .high
            session.inputs.forEach { session.removeInput($0) }
            if session.canAddInput(input) { session.addInput(input) }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
        }
        running = true
        applyZoom()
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
            CameraPreview(session: model.session, rotation: model.rotation)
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

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let rotation: Double

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        if let connection = view.previewLayer.connection,
           connection.isVideoRotationAngleSupported(CGFloat(rotation)) {
            connection.videoRotationAngle = CGFloat(rotation)
        }
    }

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
