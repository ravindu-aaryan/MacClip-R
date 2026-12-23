import AppKit
import ClipVoiceCore
import ImageIO
import SwiftUI

/// What an entry holds, as shown in the list box and the main window.
struct ClipContentView: View {
    let item: ClipItem
    let maxLength: Int
    let thumbnailSize: CGSize

    init(item: ClipItem, maxLength: Int, thumbnailSize: CGSize = CGSize(width: 72, height: 44)) {
        self.item = item
        self.maxLength = maxLength
        self.thumbnailSize = thumbnailSize
    }

    /// "Safari · 14:05"
    static func caption(_ item: ClipItem) -> String {
        let time = Calendar.current.isDateInToday(item.date)
            ? item.date.formatted(date: .omitted, time: .shortened)
            : item.date.formatted(date: .abbreviated, time: .shortened)
        if let app = item.sourceApp, !app.isEmpty { return "\(app) · \(time)" }
        return time
    }

    var body: some View {
        HStack(spacing: 8) {
            switch item.content {
            case .text:
                EmptyView()
            case .image(let image):
                ClipThumbnailView(image: image, size: thumbnailSize)
            case .files(let urls):
                if let first = urls.first {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                        .resizable()
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                }
            }
            Text(item.preview(maxLength: maxLength))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@MainActor
private enum ClipThumbnailCache {
    static let images = NSCache<NSString, NSImage>()
}

/// Loads and scales the picture off the main thread.
private struct ClipThumbnailView: View {
    let image: ClipImage
    let size: CGSize

    @State private var thumbnail: NSImage?

    init(image: ClipImage, size: CGSize) {
        self.image = image
        self.size = size
    }

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
        .task(id: image.fileName) { await load() }
    }

    private func load() async {
        let name = image.fileName
        if let cached = ClipThumbnailCache.images.object(forKey: name as NSString) {
            thumbnail = cached
            return
        }
        let store = HistoryImageStore.current
        let scaled = await Task.detached(priority: .userInitiated) {
            Self.scaled(name, from: store)
        }.value
        guard let scaled else {
            thumbnail = nil
            return
        }
        let result = NSImage(cgImage: scaled, size: .zero)
        ClipThumbnailCache.images.setObject(result, forKey: name as NSString)
        thumbnail = result
    }

    private nonisolated static func scaled(_ name: String, from store: HistoryImageStore) -> CGImage? {
        guard let data = try? store.load(name),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
