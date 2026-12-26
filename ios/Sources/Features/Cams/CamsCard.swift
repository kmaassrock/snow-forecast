import SwiftUI
import UIKit

/// One camera and the mountain it belongs to; `index` is its place in the viewer.
struct CamsItem: Identifiable, Hashable {
    let resortID: String, resortName: String, cam: Cam, index: Int
    var id: String { "\(resortID)#\(index)" }
}

/// app.js "webcams": which cams to show, in which order, and the addresses that get a new picture.
enum CamsList {
    /// `CamViewer(resortID:)` shows every mountain's snow stake when it is given this instead of a mountain.
    static let stakesID = "__stakes__"

    static func isStake(_ cam: Cam) -> Bool { cam.name.range(of: "snow (stake|depth)", options: [.regularExpression, .caseInsensitive]) != nil }

    static func items(_ resortID: String, _ catalog: Catalog, favorites: [String]) -> [CamsItem] {
        if resortID == stakesID { let s = stakes(catalog, favorites: favorites); return s.favorites + s.others }
        let name = catalog.byID[resortID]?.name ?? resortID
        return (catalog.cams[resortID] ?? []).enumerated().map { CamsItem(resortID: resortID, resortName: name, cam: $1, index: $0) }
    }
    /// stakeList: one stake a mountain, favorites first in their saved order, the rest A–Z.
    static func stakes(_ catalog: Catalog, favorites: [String]) -> (favorites: [CamsItem], others: [CamsItem]) {
        let all = catalog.resorts.compactMap { r in catalog.cams[r.id]?.first(where: isStake).map { (r, $0) } }
        let mine = favorites.compactMap { id in all.first { $0.0.id == id } }
        let rest = all.filter { !favorites.contains($0.0.id) }.sorted { $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
        let items = (mine + rest).enumerated().map { CamsItem(resortID: $1.0.id, resortName: $1.0.name, cam: $1.1, index: $0) }
        return (Array(items.prefix(mine.count)), Array(items.dropFirst(mine.count)))
    }
    /// camSrc: a stamp that changes every `seconds`, so the camera's host is asked for a new picture.
    static func url(_ cam: Cam, every seconds: TimeInterval, now: Date) -> URL? {
        URL(string: "\(cam.img)\(cam.img.contains("?") ? "&" : "?")t=\(Int(now.timeIntervalSince1970 / seconds))")
    }
}

/// Summary's cams. A camera that fails loses its tile; the card is gone when the mountain has neither cams nor a webcam page.
struct CamsCard: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let r = env.mountain.resort, cams = CamsList.items(r.id, env.catalog, favorites: []), page = env.catalog.camPages[r.id].flatMap { URL(string: $0) }
        if !cams.isEmpty || page != nil {
            Card(title: "Cams", hint: cams.isEmpty ? nil : "Tap to see it bigger") {
                Button("All snow stakes") { env.router.sheet = .snowStakes }
                    .font(SnowTheme.F.body.weight(.semibold)).tint(SnowTheme.C.accent)
                    .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            } content: {
                VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                    if !cams.isEmpty { CamsGrid(items: cams) { env.router.sheet = .camViewer(resortID: r.id, index: $0.index) }.id(r.id) }
                    if let page {
                        SafariLink(url: page) {
                            HStack(spacing: 3) {
                                Text("All webcams on \(r.name)'s site").multilineTextAlignment(.leading)
                                Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                            }
                            .font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                        }
                    }
                }
            }
        }
    }
}

/// Two columns, one at accessibility sizes, with a new picture every 5 minutes.
struct CamsGrid: View {
    let items: [CamsItem]
    var showsResort = false                                      // snow stakes are named by their mountain
    let open: (CamsItem) -> Void
    @State private var failed: Set<String> = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shown = items.filter { !failed.contains($0.id) }
        if !shown.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SnowTheme.Space.s), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: SnowTheme.Space.s) {
                ForEach(shown) { item in
                    CamsGridTile(item: item, showsResort: showsResort) { open(item) } onFail: { failed.insert(item.id) }
                }
            }
        }
    }
}

private struct CamsGridTile: View {
    let item: CamsItem, showsResort: Bool
    let open: () -> Void, onFail: () -> Void

    var body: some View {
        Button(action: open) {
            TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 300)) { clock in
                CamsPicture(url: CamsList.url(item.cam, every: 300, now: clock.date), onFail: onFail)
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay(alignment: .bottom) {
                Text(showsResort ? item.resortName : item.cam.name).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SnowTheme.Space.s).padding(.top, SnowTheme.Space.xl).padding(.bottom, 6)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            }
            .overlay(alignment: .topTrailing) {
                if item.cam.lapse != nil, !showsResort {
                    Text("Timelapse").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.65), in: Capsule()).padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsResort ? "\(item.resortName) snow stake" : "\(item.cam.name) webcam\(item.cam.lapse == nil ? "" : ", has a timelapse")")
        .accessibilityHint("Opens it bigger")
        .accessibilityAddTraits(.isButton)
    }
}

/// A small copy of the newest picture, held in memory only. The old one stays up until the next lands.
private struct CamsPicture: View {
    let url: URL?
    let onFail: () -> Void
    @State private var image: UIImage?

    var body: some View {
        SnowTheme.C.surface2
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "video").foregroundStyle(SnowTheme.C.ink3) }
            }
            .clipped()
            .task(id: url) {
                guard let url else { return onFail() }
                let found = await CamsLoader.thumbnail(url)
                if Task.isCancelled { return }                   // scrolled away, not a broken camera
                if let found { image = found } else if image == nil { onFail() }
            }
    }
}

private enum CamsLoader {
    private static let session = URLSession(configuration: .ephemeral)
    static func thumbnail(_ url: URL) async -> UIImage? {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
              let full = UIImage(data: data), full.size.width > 0, full.size.height > 0 else { return nil }
        let k = min(1, 640 / full.size.width)
        return await full.byPreparingThumbnail(ofSize: CGSize(width: full.size.width * k, height: full.size.height * k))
    }
}
