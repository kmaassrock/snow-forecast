import SafariServices
import SwiftUI

extension URL {
    /// SFSafariViewController throws on anything but web addresses.
    var isWeb: Bool { ["http", "https"].contains(scheme?.lowercased()) }
}

/// Every external page. Two resort sites are plain http, which Safari's view allows.
struct SafariSheet: View {
    let url: URL
    var body: some View {
        if url.isWeb { SafariView(url: url).ignoresSafeArea() } else { ContentUnavailableView("Can't open this link", systemImage: "link") }
    }
}

private struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let v = SFSafariViewController(url: url)
        v.preferredControlTintColor = UIColor(SnowTheme.C.accent)
        v.dismissButtonStyle = .done
        return v
    }
    func updateUIViewController(_ v: SFSafariViewController, context: Context) {}
}
