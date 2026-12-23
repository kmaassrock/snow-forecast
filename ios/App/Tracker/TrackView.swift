import CoreLocation
import SwiftUI

/// Start and stop a recording, and send saved ones. Runs, lifts and speeds come later.
struct TrackView: View {
    @ObservedObject private var recorder = TrackRecorder.shared
    @State private var confirmStop = false
    @State private var toDelete: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if recorder.recording { live } else { startButton }
                    if let problem = recorder.problem {
                        Text(problem).font(.footnote).foregroundStyle(.red)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                } footer: {
                    Text(recorder.recording
                         ? "You can lock your phone and put it away. Don't swipe the app closed: that ends the readings until you open it again."
                         : "Records where you go and how high you are until you press Stop. Recordings stay on this phone unless you share one. This is not a safety or rescue tool.")
                }
                Section("Recordings") {
                    if recorder.saved.isEmpty {
                        Text("None yet.").foregroundStyle(.secondary)
                    }
                    ForEach(recorder.saved, id: \.self) { url in
                        SavedTrackRow(url: url)
                            .swipeActions { Button("Delete") { toDelete = url }.tint(.red) }
                    }
                }
            }
            .navigationTitle("Track")
            .confirmationDialog("Stop recording?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop and save") { recorder.stop() }
            }
            .confirmationDialog("Delete this recording? It can't be brought back.",
                                isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                                titleVisibility: .visible, presenting: toDelete) { url in
                Button("Delete", role: .destructive) { recorder.delete(url) }
            }
        }
    }

    private var startButton: some View {
        Button { recorder.start() } label: {
            Label("Start recording", systemImage: "record.circle")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent)
    }

    @ViewBuilder private var live: some View {
        LabeledContent("Recording") {
            if let start = recorder.startedAt { Text(start, style: .timer).monospacedDigit() }
        }
        TimelineView(.periodic(from: .now, by: 1)) { now in
            LabeledContent("GPS", value: gps(at: now.date))
        }
        Button { confirmStop = true } label: {
            Label("Stop", systemImage: "stop.circle")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent).tint(.red)
    }

    private func gps(at now: Date) -> String {
        guard let fix = recorder.lastFix else { return "Looking for a signal…" }
        let age = Int(now.timeIntervalSince(fix.timestamp))
        if age > Int(TrackSummary.gapSeconds) { return "No reading for \(age) s" }
        return "Good to \(Int((fix.horizontalAccuracy * 3.281).rounded())) ft"
    }
}

/// One saved recording: how it went, and a menu to send it.
private struct SavedTrackRow: View {
    let url: URL
    @State private var summary: TrackSummary?
    @State private var gpx: URL?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(TrackRecorder.date(from: url.lastPathComponent)?
                    .formatted(date: .abbreviated, time: .shortened) ?? url.lastPathComponent)
                Text(summary.map(describe) ?? "Reading…").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ShareLink("Full recording", item: url)
                if let gpx { ShareLink("GPX, for other apps", item: gpx) }
            } label: {
                Image(systemName: "square.and.arrow.up").accessibilityLabel("Share")
            }
        }
        .task { await load() }
    }

    private func load() async {
        let url = url
        // A full day is tens of thousands of lines, so read it away from the screen's thread.
        let (s, g) = await Task.detached { () -> (TrackSummary, URL?) in
            let events = (try? TrackFile.read(url)) ?? []
            let out = FileManager.default.temporaryDirectory
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".gpx")
            let ok = (try? Data(TrackFile.gpx(events).utf8).write(to: out, options: .atomic)) != nil
            return (TrackSummary(events), ok ? out : nil)
        }.value
        summary = s
        gpx = g
    }

    private func describe(_ s: TrackSummary) -> String {
        let length = Duration.seconds(s.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
        let gap = Duration.seconds(s.longestGap).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
        var parts = [length, "\(s.points.formatted()) readings"]
        parts.append(s.gaps == 0 ? "no gaps" : "\(s.gaps) gap\(s.gaps == 1 ? "" : "s"), longest \(gap)")
        if !s.hasPressure { parts.append("no pressure readings") }
        if let used = s.batteryUsed { parts.append("\(Int((used * 100).rounded()))% battery") }
        return parts.joined(separator: " · ")
    }
}
