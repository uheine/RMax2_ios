import SwiftUI
import WebKit

/// Webseite in der Brille, gesteuert vom iPhone (Adresse, Scrollen per Touchpad, Zoom).
/// Ein WKWebView kann nur an einer Stelle hängen: Die Brille bekommt die echte Ansicht,
/// alle anderen Stellen (iPhone-Vorschau, zweites Auge im 3D-Modus) zeigen ein Standbild.
@MainActor
@Observable
final class BrowserModel: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    var address = Stored.string("browser.address", "https://de.m.wikipedia.org")
    var zoom = Stored.double("browser.zoom", 1.3) {
        didSet {
            Stored.set(zoom, "browser.zoom")
            webView.pageZoom = zoom
        }
    }
    var dark = Stored.bool("browser.dark", true) {
        didSet {
            Stored.set(dark, "browser.dark")
            applyDark()
        }
    }
    private(set) var title: String?
    private(set) var loading = false
    private(set) var snapshot: UIImage?
    private(set) var errorText: String?

    private var snapshotTask: Task<Void, Never>?
    private var started = false

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: CGRect(origin: .zero, size: GlassesCanvas.size), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.pageZoom = zoom
        webView.isOpaque = false
        webView.backgroundColor = .black
    }

    func open() {
        var text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if !text.contains("://") {
            text = text.contains(".") && !text.contains(" ")
                ? "https://" + text
                : "https://duckduckgo.com/?q=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text)
        }
        guard let url = URL(string: text) else { return }
        errorText = nil
        address = text
        Stored.set(text, "browser.address")
        webView.load(URLRequest(url: url))
    }

    func back() { webView.goBack() }
    func forward() { webView.goForward() }
    func reload() { webView.reload() }

    func scroll(by delta: CGFloat) {
        let scrollView = webView.scrollView
        let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        let y = min(maxY, max(0, scrollView.contentOffset.y + delta))
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
    }

    func scrollToTop() { webView.scrollView.setContentOffset(.zero, animated: true) }

    // MARK: Standbild für Vorschau / zweites Auge

    func startSnapshots() {
        if !started {
            started = true
            open()
        }
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.webView.window != nil, let image = try? await self.webView.takeSnapshot(configuration: nil) {
                    self.snapshot = image
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func stopSnapshots() {
        snapshotTask?.cancel()
        snapshotTask = nil
    }

    private func applyDark() {
        let script = """
            (function(){var id='rokid-dark';var s=document.getElementById(id);
            if(\(dark)){if(!s){s=document.createElement('style');s.id=id;
            s.textContent='html{filter:invert(1) hue-rotate(180deg);background:#fff}img,video,picture,canvas{filter:invert(1) hue-rotate(180deg)}';
            document.documentElement.appendChild(s);}}else if(s){s.remove();}})();
            """
        webView.evaluateJavaScript(script)
    }

    // MARK: WKNavigationDelegate

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.loading = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.loading = false
            self.title = self.webView.title
            if let url = self.webView.url?.absoluteString { self.address = url }
            self.applyDark()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in
            self.loading = false
            self.errorText = text
        }
    }
}

struct BrowserControls: View {
    @Environment(Hub.self) private var hub
    @State private var lastDrag: CGFloat = 0

    var body: some View {
        @Bindable var model = hub.browser
        Section {
            HStack {
                TextField("Adresse oder Suchbegriff", text: $model.address)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { model.open() }
                if model.loading { ProgressView() }
            }
            HStack(spacing: 28) {
                Button { model.back() } label: { Image(systemName: "chevron.backward") }
                Button { model.forward() } label: { Image(systemName: "chevron.forward") }
                Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                Spacer()
                Button { model.scrollToTop() } label: { Image(systemName: "arrow.up.to.line") }
                Button { model.scroll(by: -400) } label: { Image(systemName: "chevron.up") }
                Button { model.scroll(by: 400) } label: { Image(systemName: "chevron.down") }
            }
            .buttonStyle(.borderless)
            .font(.title3)
        } footer: {
            if let error = model.errorText { Text(error).foregroundStyle(.red) }
        }
        Section {
            RoundedRectangle(cornerRadius: 14)
                .fill(.quaternary)
                .frame(height: 180)
                .overlay(Label("Hier wischen zum Scrollen", systemImage: "hand.draw").foregroundStyle(.secondary))
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            model.scroll(by: -(value.translation.height - lastDrag) * 2.5)
                            lastDrag = value.translation.height
                        }
                        .onEnded { _ in lastDrag = 0 }
                )
            LabeledContent("Zoom \(Int(model.zoom * 100)) %") { Slider(value: $model.zoom, in: 0.8...2.5, step: 0.1) }
            Toggle("Dunkle Darstellung", isOn: $model.dark)
        } header: {
            Text("Touchpad")
        }
    }
}

struct BrowserGlasses: View {
    let model: BrowserModel
    @Environment(\.glassesPrimary) private var primary

    var body: some View {
        if primary {
            WebHost(webView: model.webView)
        } else if let snapshot = model.snapshot {
            Image(uiImage: snapshot).resizable().scaledToFit()
        } else {
            Color.black
        }
    }
}

/// Hängt den gemeinsamen WKWebView in diese Stelle der Oberfläche.
private struct WebHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) { attach(to: container) }

    private func attach(to container: UIView) {
        guard webView.superview !== container else { return }
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}

extension EnvironmentValues {
    /// true an der Stelle, die echte Ansichten (Web) bekommt; sonst Standbild.
    @Entry var glassesPrimary = true
}
