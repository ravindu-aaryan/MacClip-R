import ClipVoiceCore
import Foundation

/// Finds text in a screenshot. U7 implements it.
@MainActor
final class ScreenshotTextReader: TextRecognizing {
    func text(in imageURL: URL) async throws -> String {
        throw ClipVoiceError.noTextFound
    }
}
