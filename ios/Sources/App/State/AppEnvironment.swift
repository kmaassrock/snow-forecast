import Foundation
import Observation

/// Built once by SnowForecastApp and injected with .environment(env). -fixture <name> swaps Services.live() for Services.fixture(name).
@MainActor @Observable final class AppEnvironment {
    let catalog: Catalog
    let settings: LocalSettingsStore
    let skiLog: SkiLogStore
    let router: AppRouter
    let mountain: MountainStore
    let extras: MountainExtrasStore
    let overview: OverviewStore
    let drive: DriveStore
    @ObservationIgnored let services: Services
    init(catalog: Catalog, settings: LocalSettingsStore, skiLog: SkiLogStore, router: AppRouter, mountain: MountainStore, extras: MountainExtrasStore,
         overview: OverviewStore, drive: DriveStore, services: Services) {
        self.catalog = catalog; self.settings = settings; self.skiLog = skiLog; self.router = router; self.mountain = mountain
        self.extras = extras; self.overview = overview; self.drive = drive; self.services = services
    }
}

extension AppEnvironment {
    /// One per process, made on first use, so an alert tap that starts the app has a router to land on before any view exists.
    static let shared = make()

    /// Points the mountain store at the router's mountain. Does nothing when it is already there.
    func showRoutedMountain() {
        guard let r = catalog.byID[router.resortID], r.id != mountain.resort.id else { return }
        mountain.show(r)
        settings.noteRecent(r.id)
        settings.lastResortID = r.id
    }

    private static func make() -> AppEnvironment {
        let catalog = BundledDataLoader.catalog, settings = LocalSettingsStore(known: Set(catalog.byID.keys)), router = AppRouter()
        router.resortID = settings.lastResortID
        router.section = settings.section
        #if DEBUG
        let services = DebugLaunch.current.fixture.map(Services.fixture) ?? .live()
        DebugLaunch.current.apply(to: router, catalog: catalog)
        #else
        let services = Services.live()
        #endif
        guard let resort = catalog.byID[router.resortID] ?? catalog.resorts.first else { fatalError("catalog.json is missing from the app") }
        router.resortID = resort.id
        return AppEnvironment(
            catalog: catalog, settings: settings, skiLog: SkiLogStore(), router: router,
            mountain: MountainStore(resort: resort, elevation: resort.id == settings.lastResortID ? settings.elevation : .mid, forecasts: services.forecasts),
            extras: MountainExtrasStore(feeds: services.feeds, settings: settings, stations: services.stations, weather: services.weather),
            overview: OverviewStore(feeds: services.feeds, catalog: catalog, settings: settings),
            drive: DriveStore(routing: services.routing, location: LocationService(), catalog: catalog, settings: settings),
            services: services)
    }
}
