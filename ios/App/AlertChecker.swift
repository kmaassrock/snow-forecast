import BackgroundTasks
import Foundation
import UserNotifications

/// One powder alert: tell me when `resortID` is forecast `inches` or more in a day.
struct AlertRule: Codable, Hashable, Identifiable {
    var resortID: String
    var resortName: String
    var inches: Int
    var id: String { "\(resortID)-\(inches)" }

    static let sizes = [4, 8, 12]
}

/// Powder alerts that run on the phone: when iOS wakes the app (a few times a day, more
/// often for apps you open a lot), it reads the forecast and posts an alert the first time
/// a ski day in the next 3 reaches a size you picked. No server and no account involved.
enum AlertChecker {
    static let taskID = (Bundle.main.bundleIdentifier ?? "app") + ".refresh"
    private static let rulesKey = "alertRules"
    private static let sentKey = "alertsSent"

    static var rules: [AlertRule] {
        get {
            guard let data = AppConfig.shared.data(forKey: rulesKey) else { return [] }
            return (try? JSONDecoder().decode([AlertRule].self, from: data)) ?? []
        }
        set { AppConfig.shared.set(try? JSONEncoder().encode(newValue), forKey: rulesKey) }
    }

    /// Asks iOS to wake the app again in about 3 hours, when the site's data next updates.
    static func schedule() {
        guard !rules.isEmpty else { return }
        let req = BGAppRefreshTaskRequest(identifier: taskID)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3600)
        try? BGTaskScheduler.shared.submit(req)
    }

    /// Checks every rule and posts any new alerts. Returns how many it posted.
    @discardableResult
    static func run() async -> Int {
        let rules = self.rules
        guard !rules.isEmpty, let up = await DataStore.upcoming() else { return 0 }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return 0 }

        // A forecast saved on the phone more than 12 hours ago is too old to alert on
        // (the site itself refreshes every 3 hours).
        if let made = ISO8601DateFormatter.withFractions.date(from: up.generated) ?? ISO8601DateFormatter().date(from: up.generated),
           Date().timeIntervalSince(made) > 12 * 3600 { return 0 }
        let zones = Dictionary(DataStore.bundledResorts.map { ($0.id, $0.tz) }, uniquingKeysWith: { a, _ in a })

        var sent = Set(AppConfig.shared.stringArray(forKey: sentKey) ?? [])
        var posted = 0
        for rule in rules {
            guard let f = up.resorts[rule.resortID], f.stale != true, let saved = f.todayStr else { continue }
            // Today at the mountain by the phone's clock, in case the saved copy is from yesterday.
            let zone = zones[rule.resortID].flatMap(TimeZone.init(identifier:)) ?? .current
            let today = max(saved, Format.dayString(Date(), in: zone))
            let tomorrow = Format.nextDay(today)
            // Each ski day in the next 3 that reaches the size gets one alert, so a day already
            // alerted on doesn't hide a bigger storm behind it.
            let days = (f.days ?? []).filter { $0.date > today }.prefix(3).filter { $0.snow >= Double(rule.inches) }
            for day in days {
                let key = "\(rule.resortID)|\(day.date)|\(rule.inches)"
                if sent.contains(key) { continue }
                let content = UNMutableNotificationContent()
                content.title = "Powder at \(rule.resortName)"
                let when = day.date == tomorrow ? "tomorrow" : Format.weekday(day.date)
                content.body = "\(Format.inches(day.snow)) forecast \(when). Tap for the full forecast."
                content.sound = .default
                content.userInfo = ["resort": rule.resortID]
                let req = UNNotificationRequest(identifier: key, content: content, trigger: nil)
                if (try? await UNUserNotificationCenter.current().add(req)) != nil {
                    sent.insert(key)
                    posted += 1
                }
            }
        }
        // Forget alerts for days that have passed.
        let oldest = up.resorts.values.compactMap(\.todayStr).min() ?? ""
        sent = sent.filter { $0.split(separator: "|").dropFirst().first.map { String($0) >= oldest } ?? false }
        AppConfig.shared.set(Array(sent), forKey: sentKey)
        return posted
    }
}

extension ISO8601DateFormatter {
    /// Reads times like 2026-12-13T23:57:14.736Z, as the site writes them.
    static var withFractions: ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }
}
