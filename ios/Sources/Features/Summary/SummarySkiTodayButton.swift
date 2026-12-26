import SwiftUI

/// Logs today at this mountain (app.js renderSkiToday, logToday, undoToday).
struct SummarySkiTodayButton: View {
    let c: MountainContext
    @Environment(AppEnvironment.self) private var env
    @State private var asksToReplace = false
    @State private var logged = 0

    var body: some View {
        let r = c.resort, day = today, had = env.skiLog.entry(on: day)
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            if had?.resortId == r.id {
                HStack(spacing: SnowTheme.Space.s) {
                    Label("Skied \(r.name) today", systemImage: "checkmark").fontWeight(.semibold).foregroundStyle(SnowTheme.C.good)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Undo") { SummarySkiLog.undo(day, r.id, env.skiLog) }
                        .fontWeight(.semibold).tint(SnowTheme.C.accent).frame(minWidth: SnowTheme.minTarget, minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                        .accessibilityLabel("Undo, remove today from My ski days")
                }
                .font(SnowTheme.F.body)
            } else {
                Button { if had == nil { log() } else { asksToReplace = true } } label: {
                    Label("I skied today", systemImage: "figure.skiing.downhill").font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.accent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay { RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous).strokeBorder(SnowTheme.C.accent.opacity(0.5), lineWidth: 1) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let had { Text("Today is logged at \(name(had.resortId))").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink3) }
            }
        }
        .sensoryFeedback(.success, trigger: logged)
        .confirmationDialog(had.map { "Today is logged at \(name($0.resortId)). Change it to \(r.name)?" } ?? "", isPresented: $asksToReplace, titleVisibility: .visible) {
            Button("Change to \(r.name)") { log() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var today: DayKey { String(WebMath.nowLocalHour(c.resort.tz, now: .now).prefix(10)) }
    private func name(_ id: String) -> String { env.catalog.byID[id]?.name ?? id }

    /// New snow is the resort's last 24 hours, else today's forecast by 9 am.
    private func log() {
        let r = c.resort, date = today, day = c.forecast.days.first { $0.date == date }, store = env.skiLog, router = env.router
        let snow = (env.extras.report?.new24 ?? day?.overnight).map { WebMath.round($0 * 10) / 10 }
        SummarySkiLog.save(SkiDayEntry(date: date, resortId: r.id, newSnow: snow, quality: day.flatMap(ScoringEngine.powderQuality)?.flakes), store)
        logged += 1
        router.showToast(snow.map { "Logged \(Format.inches($0)) at \(r.name)" } ?? "Logged today at \(r.name)", actions: [
            ToastAction(title: "Undo") { SummarySkiLog.undo(date, r.id, store) },
            ToastAction(title: "View") { router.paths[.favorites] = []; router.favoritesShowSkiLog = true; router.tab = .favorites },
        ])
    }
}

/// Remembers the entry today's log replaced, for as long as the app runs, so Undo works after the section is closed and opened again.
@MainActor enum SummarySkiLog {
    private static var replaced: SkiDayEntry?

    static func save(_ entry: SkiDayEntry, _ store: SkiLogStore) {
        let had = store.entry(on: entry.date)
        replaced = had.flatMap { $0.resortId == entry.resortId ? nil : $0 }
        store.save(entry)
    }
    /// Puts back what was there. Leaves an entry that has since changed to another mountain alone.
    static func undo(_ day: DayKey, _ resortID: String, _ store: SkiLogStore) {
        guard store.entry(on: day)?.resortId == resortID else { return }
        if let old = replaced, old.date == day { store.save(old) } else { store.remove(day) }
        replaced = nil
    }
}
