import SafariServices
import SwiftUI
import WebKit

/// The site itself, with the parts the app replaces (its Alerts page and the Home Screen
/// widget link) hidden by the `in-app` class.
struct ForecastTab: View {
    @EnvironmentObject private var router: Router
    @StateObject private var model = WebModel()

    var body: some View {
        ZStack {
            SiteWebView(model: model)
                .ignoresSafeArea(edges: .top)
            if model.failed {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.slash").font(.largeTitle)
                    Text("Can't reach the forecast").font(.headline)
                    Text("Check your connection and try again.").foregroundStyle(.secondary)
                    Button("Try again") { model.reload() }.buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground))
            }
        }
        .onChange(of: router.resortToOpen, initial: true) { _, id in
            guard let id else { return }
            model.open(resort: id)
            router.resortToOpen = nil
        }
    }
}

@MainActor
final class WebModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var failed = false
    private var pendingResort: String?
    private var loaded = false

    lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let mark = WKUserScript(source: "document.documentElement.classList.add('in-app');",
                                injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(mark)
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.055, green: 0.09, blue: 0.15, alpha: 1)
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh
        web.load(URLRequest(url: AppConfig.siteURL))
        return web
    }()

    @objc private func pulled(_ control: UIRefreshControl) {
        reload()
        control.endRefreshing()
    }

    func reload() {
        failed = false
        if webView.url == nil { webView.load(URLRequest(url: AppConfig.siteURL)) } else { webView.reload() }
    }

    func open(resort id: String) {
        guard loaded else { pendingResort = id; return }
        // The site switches mountains with switchResort(); older copies of the page only
        // read the #mountain at startup, so fall back to loading it fresh.
        let js = """
        (function (id) {
          if (typeof switchResort === 'function') { switchResort(id); window.scrollTo(0, 0); return true; }
          return false;
        })(\(jsString(id)))
        """
        Task {
            let switched = (try? await webView.evaluateJavaScript(js)) as? Bool
            guard switched != true else { return }
            var parts = URLComponents(url: AppConfig.siteURL, resolvingAgainstBaseURL: false)
            parts?.fragment = id
            if let url = parts?.url { loaded = false; webView.load(URLRequest(url: url)) }
        }
    }

    private func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let arr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        failed = false
        if let id = pendingResort { pendingResort = nil; open(resort: id) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed = true }
    }

    /// Pages on the site stay in the app; everything else (resort sites, cams, maps) opens
    /// in a Safari sheet.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if isSite(url) || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { return .allow }
        openOutside(url)
        return .cancel
    }

    /// Links that open a new window (target="_blank").
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if isSite(url) { webView.load(action.request) } else { openOutside(url) }
        }
        return nil
    }

    private func isSite(_ url: URL) -> Bool {
        url.host == AppConfig.siteURL.host && url.path.hasPrefix(AppConfig.siteURL.path)
    }

    private func openOutside(_ url: URL) {
        guard let scheme = url.scheme?.lowercased() else { return }
        if scheme == "http" || scheme == "https" {
            let safari = SFSafariViewController(url: url)
            topController()?.present(safari, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }

    private func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

struct SiteWebView: UIViewRepresentable {
    let model: WebModel
    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
