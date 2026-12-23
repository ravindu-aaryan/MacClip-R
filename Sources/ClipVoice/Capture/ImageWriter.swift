import ClipVoiceCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Encodes a capture and writes it to a new file, off the main thread.
enum ImageWriter {
    private static let queue = DispatchQueue(label: "com.clipvoice.app.image-writer", qos: .userInitiated)

    /// Returns the new file. Never overwrites. Throws `ClipVoiceError.saveFailed`.
    static func write(_ image: CGImage, scale: CGFloat, format: ImageFormat,
                      folder: URL, date: Date) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            queue.async {
                do {
                    let data = try encode(image, scale: scale, format: format)
                    let url = try save(data, format: format, folder: folder, date: date)
                    continuation.resume(returning: url)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func encode(_ image: CGImage, scale: CGFloat, format: ImageFormat) throws -> Data {
        let data = NSMutableData()
        let type: UTType = format == .png ? .png : .jpeg
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData,
                                                                 type.identifier as CFString, 1, nil) else {
            throw ClipVoiceError.saveFailed("The image could not be encoded.")
        }
        let dpi = Double(72 * scale)
        var properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ClipVoiceError.saveFailed("The image could not be encoded.")
        }
        return data as Data
    }

    private static func save(_ data: Data, format: ImageFormat, folder: URL, date: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "ClipVoice " + formatter.string(from: date)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for number in 1...1000 {
                let suffix = number == 1 ? "" : " \(number)"
                let url = folder.appendingPathComponent("\(base)\(suffix).\(format.fileExtension)", isDirectory: false)
                do {
                    // Fails instead of replacing a file that is already there.
                    try data.write(to: url, options: .withoutOverwriting)
                    return url
                } catch CocoaError.fileWriteFileExists {
                    continue
                }
            }
        } catch {
            throw ClipVoiceError.saveFailed(error.localizedDescription)
        }
        throw ClipVoiceError.saveFailed("Too many files have the same name.")
    }
}
