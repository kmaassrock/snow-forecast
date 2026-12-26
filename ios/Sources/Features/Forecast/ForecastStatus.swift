import SwiftUI

/// The status line's wording (01 §2.14, app.js renderStatus), shared by Summary's line and the strip above the tabs.
struct ForecastStatus: Equatable {
    enum Tone { case calm, old, offline, error }
    let text: String
    let tone: Tone
    static let oldAfter: TimeInterval = 3 * 3600

    /// The full line. Before anything is on screen it says what is being waited for.
    @MainActor static func line(_ m: MountainStore, slow: Bool, now: Date) -> ForecastStatus {
        guard let f = m.forecast else {
            if case .failed = m.phase, !m.isRefreshing { return ForecastStatus(text: "Couldn't load the forecast. Tap refresh to try again.", tone: .error) }
            return ForecastStatus(text: slow ? "Still loading. The weather service (Open-Meteo) is slow right now; this can take up to a minute…" : "Loading forecast models…", tone: .calm)
        }
        if let notice = notice(m, now: now), notice.tone == .error { return notice }
        let lead = notice(m, now: now) ?? ForecastStatus(text: "Updated \(Format.age(f.fetchedAt, now: now))", tone: .calm)
        let waiting = m.rangePending || m.phase == .partial
        var text = lead.text
        if m.isRefreshing, !m.rangePending { text += " · refreshing…" }          // while only the range is missing, that part says so
        text += " · \(f.elevation.rawValue) mountain \(Format.feet(meters: m.resort.elevations[f.elevation]))"
        if !f.hasEnsemble { text += waiting ? " · likely range loading…" : " · range unavailable" }
        if !f.missing.isEmpty { text += " · \(m.phase == .partial ? "still loading" : "without") \(f.missing.map(\.name).joined(separator: ", "))" }
        return ForecastStatus(text: text, tone: lead.tone)
    }

    /// Only when the forecast on screen is old, saved while offline, or couldn't be refreshed.
    @MainActor static func notice(_ m: MountainStore, now: Date) -> ForecastStatus? {
        guard let f = m.forecast else { return nil }
        if m.isOffline { return ForecastStatus(text: "Saved forecast from \(savedWhen(f.fetchedAt, now: now)), you're offline", tone: .offline) }
        if case .failed = m.phase { return ForecastStatus(text: "Showing the forecast from \(Format.age(f.fetchedAt, now: now)); couldn't refresh", tone: .error) }
        return now.timeIntervalSince(f.fetchedAt) > oldAfter ? ForecastStatus(text: "Forecast from \(Format.age(f.fetchedAt, now: now))", tone: .old) : nil
    }

    /// "Sun 4:10 PM", or "Dec 3, 4:10 PM" once it is 6 days back, by the phone's clock.
    static func savedWhen(_ d: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = now.timeIntervalSince(d) < 6 * 86_400 ? "EEE h:mm a" : "MMM d, h:mm a"
        return f.string(from: d)
    }
}

/// The calm strip for old and offline forecasts, in `danger` when a refresh failed (02 §5).
struct ForecastNoticeStrip: View {
    let status: ForecastStatus, isRefreshing: Bool
    let retry: () -> Void

    var body: some View {
        let isError = status.tone == .error
        HStack(spacing: SnowTheme.Space.s) {
            Image(systemName: isError ? "exclamationmark.circle" : status.tone == .offline ? "wifi.slash" : "clock").accessibilityHidden(true)
            Text(status.text).monospacedDigit().fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if isRefreshing { ProgressView().controlSize(.small) } else if status.tone != .old {
                Button("Try again", action: retry).fontWeight(.semibold).tint(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget)
            }
        }
        .font(.footnote)
        .foregroundStyle(isError ? SnowTheme.C.danger : SnowTheme.C.ink2)
        .padding(.horizontal, SnowTheme.Space.m).frame(minHeight: SnowTheme.minTarget)
        .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
    }
}
