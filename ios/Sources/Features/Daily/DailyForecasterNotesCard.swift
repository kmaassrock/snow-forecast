import SwiftUI

/// The National Weather Service's forecast discussion (nws.js nwsHtml). The caller leaves it out where there is no office.
struct DailyForecasterNotesCard: View {
    let discussion: ForecastDiscussion

    var body: some View {
        let lead = AFDParser.lead(discussion.sections), rest = discussion.sections.filter { $0 != lead }
        Card(title: "Forecaster notes", hint: hint) {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                if let watches = discussion.watches, !watches.isEmpty { watchBox(watches) }
                if let lead {
                    VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                        title(lead).accessibilityAddTraits(.isHeader)
                        DailyNoteBlocks(blocks: lead.blocks)
                    }
                }
                if !rest.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(rest.enumerated()), id: \.offset) { _, section in
                            DailyHairline()
                            fold(section)
                        }
                        DailyHairline()
                    }
                }
                SourceNote(text: "Written by the \(discussion.office) office's forecasters for their whole region, not just this mountain.",
                           link: ("Full discussion at weather.gov", AFDParser.productURL(discussion.cwa)))
            }
        }
    }

    private var hint: String {
        "\(discussion.office) office" + (discussion.issued.map { " · issued \(Format.age($0, now: .now))" } ?? "") + (discussion.isStale ? " · saved copy" : "")
    }

    private func title(_ s: ForecastDiscussion.Section) -> some View {
        (Text(s.title).font(.subheadline.weight(.semibold)).foregroundColor(SnowTheme.C.ink)
            + Text(s.sub.isEmpty ? "" : " · \(s.sub)").font(SnowTheme.F.label).foregroundColor(SnowTheme.C.ink3))
            .multilineTextAlignment(.leading)
    }
    private func fold(_ s: ForecastDiscussion.Section) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                if !s.issued.isEmpty { Text("Issued \(s.issued)").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3) }
                DailyNoteBlocks(blocks: s.blocks)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, SnowTheme.Space.m)
        } label: {
            title(s).frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget, alignment: .leading)
        }
        .tint(SnowTheme.C.ink3)
    }
    private func watchBox(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
            Label("Watches & warnings", systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.bold)).foregroundStyle(SnowTheme.C.nwsWatch)
            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SnowTheme.Space.m)
        .background(SnowTheme.C.nwsWatchFill, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Paragraphs, headings and bullets wrap; tables keep their columns and scroll sideways.
struct DailyNoteBlocks: View {
    let blocks: [ForecastDiscussion.Block]
    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let text): Text(text).fixedSize(horizontal: false, vertical: true)
                case .heading(let text): Text(text).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                case .preformatted(let text):
                    ScrollView(.horizontal) { Text(text).font(.footnote.monospaced()).fixedSize().padding(SnowTheme.Space.s) }
                        .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous))
                case .list(let items):
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
                            Text("•").foregroundStyle(SnowTheme.C.ink3).accessibilityHidden(true)
                            Text(item).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .font(.body).foregroundStyle(SnowTheme.C.ink)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
