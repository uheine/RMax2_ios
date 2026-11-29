import AVFoundation
import MediaPlayer
import SwiftUI

/// Lautstärketasten als Fernbedienung (Prompter blättern, nächster Schritt …).
/// Die Lautstärke wird nach jedem Druck auf die Mitte zurückgesetzt, damit beide Richtungen wirken.
@MainActor
final class VolumeButtons {
    static let shared = VolumeButtons()

    var onPress: ((Int) -> Void)?
    /// Unsichtbare Systemansicht: unterdrückt die Lautstärke-Einblendung und erlaubt das Zurücksetzen.
    let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))

    private var observation: NSKeyValueObservation?
    private var resetting = false
    private let neutral: Float = 0.5

    private init() {}

    /// Im App-Store-Build aus: Richtlinie 2.5.9 verbietet, die Lautstärketasten umzuwidmen.
    #if APPSTORE
    static let isAvailable = false
    #else
    static let isAvailable = true
    #endif

    var active: Bool { observation != nil }

    func start() {
        guard Self.isAvailable, observation == nil else { return }
        AudioSessionControl.activateForVolumeButtons()
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.old, .new]) { _, change in
            guard let old = change.oldValue, let new = change.newValue, old != new else { return }
            Task { @MainActor in VolumeButtons.shared.changed(from: old, to: new) }
        }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            resetToNeutral()
        }
    }

    func stop() {
        observation?.invalidate()
        observation = nil
    }

    private func changed(from old: Float, to new: Float) {
        if resetting {
            resetting = false
            return
        }
        onPress?(new > old ? 1 : -1)
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            resetToNeutral()
        }
    }

    private func resetToNeutral() {
        guard let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first,
              abs(slider.value - neutral) > 0.01 else { return }
        resetting = true
        slider.value = neutral
    }
}

/// Hängt die unsichtbare Lautstärke-Ansicht in die Oberfläche.
struct VolumeButtonsHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.clipsToBounds = true
        view.addSubview(VolumeButtons.shared.volumeView)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
