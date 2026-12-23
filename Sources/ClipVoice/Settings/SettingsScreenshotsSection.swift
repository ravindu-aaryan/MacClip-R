import AppKit
import ClipVoiceCore
import SwiftUI

struct SettingsScreenshotsSection: View {
    @ObservedObject var settings: AppSettings
    let actions: AppActions
    let chooseFolder: () -> Void

    @State private var folderError: String?
    /// Bumped when displays change, so the saved area's screen name is looked up again.
    @State private var displayChanges = 0

    // Explicit, because private stored properties can make the generated initializer private.
    init(settings: AppSettings, actions: AppActions, chooseFolder: @escaping () -> Void) {
        self.settings = settings
        self.actions = actions
        self.chooseFolder = chooseFolder
    }

    var body: some View {
        Section("Screenshots") {
            SettingsNumberRow(title: "Number shown", value: $settings.screenshotCount,
                              range: AppSettings.screenshotCountRange, step: 1)
            Picker("Format", selection: $settings.imageFormat) {
                ForEach(ImageFormat.allCases, id: \.self) { format in
                    Text(format.title).tag(format)
                }
            }
            LabeledContent("Save to") {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(folderText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(settings.saveFolder.path)
                    HStack {
                        Button("Choose…") {
                            folderError = nil
                            chooseFolder()
                        }
                        Button("Show in Finder") { showFolder() }
                    }
                }
            }
            if let folderError {
                SettingsNote(folderError, isError: true)
            }
            LabeledContent("Saved area") {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(areaText).id(displayChanges)
                    HStack {
                        Button("Change Area") { actions.perform(.changeArea) }
                        Button("Reset") { settings.screenshotArea = nil }
                            .disabled(settings.screenshotArea == nil)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didChangeScreenParametersNotification)) { _ in
                displayChanges += 1
            }
            SettingsNote("Confirming a changed area also takes a screenshot.")
        }
        Section("Named areas") {
            ForEach(settings.namedAreas) { named in
                LabeledContent {
                    HStack {
                        Button("Take Screenshot") { actions.perform(.screenshotOf(named.name)) }
                            .accessibilityLabel("Take screenshot of \(named.name)")
                        Button("Delete") { settings.removeNamedArea(id: named.id) }
                            .accessibilityLabel("Delete area \(named.name)")
                    }
                } label: {
                    Text(named.name)
                    Text(describe(named.area)).id(displayChanges)
                }
            }
            SettingsNote("Say “save area as chat”, then “screenshot chat”.")
        }
    }

    private var folderText: String {
        (settings.saveFolder.path as NSString).abbreviatingWithTildeInPath
    }

    private var areaText: String {
        guard let area = settings.screenshotArea else { return "Not set" }
        return describe(area)
    }

    private func describe(_ area: ScreenArea) -> String {
        let width = Int(area.rect.width.rounded())
        let height = Int(area.rect.height.rounded())
        let screen = Displays.screen(for: area)?.localizedName ?? "a screen that is not connected"
        return "\(width) x \(height) on \(screen)"
    }

    private func showFolder() {
        folderError = nil
        let folder = settings.saveFolder
        do {
            // The default folder does not exist until the first screenshot.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            folderError = error.localizedDescription
        }
    }
}
