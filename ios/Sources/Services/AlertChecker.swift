import BackgroundTasks
import Foundation
import UserNotifications

/// Posts one notification. Tests use their own; the real one needs an app around it.
protocol AlertPoster: Sendable {
    func isAllowed() async -> Bool
    func post(_ due: AlertChecker.Due) async throws
}

enum AlertChecker {                                              // reads the alertRules key directly: it runs without any UI
    enum Outcome: Equatable, Sendable { case posted(Int), nothingNew, alreadyTold, notificationsOff, noForecast }
    struct Due: Hashable, Sendable { let key: String, resortID: String, title: String, body: String }

    private static let path = "data/upcoming.json", oldest: TimeInterval = 12 * 3600

    /// Pure, so it is unit tested. Skips `stale` entries; a feed over 12 h old is .noForecast. Never uses bundled data. `sent` keys: "vail|2026-12-26|6" or "vail|2026-12-26|6|9am" (old app's format).
    /// `checked` counts the rules with a usable mountain; none, as with an old feed, means there is no forecast to go by.
    static func due(rules: [AlertRule], feed: UpcomingFeed, zones: [String: TimeZone], sent: Set<String>, now: Date) -> (post: [Due], told: Int, checked: Int) {
        guard let made = ISOTime.date(feed.generated), now.timeIntervalSince(made) <= oldest else { return ([], 0, 0) }
        var post: [Due] = [], told = 0, checked = 0
        for rule in rules {
            guard let entry = feed.resorts[rule.resortID], entry.stale != true, let built = entry.todayStr else { continue }
            checked += 1
            // The clock wins over a feed made before the mountain's midnight.
            let today = max(built, String(WebMath.nowLocalHour((zones[rule.resortID] ?? .current).identifier, now: now).prefix(10))), tomorrow = WebMath.addDays(today, 1)
            for day in (entry.days ?? []).filter({ $0.date > today }).prefix(3) {
                guard let inches = rule.byFirstChair ? day.n : day.snow, inches >= Double(rule.inches) else { continue }      // no `n`: skipped, not guessed
                // The amount and mode are part of the key, so changing a rule arms it again.
                let key = "\(rule.resortID)|\(day.date)|\(rule.inches)" + (rule.byFirstChair ? "|9am" : "")
                if sent.contains(key) { told += 1; continue }
                let when = day.date == tomorrow ? "tomorrow" : Format.weekday(day.date)
                post.append(Due(key: key, resortID: rule.resortID, title: "Powder at \(rule.resortName)", body: rule.byFirstChair
                    ? "\(Format.inches(day.n)) by first chair \(when) (\(Format.inches(day.snow)) for the day). Tap for the full forecast."
                    : "\(Format.inches(day.snow)) forecast \(when). Tap for the full forecast."))
            }
        }
        return (post, told, checked)
    }

    /// Without the keys for days before the earliest today in the feed.
    static func pruned(_ sent: Set<String>, feed: UpcomingFeed) -> Set<String> {
        let first = feed.resorts.values.compactMap(\.todayStr).min() ?? ""
        return sent.filter { key in key.split(separator: "|").dropFirst().first.map { String($0) >= first } ?? false }
    }

    static func run(now: Date = .now) async -> Outcome {
        await run(now: now, defaults: DataStore.group, zones: Dictionary(uniqueKeysWithValues: BundledDataLoader.resorts.map { ($0.id, $0.timeZone) }), poster: SystemPoster()) { await latestFeed(now) }
    }
    /// Order of checks: no rules, no feed, notifications off, feed too old. A key is kept only once its alert was posted.
    static func run(now: Date, defaults: UserDefaults, zones: [String: TimeZone], poster: any AlertPoster, feed: () async -> UpcomingFeed?) async -> Outcome {
        let rules = rules(defaults)
        guard !rules.isEmpty else { return .nothingNew }
        guard let feed = await feed() else { return .noForecast }
        guard await poster.isAllowed() else { return .notificationsOff }
        var sent = Set(defaults.stringArray(forKey: "alertsSent") ?? []), posted = 0
        let found = due(rules: rules, feed: feed, zones: zones, sent: sent, now: now)
        for alert in found.post where (try? await poster.post(alert)) != nil {
            sent.insert(alert.key); posted += 1
            defaults.set(sent.sorted(), forKey: "alertsSent")    // at once: iOS may stop a background check between two alerts
        }
        defaults.set(pruned(sent, feed: feed).sorted(), forKey: "alertsSent")
        if posted > 0 { return .posted(posted) }
        return found.checked == 0 ? .noForecast : found.told > 0 ? .alreadyTold : .nothingNew
    }

    /// Books the next check, 3 hours ahead at the earliest. iOS picks the real time. Call on going to the background, first thing in each run, and when rules change.
    static func schedule() {
        let id = AppConfig.refreshTaskID
        guard !rules(DataStore.group).isEmpty else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func rules(_ defaults: UserDefaults) -> [AlertRule] {
        defaults.data(forKey: "alertRules").flatMap { try? JSONDecoder().decode([AlertRule].self, from: $0) } ?? []
    }

    /// The site's file, or the last copy downloaded. There is no bundled copy, and `due` turns down anything over 12 h old.
    private static func latestFeed(_ now: Date) async -> UpcomingFeed? {
        let saved = DataStore.saved(path)
        if let saved, (0..<600).contains(now.timeIntervalSince(saved.checkedAt)), let feed = decode(saved) { return feed }
        if let new = try? await DataStore.revalidate(path), let feed = decode(new) { DataStore.save(new, path); return feed }
        return saved.flatMap(decode)
    }
    private static func decode(_ e: DataStore.Envelope) -> UpcomingFeed? { try? LenientJSON.decode(UpcomingFeed.self, from: e.body) }

    private struct SystemPoster: AlertPoster {
        func isAllowed() async -> Bool { [.authorized, .provisional].contains(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus) }
        func post(_ due: Due) async throws {
            let content = UNMutableNotificationContent()
            content.title = due.title; content.body = due.body; content.sound = .default; content.userInfo = ["resort": due.resortID]
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: due.key, content: content, trigger: nil))
        }
    }
}
