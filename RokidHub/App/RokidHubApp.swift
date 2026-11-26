import SwiftUI
import UIKit

@main
struct RokidHubApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(Hub.shared)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if session.role == .windowExternalDisplayNonInteractive {
            let config = UISceneConfiguration(name: "Glasses", sessionRole: session.role)
            config.delegateClass = GlassesSceneDelegate.self
            return config
        }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}

/// Eigene Szene für die Rokid-Brille (externes Display per USB-C).
/// So zeigt die Brille eigenen Inhalt statt das iPhone zu spiegeln.
final class GlassesSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let host = UIHostingController(rootView: GlassesView().environment(Hub.shared))
        host.view.backgroundColor = .black
        window.rootViewController = host
        self.window = window
        window.makeKeyAndVisible()
        MainActor.assumeIsolated { Hub.shared.glassesConnected = true }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        MainActor.assumeIsolated { Hub.shared.glassesConnected = false }
    }
}
