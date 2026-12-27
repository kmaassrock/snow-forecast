import Foundation

extension Services {
    /// The only place concrete clients are named. FixtureServices.swift has the offline twin for Debug builds.
    static func live() -> Services {
        let http = URLSessionHTTPClient(), feeds = HostedFeedsClient()
        return Services(forecasts: LiveForecastRepository(http: http, feeds: feeds), feeds: feeds, stations: LiveStationRepository(http: http, feeds: feeds),
                        weather: NWSClient(http: http), avalanche: AvalancheClient(http: http), radar: RainViewerClient(http: http), routing: OSRMClient(http: http))
    }
}
