import MapKit
import SwiftUI

/// One mountain on the map, ready to draw.
struct SnowMapItem: Identifiable, Equatable {
    let id: String, name: String, state: String, lat: Double, lon: Double
    let value: Double?                                           // inches in the chosen window; nil is unknown
    let text: String                                             // "14\"", "~3\"" or "–"
    let spoken: String
    let order: Int                                               // 0 is the snowiest
    let isLabeled: Bool
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// Where the map opens. A new `key` moves it again.
struct SnowMapFit: Equatable {
    let key: String, points: [SIMD2<Double>]                     // lat, lon
}

struct SnowMapRadar: Equatable { var frames: [RadarFrame] = [], index = 0 }

final class SnowMapAnnotation: NSObject, MKAnnotation {
    var item: SnowMapItem
    var coordinate: CLLocationCoordinate2D { item.coordinate }
    init(_ item: SnowMapItem) { self.item = item }
}
final class SnowMapYouAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    init(_ c: CLLocationCoordinate2D) { coordinate = c }
}

/// MKMapView, because SwiftUI's Map has no tile overlays on iOS 17.
struct SnowMapView: UIViewRepresentable {
    let items: [SnowMapItem]                                     // snowiest first
    let selectedID: String?
    let fit: SnowMapFit
    let focus: CLLocationCoordinate2D?                           // set once by a Radar button or the top 5, then cleared by onFocused
    let you: SIMD2<Double>?
    let radar: SnowMapRadar
    let insets: UIEdgeInsets                                     // what the panels cover, so Apple's credit and the labels stay visible
    let onSelect: (String?) -> Void
    let onFocused: () -> Void
    let onRadarTile: @MainActor @Sendable (RadarTileKey) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = SnowMapUIKitView(), c = context.coordinator
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = style
        map.isPitchEnabled = false; map.isRotateEnabled = false
        map.showsCompass = false
        map.insetsLayoutMarginsFromSafeArea = false
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 20_000)      // about zoom 12, as on the web
        map.delegate = c
        map.onLayout = { [weak c, weak map] in if let map { c?.laidOut(map) } }
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = c
        map.addGestureRecognizer(tap)
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) { context.coordinator.update(map, to: self) }
    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        map.delegate = nil
        coordinator.setMoving(false)
    }

    // MARK: -

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var view: SnowMapView
        private var items: [SnowMapItem] = []
        private var annotations: [String: SnowMapAnnotation] = [:]
        private var selectedID: String?
        private var you: SnowMapYouAnnotation?
        private var overlays: [RadarTileOverlay] = []            // one per frame, in order
        private var shownFrame: RadarFrame?
        private var fitKey: String?
        private var isTidying = false
        private var insets = UIEdgeInsets.zero
        private static var moves = 0                             // shared by every map, like the budget it reports to
        private static let radarAlpha = 0.55, tapRadius = SnowTheme.minTarget / 2

        init(_ view: SnowMapView) { self.view = view }

        func update(_ map: MKMapView, to new: SnowMapView) {
            view = new
            if insets != new.insets { insets = new.insets; map.layoutMargins = insets; tidyLabels(map) }
            syncDots(map)
            syncYou(map)
            syncRadar(map)
            moveIfAsked(map)
        }
        func laidOut(_ map: MKMapView) { moveIfAsked(map); tidyLabels(map) }

        // MARK: Camera

        private func moveIfAsked(_ map: MKMapView) {
            // MapKit fits what it's given inside the layout margins, so the panels must be measured first and never padded for again.
            let room = map.bounds.inset(by: view.insets).size
            guard view.insets.bottom > 0, room.width > 0, room.height > 0 else { return }
            if let focus = view.focus {
                let animated = fitKey != nil
                fitKey = view.fit.key
                map.setVisibleMapRect(Self.rect(around: focus, zoom: 8, size: room), animated: animated)
                let done = view.onFocused
                Task { @MainActor in done() }                    // not while SwiftUI is updating
            } else if fitKey != view.fit.key, !view.fit.points.isEmpty {
                let animated = fitKey != nil
                fitKey = view.fit.key
                map.setVisibleMapRect(Self.rect(holding: view.fit.points, size: room), edgePadding: UIEdgeInsets(top: 24, left: 24, bottom: 16, right: 24), animated: animated)
            }
        }
        private static func rect(around c: CLLocationCoordinate2D, zoom: Double, size: CGSize) -> MKMapRect {
            let p = MKMapPoint(c), perPoint = MKMapSize.world.width / (256 * pow(2, zoom)), w = size.width * perPoint, h = size.height * perPoint
            return MKMapRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
        }
        /// Never closer than zoom 9, so one mountain still shows its surroundings.
        private static func rect(holding points: [SIMD2<Double>], size: CGSize) -> MKMapRect {
            let all = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint(CLLocationCoordinate2D(latitude: $1.x, longitude: $1.y)), size: MKMapSize(width: 0, height: 0))) }
            let least = MKMapSize.world.width / (256 * 512) * size.width
            return all.insetBy(dx: min(0, (all.width - least) / 2), dy: min(0, (all.height - least) / 2))
        }

        // MARK: Dots

        private func syncDots(_ map: MKMapView) {
            if items != view.items {
                items = view.items
                let ids = Set(items.map(\.id)), gone = annotations.filter { !ids.contains($0.key) }
                map.removeAnnotations(Array(gone.values))
                for id in gone.keys { annotations[id] = nil }
                var added: [SnowMapAnnotation] = []
                for item in items {
                    if let a = annotations[item.id] {
                        guard a.item != item else { continue }
                        a.item = item
                        (map.view(for: a) as? SnowMapDotView)?.show(item, isSelected: item.id == view.selectedID)
                    } else {
                        let a = SnowMapAnnotation(item)
                        annotations[item.id] = a; added.append(a)
                    }
                }
                map.addAnnotations(added)
                tidyLabels(map)
            }
            if selectedID != view.selectedID {
                for id in [selectedID, view.selectedID].compactMap({ $0 }) {
                    if let a = annotations[id], let dot = map.view(for: a) as? SnowMapDotView { dot.show(a.item, isSelected: id == view.selectedID) }
                }
                selectedID = view.selectedID
                tidyLabels(map)
            }
        }
        private func syncYou(_ map: MKMapView) {
            let now = you.map { SIMD2($0.coordinate.latitude, $0.coordinate.longitude) }
            guard now != view.you else { return }
            if let you { map.removeAnnotation(you) }
            you = view.you.map { SnowMapYouAnnotation(CLLocationCoordinate2D(latitude: $0.x, longitude: $0.y)) }
            if let you { map.addAnnotation(you) }
        }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let a = annotation as? SnowMapAnnotation {
                let dot = map.dequeueReusableAnnotationView(withIdentifier: "dot") as? SnowMapDotView ?? SnowMapDotView(annotation: a, reuseIdentifier: "dot")
                dot.annotation = a
                dot.onActivate = { [weak self] id in self?.view.onSelect(id) }
                dot.show(a.item, isSelected: a.item.id == view.selectedID)
                return dot
            }
            if annotation is SnowMapYouAnnotation {
                let v = map.dequeueReusableAnnotationView(withIdentifier: "you") as? SnowMapYouView ?? SnowMapYouView(annotation: annotation, reuseIdentifier: "you")
                v.annotation = annotation
                return v
            }
            return nil
        }
        func mapView(_ map: MKMapView, didAdd views: [MKAnnotationView]) { tidyLabels(map) }

        // MARK: Taps

        /// The nearest dot within a 44pt circle. In a cluster this beats MapKit, which picks whichever dot is on top.
        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let map = tap.view as? MKMapView else { return }
            let at = tap.location(in: map)
            let near = items.map { item in
                let p = map.convert(item.coordinate, toPointTo: map)
                return (item: item, away: hypot(p.x - at.x, p.y - at.y))
            }.filter { $0.away <= max(Self.tapRadius, UpcomingAnalyzer.dotRadius($0.item.value) + 6) }.min { $0.away < $1.away }
            view.onSelect(near?.item.id)
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        // MARK: Labels

        func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) { setMoving(true) }
        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
            setMoving(false)
            tidyLabels(map)
        }
        func setMoving(_ moving: Bool) {
            Self.moves += 1
            Task { [move = Self.moves] in await RadarTileBudget.shared.setMoving(moving, move: move) }
        }
        private func tidyLabels(_ map: MKMapView) {
            guard !isTidying else { return }
            isTidying = true
            Task { @MainActor [weak self, weak map] in           // once per pass, after MapKit has placed new views
                guard let self else { return }
                isTidying = false
                if let map { placeLabels(map) }
            }
        }
        /// The snowiest labels that don't overlap a snowier one, 6 at most on a phone (declutterLabels). MapKit's own collision
        /// handling hides the whole view, dot included, so it can't do this.
        private func placeLabels(_ map: MKMapView) {
            let room = map.bounds.inset(by: view.insets), most = map.bounds.width < 600 ? 6 : 10
            var shown: [CGRect] = []
            for item in items where item.isLabeled {
                guard let a = annotations[item.id], let dot = map.view(for: a) as? SnowMapDotView else { continue }
                let size = dot.labelSize, p = map.convert(item.coordinate, toPointTo: map), r = UpcomingAnalyzer.dotRadius(item.value)
                var box = CGRect(x: p.x - size.width / 2, y: p.y - r - 3 - size.height, width: size.width, height: size.height)
                // A label hanging off a side slides back in; one off the top or bottom hides.
                let slide = box.minX < room.minX + 2 ? room.minX + 2 - box.minX : box.maxX > room.maxX - 2 ? room.maxX - 2 - box.maxX : 0
                box = box.offsetBy(dx: slide, dy: 0)
                let fits = shown.count < most && map.bounds.contains(p) && box.minY >= room.minY && box.maxY <= room.maxY && box.width <= room.width
                    && !shown.contains { $0.insetBy(dx: -2, dy: -1).intersects(box) }
                dot.placeLabel(visible: fits, slide: slide)
                if fits { shown.append(box) }
            }
        }

        // MARK: Radar

        /// One overlay per frame, kept for as long as the frame is. Showing another frame only changes opacity.
        private func syncRadar(_ map: MKMapView) {
            let radar = view.radar
            if overlays.map(\.frame) != radar.frames {
                let kept = Dictionary(overlays.map { ($0.frame, $0) }, uniquingKeysWith: { a, _ in a }), wanted = Set(radar.frames)
                map.removeOverlays(overlays.filter { !wanted.contains($0.frame) })
                let need = view.onRadarTile
                shownFrame = radar.frames.indices.contains(radar.index) ? radar.frames[radar.index] : nil       // before adding: MapKit asks for renderers
                overlays = radar.frames.map { frame in
                    if let old = kept[frame] { return old }
                    let new = RadarTileOverlay(frame: frame, onNeed: { key in Task { @MainActor in need(key) } }, load: { try await RadarTileBudget.shared.data($0) })
                    map.addOverlay(new, level: .aboveRoads)      // town names stay readable; dots are always above overlays
                    return new
                }
            } else {
                shownFrame = radar.frames.indices.contains(radar.index) ? radar.frames[radar.index] : nil
            }
            for overlay in overlays {
                guard let renderer = map.renderer(for: overlay) else { continue }
                let alpha = overlay.frame == shownFrame ? Self.radarAlpha : 0
                if renderer.alpha != alpha { renderer.alpha = alpha }
            }
        }
        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let overlay = overlay as? RadarTileOverlay else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKTileOverlayRenderer(tileOverlay: overlay)
            renderer.alpha = overlay.frame == shownFrame ? Self.radarAlpha : 0
            return renderer
        }
    }
}

