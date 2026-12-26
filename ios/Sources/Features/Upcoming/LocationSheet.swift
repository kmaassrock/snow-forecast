import SwiftUI

/// Where drive times start: this iPhone's location, or a town or ZIP code.
struct LocationSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var choices: [Place] = []
    @State private var problem: String?                          // the search's own; DriveStore reports the rest
    @State private var isSearching = false
    @State private var isLocating = false
    @FocusState private var isTyping: Bool

    private var isBusy: Bool { isSearching || env.drive.isWorking }
    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SnowTheme.Space.l) {
                    current
                    myLocation
                    divider
                    search
                    if let message = problem ?? env.drive.error {
                        NoticeRow(symbol: "exclamationmark.triangle.fill", message, tone: .warn)
                    }
                    if !choices.isEmpty { results }
                    SourceNote(text: "Your location, rounded to about 1 km, is sent to map services to work out drive times. It's kept only on this iPhone.")
                }
                .padding(SnowTheme.Space.l)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(SnowTheme.C.canvas)
            .navigationTitle("Your location").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    // MARK: Parts

    @ViewBuilder private var current: some View {
        if let d = env.settings.drive {
            HStack(spacing: SnowTheme.Space.s) {
                Image(systemName: "car.fill").foregroundStyle(SnowTheme.C.ink2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Drive times from").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                    Text((d.label ?? "your location") + (d.accuracy.map { " (\(UpcomingText.accuracy($0)))" } ?? "")).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button("Clear") { env.drive.clear(); choices = []; problem = nil }
                    .font(SnowTheme.F.body.weight(.semibold)).frame(minWidth: SnowTheme.minTarget, minHeight: SnowTheme.minTarget)
                    .disabled(isBusy).accessibilityLabel("Clear location")
            }
            .padding(.horizontal, SnowTheme.Space.m).padding(.vertical, SnowTheme.Space.s)
            .background(SnowTheme.C.surface, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
        }
    }
    private var myLocation: some View {
        Button { locate() } label: {
            HStack(spacing: SnowTheme.Space.s) {
                if isLocating { ProgressView() } else { Image(systemName: "location.fill") }
                Text(isLocating ? "Finding drive times…" : "Use my location")
            }
            .font(SnowTheme.F.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent).foregroundStyle(SnowTheme.C.onAccent).disabled(isBusy)
    }
    private var divider: some View {
        HStack(spacing: SnowTheme.Space.m) {
            Rectangle().fill(SnowTheme.C.hairline).frame(height: 1)
            Text("or").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            Rectangle().fill(SnowTheme.C.hairline).frame(height: 1)
        }
        .accessibilityHidden(true)
    }
    private var search: some View {
        HStack(spacing: SnowTheme.Space.s) {
            TextField("Town or ZIP code", text: $query)
                .font(.body).autocorrectionDisabled().textInputAutocapitalization(.words).submitLabel(.search)
                .focused($isTyping).onSubmit(find)
                .padding(.horizontal, SnowTheme.Space.m).frame(minHeight: SnowTheme.minTarget)
                .background(SnowTheme.C.surface, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous).strokeBorder(SnowTheme.C.hairline, lineWidth: 1).allowsHitTesting(false) }
            Button(action: find) {
                ZStack {
                    Text("Search").opacity(isBusy && !isLocating ? 0 : 1)
                    if isBusy, !isLocating { ProgressView() }
                }
                .font(SnowTheme.F.body.weight(.semibold)).frame(minHeight: 32)
            }
            .buttonStyle(.bordered).disabled(typed.isEmpty || isBusy)
        }
    }
    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Which one?").font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink).padding(.vertical, SnowTheme.Space.s).accessibilityAddTraits(.isHeader)
            ForEach(Array(choices.enumerated()), id: \.offset) { _, place in
                Divider().overlay(SnowTheme.C.hairline)
                Button { Task { await use(place) } } label: {
                    Text(place.label).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink)
                        .frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(isBusy)
            }
        }
        .padding(.horizontal, SnowTheme.Space.m)
        .background(SnowTheme.C.surface, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
    }

    // MARK: Actions

    private func locate() {
        isTyping = false; choices = []; problem = nil; isLocating = true
        Task {
            await env.drive.useCurrentLocation()
            isLocating = false
            closeIfDone()
        }
    }
    private func find() {
        let text = typed
        guard !text.isEmpty, !isBusy else { return }
        isTyping = false; choices = []; problem = nil; isSearching = true
        Task {
            do {
                let found = try await env.services.routing.places(matching: text)
                isSearching = false
                if found.isEmpty { problem = "No match. Try a town name or 5-digit ZIP." } else if found.count == 1 { await use(found[0]) } else { choices = found }
            } catch {
                isSearching = false
                problem = error as? ServiceError == .offline ? "Couldn't search. Check your connection and try again." : "Couldn't search. Try again in a minute."
            }
        }
    }
    private func use(_ place: Place) async {
        problem = nil
        await env.drive.use(place)
        closeIfDone()
    }
    /// A warning, such as a rough location, keeps the sheet open so it can be read.
    private func closeIfDone() { if env.drive.error == nil, env.settings.drive != nil { dismiss() } }
}
