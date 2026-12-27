import SwiftUI
import Observation

enum AppSheet: Identifiable, Hashable, Sendable {
    case picker, snowStakes, sharePicture, location, alertDetail, widgetHelp
    case dayDetail(DayKey)
    case camViewer(resortID: String, index: Int)
    case openSkiMap(Resort)
    case safari(URL)
    var id: String { String(describing: self) }
    /// Shown as a full-screen cover; every other case is a sheet.
    var isFullScreen: Bool { switch self { case .camViewer, .openSkiMap: true; default: false } }
}

@MainActor @Observable final class AppRouter {
    var tab: AppTab = .forecast
    var section: ForecastSection = .summary          // remembered between launches in LocalSettingsStore
    var resortID = Catalog.defaultResortID
    var selectedDay: DayKey?
    var upcomingMode: UpcomingMode = .rankings
    var passFilter: PassID?                          // shared by all four Upcoming modes; '#pass=' and '#region=' land here
    var regionFilter: String?
    var mapFocusResortID: String?                    // set by Summary's Radar button
    var returnTab: AppTab?                           // drives the hero's "‹ Upcoming" button (02 §2.1)
    var paths: [AppTab: [AppRoute]] = [:]            // one property per line: @Observable rejects `var a, b`
    var sheet: AppSheet?
    var toast: String? { didSet { toastActions = []; if toast != nil { toastSerial += 1 } } }   // confirmations only, never errors
    private(set) var toastActions: [ToastAction] = []
    private(set) var toastSerial = 0                 // changes with every toast, so a repeat shows for its full time
    var alertsShowSettings = false                   // More > Settings & privacy scrolls Alerts to that section
    var favoritesShowSkiLog = false                  // Ski-day toast "View" opens Favorites on the My ski days segment

    func open(resort id: String, section s: ForecastSection? = nil, day: DayKey? = nil) {
        sheet = nil; returnTab = tab == .forecast ? nil : tab
        paths[.forecast] = []; resortID = id; selectedDay = day; if let s { section = s }; tab = .forecast
    }
    /// Summary's Radar button: the Upcoming map, centered on this mountain.
    func openRadar(for resortID: String) { mapFocusResortID = resortID; upcomingMode = .map; tab = .upcoming }
    /// A toast with buttons, such as Undo and View after logging a ski day.
    func showToast(_ text: String, actions: [ToastAction] = []) { toast = text; toastActions = actions }
    func push(_ r: AppRoute) { paths[tab, default: []].append(r) }
    func open(_ link: DeepLink) {
        sheet = nil
        switch link {
        case .resort(let id, let s, let day): open(resort: id, section: s, day: day)
        case .tab(let t): tab = t
        case .rankings(let p, let r): passFilter = p; regionFilter = r; upcomingMode = .rankings; tab = .upcoming
        case .route(let r): tab = .favorites; paths[.favorites] = [r]
        }
    }
}
