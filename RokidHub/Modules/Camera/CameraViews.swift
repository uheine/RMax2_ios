import SwiftUI

struct CameraControls: View {
    @Environment(Hub.self) private var hub

    var body: some View {
        @Bindable var model = hub.camera
        Section {
            LabeledContent("Zoom \(model.zoom, specifier: "%.1f")×") {
                Slider(value: $model.zoom, in: 1...max(model.maxZoom, 1.1))
            }
            Picker("Filter", selection: $model.filter) {
                ForEach(CameraFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Standbild", isOn: $model.frozen)
            Toggle("Frontkamera", isOn: $model.useFrontCamera)
            Picker("Drehung", selection: $model.rotation) {
                Text("0°").tag(0.0)
                Text("90°").tag(90.0)
                Text("180°").tag(180.0)
                Text("270°").tag(270.0)
            }
            .pickerStyle(.segmented)
            Toggle("Spiegeln", isOn: $model.mirrored)
            Toggle("Raster einblenden", isOn: $model.showGrid)
        } header: {
            Text("Bild & Lupe")
        } footer: {
            if let error = model.errorText {
                Text(error).foregroundStyle(.red)
            } else {
                Text("Als Lupe: Zoom hoch, Filter „Gelb/Schwarz“ oder „Kontrast“, dann Standbild zum Lesen. Die Kamera läuft nur in diesem Tab.")
            }
        }
        Section {
            Button {
                Task { await model.recognizeText() }
            } label: {
                if model.recognizing { ProgressView() } else { Label("Text erkennen", systemImage: "text.viewfinder") }
            }
            Toggle("Laufend erkennen", isOn: $model.continuousText)
            Picker("Übersetzen nach", selection: $model.translateTo) {
                ForEach(CaptionsModel.targetLanguages, id: \.self) { code in
                    Text(code.isEmpty ? "Nicht übersetzen" : CaptionsControls.name(code)).tag(code)
                }
            }
            Toggle("Vorlesen", isOn: $model.readAloud)
            Toggle("Text in der Brille zeigen", isOn: $model.showTextInGlasses)
            if let text = model.translatedText ?? model.recognizedText {
                Text(text).textSelection(.enabled)
                HStack {
                    Button("Nochmal vorlesen") { Speaker.shared.say(text, language: model.translatedText == nil ? "de-DE" : model.translateTo) }
                    Spacer()
                    Button("Ausblenden", role: .destructive) { model.clearText() }
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text("Text lesen")
        }
        Section {
            HStack {
                Button { Task { await model.savePhoto() } } label: { Label("Foto", systemImage: "camera.shutter.button") }
                Spacer()
                Button { Task { await model.toggleRecording() } } label: {
                    Label(model.recording ? "Stopp" : "Video", systemImage: model.recording ? "stop.circle.fill" : "record.circle")
                        .foregroundStyle(model.recording ? .red : .accentColor)
                }
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Aufnehmen")
        } footer: {
            Text(model.savedMessage ?? "Fotos (mit Filter) und Videos (ohne Filter) landen in der Fotomediathek.")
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
            VStack {
                HStack(spacing: 18) {
                    if model.recording { Label("REC", systemImage: "record.circle.fill").foregroundStyle(.red) }
                    if model.frozen { Label("Standbild", systemImage: "pause.fill").foregroundStyle(.yellow) }
                    Spacer()
                }
                .font(.system(size: 30, weight: .bold))
                .padding(30)
                Spacer()
                if model.showTextInGlasses, let text = model.translatedText ?? model.recognizedText {
                    Text(text)
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(6)
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
                        .padding(30)
                }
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
