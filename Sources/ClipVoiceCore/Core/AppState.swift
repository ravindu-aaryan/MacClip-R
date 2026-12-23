import Combine
import Foundation

/// Live state shown by the UI. ONLY the App coordinator (T7) writes it; everyone else reads.
@MainActor
public final class AppState: ObservableObject {
    @Published public var listening: ListeningStatus = .off
    /// Words being recognized right now; empty when nobody is speaking.
    @Published public var partialText: String = ""
    /// Last finished phrase, understood or not.
    @Published public var lastHeard: String = ""
    @Published public var permissions: [PermissionKind: PermissionState] = [:]

    public init() {}
}

/// Clipboard entries, newest first; entry number = index + 1. Written only by the history store (T2).
@MainActor
public final class HistoryModel: ObservableObject {
    @Published public var items: [ClipItem] = []
    /// Sorted by number; numbers may have gaps.
    @Published public var pins: [PinnedClip] = []
    public init() {}
}

/// Screenshots, newest first, not limited to the strip's count. Written only by the screenshot service (T11).
@MainActor
public final class ScreenshotsModel: ObservableObject {
    @Published public var items: [ScreenshotItem] = []
    public init() {}
}
