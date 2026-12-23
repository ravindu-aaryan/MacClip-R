import ClipVoiceCore
import Foundation

/// Clipboard history, pins and search (U4).
extension AppCoordinator {
    func runHistory(_ command: VoiceCommand) async throws {
        switch command {
        case .pastePin(let number):
            guard let pin = history.pin(number: number) else { throw ClipVoiceError.pinNotFound(number) }
            try await paste.paste(history.pasteContent(for: pin.item))
        case .pinItem, .unpin, .searchHistory, .clearSearch:
            throw FeatureNotBuiltYet()     // U4
        default:
            break
        }
    }

    func pasteItem(number: Int) async throws {
        guard let item = history.item(number: number) else {
            throw history.model.items.isEmpty ? ClipVoiceError.historyEmpty : ClipVoiceError.itemNotFound(number)
        }
        try await paste.paste(history.pasteContent(for: item))
    }

    func pasteItem(id: UUID) {
        guard let item = item(id) else { return }
        enqueue { try await self.paste.paste(self.history.pasteContent(for: item)) }
    }

    func copyItem(id: UUID) {
        guard let item = item(id) else { return }
        enqueue { try await self.paste.putOnPasteboard(self.history.pasteContent(for: item)) }
    }

    private func item(_ id: UUID) -> ClipItem? {
        history.model.items.first { $0.id == id }
    }

    func pinItem(id: UUID) { history.pinItem(id: id) }
    func deleteItem(id: UUID) { history.remove(id: id) }
    func clearHistory() { history.clear() }
}
