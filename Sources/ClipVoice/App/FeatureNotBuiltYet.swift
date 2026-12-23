import Foundation

/// Shown by commands whose feature is still being built. U9 deletes this file.
struct FeatureNotBuiltYet: LocalizedError {
    var errorDescription: String? { "This command is not ready yet." }
}
