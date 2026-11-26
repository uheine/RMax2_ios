import SwiftUI
import UIKit

/// Ab iOS 27 verbindet iOS die Szene für das externe Display nur noch, wenn ein
/// sichtbarer View-Controller sie als Scene-Accessory registriert. Sonst wird gespiegelt.
/// Unter iOS 26 greift weiterhin die Info.plist-Konfiguration.
struct GlassesRegistration: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> RegistrationController { RegistrationController() }
    func updateUIViewController(_ controller: RegistrationController, context: Context) {}

    final class RegistrationController: UIViewController {
        private var registration: AnyObject?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            if #available(iOS 27.0, *) {
                let configuration = UISceneConfiguration(name: "Glasses", sessionRole: .windowExternalDisplayNonInteractive)
                configuration.delegateClass = GlassesSceneDelegate.self
                let accessory = UISceneAccessory.externalNonInteractive(sceneConfiguration: configuration)
                let registration = registerSceneAccessory(accessory)
                registration.isEnabled = true
                self.registration = registration
            }
        }
    }
}
