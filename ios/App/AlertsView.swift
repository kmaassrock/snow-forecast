import SwiftUI
import UserNotifications

/// Pick mountains and an amount; the phone alerts you when a powder day shows up.
struct AlertsView: View {
    @State private var rules = AlertChecker.rules
    @State private var adding = false
    @State private var permission: UNAuthorizationStatus = .notDetermined
    @State private var checking = false
    @State private var lastCheck: String?

    var body: some View {
        NavigationStack {
            List {
                if permission == .denied {
                    Section {
                        Text("Notifications are off for this app. Turn them on in Settings to get powder alerts.")
                            .font(.footnote)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }
                Section {
                    if rules.isEmpty {
                        Text("No alerts yet. Add a mountain to hear when a powder day is coming.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach($rules) { $rule in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(rule.resortName)
                                Spacer()
                                Picker("Amount", selection: $rule.inches) {
                                    ForEach(AlertRule.amounts, id: \.self) { Text("\($0)\"+").tag($0) }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                            }
                            Toggle("By first chair (9 am)", isOn: $rule.byFirstChair)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { rules.remove(atOffsets: $0) }
                    Button { adding = true } label: { Label("Add a mountain", systemImage: "plus") }
                } header: {
                    Text("Alert me when a day gets")
                } footer: {
                    Text("Pick any amount from 1\" to 36\" for each mountain. By first chair counts only the snow that falls by 9 am; otherwise the whole day counts. Your phone checks the forecast a few times a day and alerts you once per powder day, up to 3 days ahead. Swipe left to remove one.")
                }
                if !rules.isEmpty {
                    Section {
                        Button(checking ? "Checking…" : "Check now") { Task { await checkNow() } }
                            .disabled(checking)
                        if let lastCheck { Text(lastCheck).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                Section {
                    Link("Privacy policy", destination: AppConfig.siteURL.appendingPathComponent("privacy.html"))
                }
            }
            .navigationTitle("Alerts")
            .sheet(isPresented: $adding) {
                ResortPicker(taken: Set(rules.map(\.resortID))) { resort in
                    rules.append(AlertRule(resortID: resort.id, resortName: resort.name, inches: AlertRule.defaultInches))
                    Task { await askPermission() }
                }
            }
            .onChange(of: rules) { _, new in
                AlertChecker.rules = new
                AlertChecker.schedule()
            }
            .task { permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
        }
    }

    private func askPermission() async {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        permission = await center.notificationSettings().authorizationStatus
    }

    private func checkNow() async {
        checking = true
        await askPermission()
        let n = await AlertChecker.run()
        lastCheck = n == 0 ? "No new powder days in the next 3 days." : "Sent \(n) alert\(n == 1 ? "" : "s")."
        checking = false
    }
}

/// A searchable list of mountains for adding an alert.
struct ResortPicker: View {
    let taken: Set<String>
    let onPick: (Resort) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var resorts = DataStore.bundledResorts
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List(filtered) { r in
                Button {
                    onPick(r)
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(r.name)
                        Text(r.region).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(taken.contains(r.id))
            }
            .navigationTitle("Add a mountain")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { let l = await DataStore.resorts(); if !l.isEmpty { resorts = l } }
        }
    }

    private var filtered: [Resort] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return resorts
            .filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.region.lowercased().contains(q) }
            .sorted { $0.name < $1.name }
    }
}
