import SwiftUI
import UIKit

/// Pinch 1–6×, double-tap to zoom, for cams and trail maps. Change `reloadToken` to fetch the same address again:
/// the old picture and zoom stay until the new one lands. Pictures are kept in memory only, never on disk.
struct ZoomableImageView: UIViewRepresentable {
    let url: URL
    var reloadToken = 0
    /// Called on the main actor after each load: false means there is no picture to show for this try.
    var onResult: ((Bool) -> Void)?

    func makeUIView(context: Context) -> UIScrollView { ZoomingScrollView() }
    func updateUIView(_ v: UIScrollView, context: Context) {
        guard let v = v as? ZoomingScrollView else { return }
        v.onResult = onResult
        v.load(url, token: reloadToken)
    }
    static func dismantleUIView(_ v: UIScrollView, coordinator: ()) { (v as? ZoomingScrollView)?.cancel() }
}

private final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
    var onResult: ((Bool) -> Void)?
    private let picture = UIImageView()
    private var shown: (url: URL, token: Int)?
    private var task: Task<Void, Never>?
    private var laidOut = CGSize.zero
    private static let session = URLSession(configuration: .ephemeral)

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1; maximumZoomScale = 6
        showsHorizontalScrollIndicator = false; showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = false                   // the caller names the picture
        addSubview(picture)
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func cancel() { task?.cancel(); onResult = nil }
    func load(_ url: URL, token: Int) {
        guard shown?.url != url || shown?.token != token else { return }
        if shown?.url != url { picture.image = nil; setZoomScale(1, animated: false) }
        shown = (url, token)
        task?.cancel()
        task = Task { [weak self] in
            var request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 30)
            request.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
            var image: UIImage?
            if let (data, response) = try? await Self.session.data(for: request), (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 {
                image = await UIImage(data: data)?.byPreparingForDisplay()
            }
            guard let self, !Task.isCancelled else { return }
            if let image {
                let sameShape = self.picture.image?.size == image.size
                self.picture.image = image
                if !sameShape { self.fit() }
            }
            self.onResult?(image != nil)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if laidOut != bounds.size { fit() }
        center()
    }
    /// Scale 1 is the whole picture fitted to the view.
    private func fit() {
        laidOut = bounds.size
        setZoomScale(1, animated: false)
        guard let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let k = min(bounds.width / size.width, bounds.height / size.height)
        picture.frame = CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k)
        contentSize = picture.frame.size
        center()
    }
    private func center() {
        let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
        if contentInset.left != x || contentInset.top != y { contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x) }
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        let animated = !UIAccessibility.isReduceMotionEnabled
        guard zoomScale <= 1.01 else { return setZoomScale(1, animated: animated) }
        let p = tap.location(in: picture), k: CGFloat = 2.5, size = CGSize(width: bounds.width / k, height: bounds.height / k)
        zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: animated)
    }
}
