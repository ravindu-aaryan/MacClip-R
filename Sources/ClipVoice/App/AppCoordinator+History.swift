import ClipVoiceCore
import Foundation

/// Clipboard history, pins and search (U4).
extension AppCoordinator {
    func runHistory(_ command: VoiceCommand) async throws {
        switch command {
        case .pastePin(let number):
            guard let pin = history.pin(number: number) else { throw ClipVoiceError.pinNotFound(number) }
            try await paste.paste(history.pasteContent(for: pin.item))
        case .pinItem(let number):
            guard let item = history.item(number: number) else { throw missingItem(number) }
            if let pin = history.pinItem(id: item.id) {
                hud.show("Pinned as \(pin)", isError: false)
            } else {
                hud.show("All pins are in use", isError: true)
            }
        case .unpin(let number):
            guard history.unpin(number: number) else { throw ClipVoiceError.pinNotFound(number) }
            hud.show("Unpinned \(number)", isError: false)
        case .searchHistory(let query):
            list.search(query)
        case .clearSearch:
            list.search(nil)
        default:
            break
        }
    }

    func pasteItem(number: Int) async throws {
        guard let item = history.item(number: number) else { throw missingItem(number) }
        try await paste.paste(history.pasteContent(for: item))
    }

    private func missingItem(_ number: Int) -> ClipVoiceError {
        history.model.items.isEmpty ? .historyEmpty : .itemNotFound(number)
    }

    func pasteItem(id: UUID) {
        guard let item = item(id) else { return }
        enqueue { try await self.paste.paste(self.history.pasteContent(for: item)) }
    }

    func copyItem(id: UUID) {
        guard let item = item(id) else { return }
        enqueue { try await self.paste.putOnPasteboard(self.history.pasteContent(for: item)) }
    }

    /// `id` is an entry's or a pin's.
    private func item(_ id: UUID) -> ClipItem? {
        history.model.items.first { $0.id == id } ?? history.model.pins.first { $0.id == id }?.item
    }

    func pinItem(id: UUID) { history.pinItem(id: id) }
    func deleteItem(id: UUID) { history.remove(id: id) }
    func clearHistory() { history.clear() }
}
