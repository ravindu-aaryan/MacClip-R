import ClipVoiceCore
import Foundation
import ImageIO
import Vision

/// Finds text in a screenshot with Vision. Everything runs on this Mac.
@MainActor
final class ScreenshotTextReader: TextRecognizing {
    private static let queue = DispatchQueue(label: "com.clipvoice.app.text-reader", qos: .userInitiated)

    func text(in imageURL: URL) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            Self.queue.async {
                continuation.resume(with: Result { try Self.read(imageURL) })
            }
        }
    }

    private nonisolated static func read(_ url: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ClipVoiceError.itemUnavailable
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])

        let pieces: [(text: String, box: CGRect)] = (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return (text, observation.boundingBox)
        }
        let result = readingOrder(pieces)
        guard !result.isEmpty else { throw ClipVoiceError.noTextFound }
        return result
    }

    /// Top to bottom, then left to right, one line per row. Vision's boxes have their origin at the bottom left.
    private nonisolated static func readingOrder(_ pieces: [(text: String, box: CGRect)]) -> String {
        var rows: [[(text: String, box: CGRect)]] = []
        for piece in pieces.sorted(by: { $0.box.midY > $1.box.midY }) {
            // Same row: the centres are closer than half the height of the smaller box.
            if let first = rows.last?.first,
               abs(first.box.midY - piece.box.midY) < min(first.box.height, piece.box.height) / 2 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows
            .map { row in row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
