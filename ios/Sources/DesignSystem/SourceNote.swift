import SwiftUI

/// Where numbers came from, what "~" means, and one link out.
struct SourceNote: View {
    let text: String
    var explainsEstimates = false
    var link: (title: String, url: URL)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text + (explainsEstimates ? "\(text.isEmpty ? "" : " ")~ means a forecast-model estimate, not a measurement." : ""))
                .accessibilityLabel(text.spoken + (explainsEstimates ? " Numbers marked about are forecast-model estimates, not measurements." : ""))
                .fixedSize(horizontal: false, vertical: true)
            if let link {
                SafariLink(url: link.url) {
                    HStack(spacing: 3) { Text(link.title); Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true) }
                        .foregroundStyle(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                }
            }
        }
        .font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