/// The first real size arrives in layout, after updateUIView.
private final class SnowMapUIKitView: MKMapView {
    var onLayout: (() -> Void)?
    private var laidOutSize = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOutSize { laidOutSize = bounds.size; onLayout?() }
    }
}

// MARK: - Dots

/// A dot sized and colored by inches, with its name above it for the snowiest few.
final class SnowMapDotView: MKAnnotationView {
    var onActivate: ((String) -> Void)?
    private let dot = UIView(), plate = UIView(), label = UILabel()
    private var item: SnowMapItem?
    private var isPicked = false
    private(set) var labelSize = CGSize.zero
    private static let outline = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.85) : UIColor(red: 15 / 255, green: 26 / 255, blue: 44 / 255, alpha: 0.6) }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isEnabled = false                                        // the map's own tap handler picks the nearest dot
        canShowCallout = false
        displayPriority = .required                              // no dot is ever hidden
        collisionMode = .none
        plate.backgroundColor = UIColor(SnowTheme.C.surface).withAlphaComponent(0.92)
        plate.layer.cornerRadius = SnowTheme.Radius.chip; plate.layer.cornerCurve = .continuous
        plate.isHidden = true
        plate.addSubview(label)
        addSubview(dot); addSubview(plate)
        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (v: SnowMapDotView, _: UITraitCollection) in v.paint() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (v: SnowMapDotView, _: UITraitCollection) in v.write() }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
    override func prepareForReuse() { super.prepareForReuse(); plate.isHidden = true }

    func show(_ item: SnowMapItem, isSelected: Bool) {
        self.item = item; isPicked = isSelected
        let r = UpcomingAnalyzer.dotRadius(item.value), side = max(SnowTheme.minTarget, 2 * r)
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        dot.frame = CGRect(x: side / 2 - r, y: side / 2 - r, width: 2 * r, height: 2 * r)
        dot.layer.cornerRadius = r
        updateZPriority()
        accessibilityLabel = item.spoken
        accessibilityHint = "Shows every snow window"
        if !item.isLabeled { plate.isHidden = true }
        paint(); write()
    }
    private func paint() {
        let known = item?.value.map { SnowTheme.C.amount($0) }
        dot.backgroundColor = known.map { UIColor($0).withAlphaComponent(0.9) } ?? .clear
        let line = isPicked ? UIColor(SnowTheme.C.ink) : Self.outline
        dot.layer.borderColor = line.resolvedColor(with: traitCollection).cgColor
        dot.layer.borderWidth = isPicked ? 3 : known == nil ? 1.5 : 1
    }
    private func write() {
        guard let item, item.isLabeled else { label.attributedText = nil; labelSize = .zero; return }
        let fits = UITraitCollection(preferredContentSizeCategory: min(traitCollection.preferredContentSizeCategory, .extraExtraExtraLarge))
        let size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: fits).pointSize
        let text = NSMutableAttributedString(string: item.name + " ", attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: UIColor(SnowTheme.C.ink)])
        text.append(NSAttributedString(string: item.text, attributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold), .foregroundColor: UIColor(SnowTheme.C.ink)]))
        label.attributedText = text
        label.sizeToFit()
        labelSize = CGSize(width: ceil(label.bounds.width) + 10, height: ceil(label.bounds.height) + 4)
        placeLabel(visible: !plate.isHidden, slide: 0)
    }
    func placeLabel(visible: Bool, slide: CGFloat) {
        plate.isHidden = !visible
        plate.frame = CGRect(x: bounds.midX - labelSize.width / 2 + slide, y: dot.frame.minY - 3 - labelSize.height, width: labelSize.width, height: labelSize.height)
        label.frame = plate.bounds.insetBy(dx: 5, dy: 2)
        updateZPriority()
    }
    private func updateZPriority() {
        guard let item else { return }
        if isPicked { zPriority = .max }
        else if !plate.isHidden { zPriority = MKAnnotationViewZPriority(rawValue: Float(950 - min(40, item.order))) }
        else { zPriority = MKAnnotationViewZPriority(rawValue: Float(850 - min(800, item.order))) }
    }
    override func accessibilityActivate() -> Bool {
        guard let item else { return false }
        onActivate?(item.id)
        return true
    }
}

/// Where the drive times start.
final class SnowMapYouView: MKAnnotationView {
    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
        backgroundColor = UIColor(SnowTheme.C.good)
        layer.cornerRadius = 8; layer.borderWidth = 2; layer.borderColor = UIColor.white.cgColor
        isEnabled = false
        displayPriority = .required; collisionMode = .none; zPriority = .max
        let label = UILabel()
        label.text = "You"
        label.font = .systemFont(ofSize: 11, weight: .bold); label.textColor = UIColor(SnowTheme.C.good)
        label.sizeToFit()
        label.center = CGPoint(x: 8, y: 24)
        addSubview(label)
        isAccessibilityElement = true
        accessibilityLabel = "You, where drive times start"
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
}
