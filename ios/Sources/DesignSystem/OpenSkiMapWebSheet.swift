import SwiftUI
import WebKit

/// The live trail map: the only WKWebView in the app.
struct OpenSkiMapWebSheet: View {
    let resort: Resort
    @State private var phase = OpenSkiMapWebView.Phase.loading
    @State private var attempt = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var url: URL { URL(string: "https://openskimap.org/#13.6/\(resort.lat)/\(resort.lon)")! }

    var body: some View {
        NavigationStack {
            OpenSkiMapWebView(url: url, phase: $phase).id(attempt)
                .ignoresSafeArea(edges: .bottom)
                .overlay {
                    switch phase {
                    case .loading: ProgressView("Loading map…")
                    case .ready: EmptyView()
                    case .failed:
                        ContentUnavailableView {
                            Label("Can't load the map", systemImage: "map")
                        } description: { Text("Check your connection and try again.") } actions: {
                            Button("Try again") { phase = .loading; attempt += 1 }.buttonStyle(.borderedProminent)
                        }
                        .background(SnowTheme.C.canvas)
                    }
                }
                .navigationTitle(resort.name).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button("Open in Safari", systemImage: "safari") { openURL(url) } }
                }
        }
    }
}

private struct OpenSkiMapWebView: UIViewRepresentable {
    enum Phase { case loading, ready, failed }
    let url: URL
    @Binding var phase: Phase

    func makeCoordinator() -> Coordinator { Coordinator(phase: $phase) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()               // nothing from the site outlives the sheet
        let v = WKWebView(frame: .zero, configuration: config)
        v.navigationDelegate = context.coordinator
        v.isOpaque = false; v.backgroundColor = .clear
        v.load(URLRequest(url: url, timeoutInterval: 30))
        return v
    }
    func updateUIView(_ v: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let phase: Binding<Phase>
        init(phase: Binding<Phase>) { self.phase = phase }
        /// Links to other sites (credits, resort pages) open in Safari; this view only ever shows the map.
        func webView(_ v: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url, let host = url.host() else { return .allow }
            if host == "openskimap.org" || host.hasSuffix(".openskimap.org") { return .allow }
            await UIApplication.shared.open(url)
            return .cancel
        }
        func webView(_ v: WKWebView, didFinish navigation: WKNavigation!) { phase.wrappedValue = .ready }
        func webView(_ v: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
        func webView(_ v: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
        private func fail(_ error: Error) { if (error as NSError).code != NSURLErrorCancelled { phase.wrappedValue = .failed } }
    }
}
