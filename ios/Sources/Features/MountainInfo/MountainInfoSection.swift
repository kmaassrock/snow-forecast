import SwiftUI

/// The Mountain tab: how to get there, avalanche danger, stations and trail maps (02 §4.7).
/// The host gives it a scroll view and side margins. A new identity per mountain empties every card at once.
struct MountainInfoSection: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        let resort = env.mountain.resort
        VStack(spacing: SnowTheme.Space.m) {
            MountainInfoGettingThereCard(resort: resort)
            MountainInfoAvalancheCard(resort: resort)
            if !resort.stationChoices.isEmpty { MountainInfoStationsCard(resort: resort) }
            MountainInfoTrailMapCard(resort: resort)
        }
        .id(resort.id)
    }
}

/// Reloads when the app comes back to the front, not only when the card appears.
struct MountainInfoReload: Equatable { let isActive: Bool, attempt: Int }

/// A 44pt row that opens a web page.
struct MountainInfoLinkRow: View {
    let title: String, url: URL
    var body: some View {
        SafariLink(url: url) {
            HStack(spacing: SnowTheme.Space.s) {
                Text(title).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
            }
            .font(SnowTheme.F.body.weight(.medium)).foregroundStyle(SnowTheme.C.accent)
            .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
        }
    }
}

struct MountainInfoHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text.spoken)
    }
}

/// Clock times at the mountain, in the web's words.
enum MountainInfoTime {
    /// "2:10 PM" today, "Sun 2:10 PM" on another day.
    static func clock(_ date: Date, _ zone: TimeZone, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        return text(date, zone, calendar.isDate(date, inSameDayAs: now) ? "h:mm a" : "EEE h:mm a")
    }
    /// "Sun 2:10 PM"
    static func dayAndClock(_ date: Date, _ zone: TimeZone) -> String { text(date, zone, "EEE h:mm a") }
    /// "Sun, Dec 21"
    static func day(_ date: Date, _ zone: TimeZone) -> String { text(date, zone, "EEE, MMM d") }
    private static func text(_ date: Date, _ zone: TimeZone, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = format
        return f.string(from: date)
    }
}
