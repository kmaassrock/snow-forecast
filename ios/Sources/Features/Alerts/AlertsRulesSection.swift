import SwiftUI
import UserNotifications

/// "Alert me when a day gets": one rule per mountain.
struct AlertsRulesSection: View {
    @Environment(AppEnvironment.self) private var env
    @Binding var permission: UNAuthorizationStatus?
    @State private var isAdding = false
    @State private var added = 0

    var body: some View {
        let rules = env.settings.alertRules
        Section {
            if rules.isEmpty {
                Text("No alerts yet. Add a mountain to hear when a powder day is coming.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
            }
            ForEach(rules) { rule in
                AlertsRuleRow(rule: binding(rule)) { remove(rule) }
            }
            .onDelete { env.settings.alertRules.remove(atOffsets: $0) }
            Button { isAdding = true } label: { Label("Add a mountain", systemImage: "plus") }
        } header: { AlertsHeader("Alert me when a day gets") } footer: {
            Text("Pick any amount from 1\" to 36\" for each mountain. By first chair counts only the snow that falls by 9 am; otherwise the whole day counts. Your phone checks the forecast a few times a day and alerts you once per powder day, up to 3 days ahead. Swipe left to remove one.")
                .accessibilityLabel("Pick any amount from 1 to 36 inches for each mountain. By first chair counts only the snow that falls by 9 am; otherwise the whole day counts. Your phone checks the forecast a few times a day and alerts you once per powder day, up to 3 days ahead.")
        }
        .sensoryFeedback(.success, trigger: added)
        .sheet(isPresented: $isAdding) {
            MountainPickerSheet(title: "Add a mountain", exclude: Set(rules.map(\.resortID))) { add($0) }
                .presentationDetents([.large])
                .tint(SnowTheme.C.accent).preferredColorScheme(env.settings.appearance.colorScheme)
        }
    }

    /// Looked up by mountain, not by position: a row on its way out can still read its rule.
    private func binding(_ rule: AlertRule) -> Binding<AlertRule> {
        let settings = env.settings
        return Binding { settings.alertRules.first { $0.id == rule.id } ?? rule } set: { new in
            if let i = settings.alertRules.firstIndex(where: { $0.id == rule.id }) { settings.alertRules[i] = new }
        }
    }
    private func add(_ r: Resort) {
        isAdding = false
        guard !env.settings.alertRules.contains(where: { $0.resortID == r.id }) else { return }
        env.settings.alertRules.append(AlertRule(resortID: r.id, resortName: r.name, inches: AlertsAmount.standard, byFirstChair: false))
        added += 1
        Task { permission = await AlertsPermission.askIfNeeded() }
    }
    private func remove(_ rule: AlertRule) {
        withAnimation { env.settings.alertRules.removeAll { $0.id == rule.id } }
    }
}

private enum AlertsAmount { static let standard = 6, all = 1...36 }

private struct AlertsRuleRow: View {
    @Binding var rule: AlertRule
    let remove: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let name = rule.resortName
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
        VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
            layout {
                Text(name).font(.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAction(named: "Remove alert", remove)
                Picker("Amount", selection: $rule.inches) {
                    ForEach(AlertsAmount.all, id: \.self) { n in
                        Text(verbatim: "\(n)\"+").tag(n).accessibilityLabel(Self.spoken(n))
                    }
                }
                .pickerStyle(.menu).labelsHidden().monospacedDigit()
                .accessibilityLabel("Amount for \(name)").accessibilityValue(Self.spoken(rule.inches))
                .accessibilityAction(named: "Remove alert", remove)
            }
            Toggle("By first chair (9 am)", isOn: $rule.byFirstChair)
                .font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                .accessibilityLabel("By first chair, 9 am, for \(name)")
                .accessibilityAction(named: "Remove alert", remove)
        }
        .padding(.vertical, 2)
    }
    private static func spoken(_ n: Int) -> String { Format.spokenInches(Double(n)) + " or more" }
}

/// "Check now", with one of five results.
struct AlertsCheckSection: View {
    @Binding var permission: UNAuthorizationStatus?
    @State private var isChecking = false
    @State private var result: String?
    @State private var checkedAt: Date?

    var body: some View {
        Section {
            Button { Task { await check() } } label: {
                HStack {
                    Text(isChecking ? "Checking…" : "Check now").frame(maxWidth: .infinity, alignment: .leading)
                    if isChecking { ProgressView() }
                }
            }
            .disabled(isChecking)
            if let result {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink)
                    if let checkedAt { Text("Last checked \(Self.clock(checkedAt))").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3) }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func check() async {
        isChecking = true
        permission = await AlertsPermission.askIfNeeded()        // rules kept from the old app may never have led to the question
        let outcome = await AlertChecker.run()
        let text = Self.text(outcome)
        result = text
        if outcome != .noForecast { checkedAt = .now }
        isChecking = false
        AccessibilityNotification.Announcement(text).post()
    }

    /// 01 §4.5
    static func text(_ outcome: AlertChecker.Outcome) -> String {
        switch outcome {
        case .posted(let n): "Sent \(n) alert\(n == 1 ? "" : "s")."
        case .nothingNew: "No powder days in the next 3 days."
        case .alreadyTold: "Nothing new. You've already had an alert for the powder days coming up."
        case .notificationsOff: "Couldn't alert you: notifications are off for this app."
        case .noForecast: "Couldn't check: no up-to-date forecast. Check your connection and try again later."
        }
    }
    private static func clock(_ at: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a"
        return f.string(from: at)
    }
}
