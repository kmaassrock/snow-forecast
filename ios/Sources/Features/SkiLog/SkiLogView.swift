import SwiftUI

/// My ski days (app.js skiLogHTML): a season's numbers, every day newest first, and moving the log between devices.
struct SkiLogView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var picked: Int?                              // start year; nil is this season
    @State private var deleting: DayKey?
    @State private var export: SkiLogDocument?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var problem: String?

    private var thisSeason: Int { HistoryAnalyzer.skiSeason(of: String(WebMath.nowLocalHour(env.mountain.resort.tz, now: .now).prefix(10))) }
    private var seasons: [(year: Int, days: [SkiDayEntry])] {
        Dictionary(grouping: env.skiLog.entries) { HistoryAnalyzer.skiSeason(of: $0.date) }.map { (year: $0.key, days: $0.value) }.sorted { $0.year > $1.year }
    }

    var body: some View {
        let seasons = seasons, shown = picked ?? thisSeason
        VStack(spacing: 0) {                                     // the importer and exporter need a view each
            List {
                Section { summary(shown, seasons.first { $0.year == shown }?.days ?? [], years: seasons.map(\.year)) }
                if seasons.isEmpty {
                    Section {
                        Text("No days yet. On a mountain's Summary, tap “I skied today”.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                    }
                    .listRowBackground(SnowTheme.C.surface)
                }
                ForEach(seasons, id: \.year) { season in
                    Section("\(HistoryAnalyzer.seasonName(season.year)) season") { ForEach(season.days) { row($0) } }.listRowBackground(SnowTheme.C.surface)
                }
                Section {
                    Button("Export", systemImage: "square.and.arrow.up") { startExport() }.disabled(env.skiLog.entries.isEmpty)
                    Button("Import", systemImage: "square.and.arrow.down") { isImporting = true }
                } footer: {
                    Text("Saved on this iPhone only. Export, then Import on another device to move it.")
                }
                .listRowBackground(SnowTheme.C.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .fileExporter(isPresented: $isExporting, document: export, contentType: .json, defaultFilename: SkiLogDocument.filename(now: .now)) { result in
                if case .failure = result { problem = "Couldn't save the file. Try again." }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { load($0) }
        .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK", role: .cancel) {} }
    }

    // MARK: Season

    private func summary(_ year: Int, _ days: [SkiDayEntry], years: [Int]) -> some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            if let file = env.skiLog.damagedFile {
                VStack(alignment: .leading, spacing: 0) {
                    NoticeRow(symbol: "exclamationmark.triangle.fill", "Some of your saved ski days couldn't be read. The original file is kept on this iPhone. If you have an export, import it to get those days back.", tone: .warn)
                    ShareLink("Save a copy of the original file", item: file).font(SnowTheme.F.body.weight(.semibold)).buttonStyle(.borderless).frame(minHeight: SnowTheme.minTarget)
                }
            }
            header(year, years: years)
            StatGrid {
                StatTile(value: "\(days.count)", label: "Days skied")
                StatTile(value: "\(days.filter { ($0.newSnow ?? 0) >= SnowMath.powderDayInches }.count)", label: "Powder days (6\"+)")
                StatTile(value: "\(Set(days.map(\.resortId)).count)", label: "Resorts")
                StatTile(value: Format.inches(SnowMath.sum(days) { $0.newSnow ?? 0 }), label: "New snow skied")
            }
        }
        .padding(SnowTheme.Space.l)
        .cardSurface()
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }

    /// A menu once there is another season to look at.
    @ViewBuilder private func header(_ year: Int, years: [Int]) -> some View {
        let title = Text("\(HistoryAnalyzer.seasonName(year)) season (Aug 1–Jul 31)").font(SnowTheme.F.cardTitle)
        let choices = Set(years + [thisSeason]).sorted(by: >)
        if choices.count > 1 {
            Menu {
                Picker("Season", selection: Binding { year } set: { picked = $0 == thisSeason ? nil : $0 }) {
                    ForEach(choices, id: \.self) { Text(HistoryAnalyzer.seasonName($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 4) { title.multilineTextAlignment(.leading); Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
                    .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).foregroundStyle(SnowTheme.C.ink)
        } else { title.foregroundStyle(SnowTheme.C.ink).accessibilityAddTraits(.isHeader) }
    }

    // MARK: Days

    private func name(_ id: String) -> String { env.catalog.byID[id]?.name ?? id }     // a log from a newer version keeps its ids
    private func row(_ e: SkiDayEntry) -> some View {
        let p = e.date.split(separator: "-").compactMap { Int($0) }, date = "\(Format.weekday(e.date)) \(p[1])/\(p[2])", snow = e.newSnow.map { Format.inches($0) + " new" }
        return FlowLayout(spacing: 4) {
            Text([date, name(e.resortId), snow].compactMap { $0 }.joined(separator: " · ")).font(SnowTheme.F.body).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
            if let quality = e.quality { Flakes(count: quality).padding(.top, 2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([Format.fullDay(e.date), name(e.resortId), snow] + [e.quality.map { ["Okay", "Good", "Excellent"][min(3, max(1, $0)) - 1] + " powder" }]).compactMap { $0?.spoken }.joined(separator: ". "))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash") { deleting = e.date }.tint(SnowTheme.C.danger)       // not .destructive: that hides the row before you confirm
        }
        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { deleting = e.date } }
        .confirmationDialog("Delete your ski day on \(Format.shortDate(e.date))?", isPresented: Binding { deleting == e.date } set: { if !$0 { deleting = nil } }, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { withAnimation { env.skiLog.remove(e.date) } }
        }
    }

    // MARK: Files

    private func startExport() {
        do { export = SkiLogDocument(data: try env.skiLog.export()); isExporting = true } catch { problem = "Couldn't make the file. Try again." }
    }
    private func load(_ result: Result<URL, Error>) {
        do {
            let url = try result.get(), scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let n = try env.skiLog.merge(Data(contentsOf: url), known: Set(env.catalog.byID.keys))
            env.router.toast = "Imported \(n.imported) day\(n.imported == 1 ? "" : "s") (\(n.new) new)."
        } catch { problem = "Couldn't read that file. Pick a file made with Export." }
    }
}
