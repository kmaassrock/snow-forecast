import BackgroundTasks
import Foundation
import UserNotifications

/// One powder alert: tell me when `resortID` is forecast `inches` or more in a day, or by
/// first chair (snow from 4 pm the day before to 9 am) when `byFirstChair` is on.
struct AlertRule: Codable, Hashable, Identifiable {
    var resortID: String
    var resortName: String
    var inches: Int
    var byFirstChair: Bool = false
    /// One rule per mountain (the picker hides mountains already added), so the row keeps
    /// its identity while the amount changes.
    var id: String { resortID }

    /// Amounts people can pick: any whole number of inches from 1 to 36.
    static let amounts = Array(1...36)
    static let defaultInches = 6

    private enum CodingKeys: String, CodingKey { case resortID, resortName, inches, byFirstChair }

    init(resortID: String, resortName: String, inches: Int = AlertRule.defaultInches, byFirstChair: Bool = false) {
        self.resortID = resortID
        self.resortName = resortName
        self.inches = inches
        self.byFirstChair = byFirstChair
    }

    /// Rules saved by earlier versions have only resortID, resortName and inches (4, 8 or 12).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resortID = try c.decode(String.self, forKey: .resortID)
        resortName = try c.decode(String.self, forKey: .resortName)
        let saved = try c.decodeIfPresent(Int.self, forKey: .inches) ?? AlertRule.defaultInches
        inches = min(max(saved, AlertRule.amounts.first!), AlertRule.amounts.last!)
        byFirstChair = try c.decodeIfPresent(Bool.self, forKey: .byFirstChair) ?? false
    }
}

/// Powder alerts that run on the phone: when iOS wakes the app (a few times a day, more
/// often for apps you open a lot), it reads the forecast and posts an alert the first time
/// a ski day in the next 3 reaches the amount you picked. No server and no account involved.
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
            // Each ski day in the next 3 that reaches the amount gets one alert, so a day already
            // alerted on doesn't hide a bigger storm behind it. By first chair compares the snow
            // by 9 am (n); a day without it in the data is skipped rather than guessed.
            let amount = { (day: ForecastDay) -> Double? in rule.byFirstChair ? day.n : Optional(day.snow) }
            let days = (f.days ?? []).filter { $0.date > today }.prefix(3).filter { (amount($0) ?? 0) >= Double(rule.inches) }
            for day in days {
                // The amount (and the first-chair mode) is part of the key, so changing a rule
                // re-arms it. Whole-day rules keep the key earlier versions used.
                let key = "\(rule.resortID)|\(day.date)|\(rule.inches)" + (rule.byFirstChair ? "|9am" : "")
                if sent.contains(key) { continue }
                let content = UNMutableNotificationContent()
                content.title = "Powder at \(rule.resortName)"
                let when = day.date == tomorrow ? "tomorrow" : Format.weekday(day.date)
                content.body = rule.byFirstChair
                    ? "\(Format.inches(day.n)) by first chair \(when) (\(Format.inches(day.snow)) for the day). Tap for the full forecast."
                    : "\(Format.inches(day.snow)) forecast \(when). Tap for the full forecast."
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
