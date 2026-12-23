import AppKit
import ClipVoiceCore
import ScreenCaptureKit

@MainActor final class ScreenshotService: ScreenshotServicing {
    let model = ScreenshotsModel()

    private let settings: AppSettings
    private let index: ScreenshotIndex

    init(settings: AppSettings, indexURL: URL = AppPaths.screenshotIndexFile) {
        self.settings = settings
        self.index = ScreenshotIndex(fileURL: indexURL)
        reload()
    }

    func reload() {
        model.items = index.load().filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
    }

    @discardableResult
    func capture(_ area: ScreenArea) async throws -> ScreenshotItem {
        guard CGPreflightScreenCaptureAccess() else { throw ClipVoiceError.screenRecordingDenied }
        guard let usable = Displays.usable(area),
              let screen = Displays.screen(for: usable),
              let displayID = Displays.displayID(of: screen) else { throw ClipVoiceError.displayUnavailable }
        let folder = settings.saveFolder
        let format = settings.imageFormat

        let shot = try await Self.grab(displayID: displayID, rect: usable.rect)
        let date = Date()
        let url = try await ImageWriter.write(shot.image, scale: shot.scale, format: format, folder: folder, date: date)

        let item = ScreenshotItem(fileURL: url, date: date)
        insert(item)
        return item
    }

    @discardableResult
    func saveEdited(_ image: CGImage, scale: CGFloat, of original: ScreenshotItem) async throws -> ScreenshotItem {
        let date = Date()
        let url = try await ImageWriter.write(image, scale: scale, format: settings.imageFormat,
                                              folder: settings.saveFolder, date: date)
        let item = ScreenshotItem(fileURL: url, date: date, editedFrom: original.id)
        insert(item)
        return item
    }

    /// Overlapping captures may finish out of order; keeps newest first.
    private func insert(_ item: ScreenshotItem) {
        let position = model.items.firstIndex { $0.date <= item.date } ?? model.items.endIndex
        model.items.insert(item, at: position)
        index.save(model.items)
    }

    private nonisolated static func grab(displayID: CGDirectDisplayID,
                                         rect: CGRect) async throws -> (image: CGImage, scale: CGFloat) {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw ClipVoiceError.displayUnavailable
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let filter = SCContentFilter(display: display,
                                         excludingApplications: content.applications.filter { $0.processID == ownPID },
                                         exceptingWindows: [])
            let scale = CGFloat(filter.pointPixelScale)
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = rect
            configuration.width = Int((rect.width * scale).rounded())
            configuration.height = Int((rect.height * scale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return (image, scale)
        } catch let error as ClipVoiceError {
            throw error
        } catch let error as SCStreamError where error.code == .userDeclined {
            throw ClipVoiceError.screenRecordingDenied
        } catch {
            throw ClipVoiceError.captureFailed(error.localizedDescription)
        }
    }
}
