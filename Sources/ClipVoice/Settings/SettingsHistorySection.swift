import AppKit
import ClipVoiceCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsHistorySection: View {
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    @State private var confirmingClear = false
    @State private var runningApps: [IgnoredApp] = []

    // Explicit, because private stored properties can make the generated initializer private.
    init(settings: AppSettings, actions: AppActions) {
        self.settings = settings
        self.actions = actions
    }

    var body: some View {
        Section("Clipboard") {
            SettingsNumberRow(title: "Maximum items", value: $settings.historyLimit,
                              range: AppSettings.historyLimitRange, step: 10)
            SettingsNote("Lowering this removes the oldest items.")
            Picker("Delete old items", selection: $settings.historyExpiry) {
                ForEach(HistoryExpiry.allCases, id: \.self) { expiry in
                    Text(expiry.title).tag(expiry)
                }
            }
            SettingsNote("Encrypted on this Mac. Pinned items are not deleted.")
            LabeledContent("Clipboard box opacity") {
                Slider(value: $settings.clipboardOpacity, in: 0...1)
                    .frame(width: 180)
                    .accessibilityLabel("Clipboard box opacity")
            }
            Button("Clear History…", role: .destructive) { confirmingClear = true }
                .confirmationDialog("Clear the whole clipboard history?", isPresented: $confirmingClear) {
                    Button("Clear History", role: .destructive) { actions.clearHistory() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Pinned items stay. This cannot be undone. Screenshots are not affected.")
                }
        }
        ignoredSection
    }

    private var ignoredSection: some View {
        Section("Do not save copies from") {
            ForEach(settings.ignoredApps) { app in
                LabeledContent(app.name) {
                    Button("Remove") {
                        settings.ignoredApps.removeAll { $0.bundleID == app.bundleID }
                    }
                    .accessibilityLabel("Remove \(app.name)")
                }
            }
            Menu("Add…") {
                ForEach(runningApps.filter { app in
                    !settings.ignoredApps.contains { $0.bundleID == app.bundleID }
                }) { app in
                    Button(app.name) { ignore(app) }
                }
                Divider()
                Button("Other…") { chooseApp() }
            }
            .fixedSize()
        }
        .onAppear { findRunningApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didLaunchApplicationNotification)) { _ in findRunningApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didTerminateApplicationNotification)) { _ in findRunningApps() }
    }

    private func findRunningApps() {
        var found: [String: IgnoredApp] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier else { continue }
            found[bundleID] = IgnoredApp(bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
        runningApps = found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        ignore(IgnoredApp(bundleID: bundleID, name: url.deletingPathExtension().lastPathComponent))
    }

    private func ignore(_ app: IgnoredApp) {
        guard !settings.ignoredApps.contains(where: { $0.bundleID == app.bundleID }) else { return }
        settings.ignoredApps.append(app)
    }
}
