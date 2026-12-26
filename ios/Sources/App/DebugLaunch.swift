#if DEBUG
import Foundation

/// Launch arguments for screenshots and offline runs:
/// -fixture powder · -startTab 0…4 · -resort vail · -section daily · -gallery
struct DebugLaunch: Equatable {
    var fixture: String?
    var startTab: AppTab?
    var resort: String?
    var section: ForecastSection?
    var gallery = false

    static let current = DebugLaunch(arguments: ProcessInfo.processInfo.arguments)

    /// A flag with a missing or unknown value is ignored.
    init(arguments: [String]) {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), arguments.indices.contains(i + 1), !arguments[i + 1].hasPrefix("-") else { return nil }
            return arguments[i + 1]
        }
        fixture = value("-fixture")
        startTab = value("-startTab").flatMap(Int.init).flatMap { AppTab.allCases.indices.contains($0) ? AppTab.allCases[$0] : nil }
        resort = value("-resort")?.lowercased()
        section = value("-section").flatMap { ForecastSection(rawValue: $0.lowercased()) }
        gallery = arguments.contains("-gallery")
    }

    @MainActor func apply(to router: AppRouter, catalog: Catalog) {
        if let resort, catalog.byID[resort] != nil { router.resortID = resort }
        if let section { router.section = section }
        if let startTab { router.tab = startTab }
    }
}
#endif
