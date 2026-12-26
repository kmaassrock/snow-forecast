import CoreTransferable
import Photos
import SwiftUI

/// A look at the forecast picture, with Share and Save to Photos (02 §4.14).
struct SharePictureSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var picture: SharePicture?
    @State private var isSaving = false
    @State private var problem: SharePhotoSaver.Problem?
    @State private var toast: String?
    @State private var toasts = 0

    var body: some View {
        NavigationStack {
            Group {
                if let picture { preview(picture) } else { waiting }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SnowTheme.C.canvas)
            .navigationTitle("Share as picture").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .snowToast($toast, serial: toasts)
        .task(id: drawing) { await draw() }
    }

    // MARK: Drawing

    /// Whatever can change the picture while the sheet is open.
    private struct Drawing: Equatable { let resort: String, elevation: Elevation, fetchedAt: Date?, days: Int?, today: DayKey?, offline: Bool, report: ResortReport?, stationAsOf: Date?, stationSnow: Double? }
    private var drawing: Drawing {
        let m = env.mountain, s = env.extras.station
        return Drawing(resort: m.resort.id, elevation: m.elevation, fetchedAt: m.forecast?.fetchedAt, days: m.forecast?.days.count, today: m.forecast?.todayStr,
                       offline: m.isOffline, report: env.extras.report, stationAsOf: s?.asOf, stationSnow: s?.h24)
    }
    private func draw() async {
        guard let context = env.mountain.context(),
              let content = ShareCardContent(context, report: env.extras.report, station: env.extras.station, saved: env.mountain.isOffline),
              let image = SharePicture.image(of: content) else { picture = nil; return }
        let png = await Task.detached(priority: .userInitiated) { image.pngData() }.value
        guard !Task.isCancelled else { return }
        picture = png.map { SharePicture(name: content.name, fileName: "\(context.resort.id)-snow-forecast.png", spoken: content.spoken, image: image, png: $0) }
    }

    // MARK: Views

    @ViewBuilder private var waiting: some View {
        if case .failed = env.mountain.phase, env.mountain.forecast == nil {
            ContentUnavailableView("No forecast to share yet", systemImage: "photo", description: Text("Check your connection and try again."))
        } else {
            ProgressView("Drawing the picture…")
        }
    }

    private func preview(_ picture: SharePicture) -> some View {
        Image(uiImage: picture.image).resizable().interpolation(.high).scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: SnowTheme.Radius.card, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .accessibilityElement().accessibilityAddTraits(.isImage)
            .accessibilityLabel("Forecast picture. \(picture.spoken)")
            .padding(SnowTheme.Space.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) { actions(picture) }
    }

    private func actions(_ picture: SharePicture) -> some View {
        VStack(spacing: SnowTheme.Space.m) {
            if let problem { ShareProblemNote(problem: problem) }
            ShareLink(item: picture, preview: SharePreview("\(picture.name) snow forecast", image: Image(uiImage: picture.image))) {
                Label("Share picture", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).foregroundStyle(SnowTheme.C.onAccent)
            Button { Task { await save(picture) } } label: {
                Label("Save to Photos", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).disabled(isSaving)
        }
        .font(.headline).controlSize(.large)
        .padding(.horizontal, SnowTheme.Space.l).padding(.bottom, SnowTheme.Space.m)
    }

    private func save(_ picture: SharePicture) async {
        isSaving = true
        defer { isSaving = false }
        problem = await SharePhotoSaver.save(picture.png, name: picture.fileName)
        if let problem { AccessibilityNotification.Announcement(problem.text).post() } else { toast = "Saved to Photos"; toasts += 1 }
    }
}

/// Toasts only confirm, so anything that went wrong is written here instead (02 §5).
private struct ShareProblemNote: View {
    let problem: SharePhotoSaver.Problem
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(problem.text).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true)
            if problem == .notAllowed, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
                    .font(SnowTheme.F.body.weight(.semibold)).frame(minHeight: SnowTheme.minTarget)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SnowTheme.Space.m)
        .background(SnowTheme.C.surface, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
    }
}

struct SharePicture: Transferable {
    let name: String, fileName: String, spoken: String
    let image: UIImage, png: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }.suggestedFileName { $0.fileName }
    }

    /// ImageRenderer ignores the app's environment, so everything the picture depends on is set here (03 §5.3).
    @MainActor static func image(of content: ShareCardContent) -> UIImage? {
        let renderer = ImageRenderer(content: ShareCardView(content: content)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.locale, Locale(identifier: "en_US_POSIX")))
        renderer.proposedSize = ProposedViewSize(ShareCardView.size)
        renderer.scale = 1                                       // 1080 × 1350 pixels, not the screen's 3x
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

/// Outside any actor on purpose: Photos runs the change block on its own queue.
enum SharePhotoSaver {
    enum Problem: Equatable, Sendable {
        case notAllowed, failed
        var text: String {
            switch self {
            case .notAllowed: "This app isn't allowed to add pictures to Photos. You can turn that on in Settings, or use Share picture instead."
            case .failed: "Couldn't save the picture. Try again, or use Share picture instead."
            }
        }
    }
    /// Asks for add-only access the first time. Nil means it was saved.
    static func save(_ png: Data, name: String) async -> Problem? {
        guard [.authorized, .limited].contains(await PHPhotoLibrary.requestAuthorization(for: .addOnly)) else { return .notAllowed }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = name
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: options)
            }
            return nil
        } catch { return .failed }
    }
}
