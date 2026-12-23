import AppKit
import ClipVoiceCore
import SwiftUI

@MainActor
final class ListPanelController: ListPanelPresenting {
    private let history: HistoryModel
    private let actions: AppActions
    private let settings: AppSettings
    private var panel: OverlayPanel?
    private let filter = ListPanelSearch()

    init(history: HistoryModel, settings: AppSettings, actions: AppActions) {
        self.history = history
        self.settings = settings
        self.actions = actions
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// If already visible, moves to the active screen and keeps its scroll position.
    func show() {
        guard let screen = Displays.active else { return }
        let frame = Self.frame(on: screen)
        let panel = self.panel ?? OverlayPanel(frame: frame, allowsKey: false)
        self.panel = panel

        if !panel.isVisible {
            // A new view each time, so the list opens at item 1.
            let hosting = ListFirstMouseHostingView(rootView: ListPanelView(
                history: history,
                settings: settings,
                filter: filter,
                actions: actions,
                close: { [weak self] in self?.hide() }))
            hosting.sizingOptions = []
            panel.contentView = hosting
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        filter.query = nil
    }

    func search(_ query: String?) {
        let words = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        filter.query = words.isEmpty ? nil : words
        if filter.query != nil { show() }
    }

    /// The window is larger than the visible card by `ListPanelView.margin` on each side, for the glass shadow.
    private static func frame(on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let width = min(360 + ListPanelView.margin * 2, visible.width)
        let height = min(720, visible.height)
        return NSRect(x: visible.maxX - width, y: (visible.midY - height / 2).rounded(),
                      width: width, height: height)
    }
}

/// Lets the first click reach a row, because this panel is never key.
private final class ListFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class ListPanelSearch: ObservableObject {
    @Published var query: String?
}

private struct ListPanelView: View {
    static let margin: CGFloat = 16

    @ObservedObject var history: HistoryModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var filter: ListPanelSearch
    let actions: AppActions
    let close: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    init(history: HistoryModel, settings: AppSettings, filter: ListPanelSearch, actions: AppActions,
         close: @escaping () -> Void) {
        self.history = history
        self.settings = settings
        self.filter = filter
        self.actions = actions
        self.close = close
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let query = filter.query {
                searchChip(query)
            }
            Divider().opacity(0.6)
            if history.items.isEmpty && history.pins.isEmpty {
                empty
            } else {
                list
            }
            Divider().opacity(0.6)
            opacityControl
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        // Only the background fades, so the text stays readable.
        .background(Color(nsColor: .windowBackgroundColor).opacity(settings.clipboardOpacity), in: shape)
        .glassEffect(.clear, in: shape)
        .padding(Self.margin)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Copied text")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("Say “paste” and a number, or click")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.10), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close list")
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
    }

    private var opacityControl: some View {
        HStack(spacing: 8) {
            Text("Opacity")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: $settings.clipboardOpacity, in: 0...1)
                .controlSize(.small)
                .accessibilityLabel("Box opacity")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.clipboard")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Nothing copied yet")
                .font(.headline)
            Text("Select some text and say “copy”.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func searchChip(_ query: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .accessibilityHidden(true)
            Text("“\(query)”")
                .lineLimit(1)
            Button {
                filter.query = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search")
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.10), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var list: some View {
        let query = filter.query ?? ""
        let pins = history.pins.filter { HistorySearch.matches($0.item, query: query) }
        // Numbered before filtering, so a result keeps the number to say aloud.
        let clips = history.items.enumerated()
            .map { ListPanelClip(number: $0.offset + 1, item: $0.element) }
            .filter { HistorySearch.matches($0.item, query: query) }
        return ScrollView {
            LazyVStack(spacing: 2) {
                if pins.isEmpty && clips.isEmpty {
                    Text("No matches")
                        .foregroundStyle(.secondary)
                        .padding(20)
                }
                if !pins.isEmpty {
                    sectionTitle("Pinned")
                    ForEach(pins) { pin in
                        ListPanelRow(
                            label: "P\(pin.number)", spokenName: "Pin \(pin.number)", item: pin.item,
                            isPinned: true,
                            paste: { actions.perform(.pastePin(pin.number)) },
                            togglePin: { actions.perform(.unpin(pin.number)) })
                    }
                    if !clips.isEmpty {
                        sectionTitle("Recent")
                    }
                }
                ForEach(clips) { clip in
                    let pin = history.pins.first {
                        HistoryList.isSameContent($0.item.content, clip.item.content)
                    }
                    ListPanelRow(
                        label: String(clip.number), spokenName: "Item \(clip.number)", item: clip.item,
                        isPinned: pin != nil,
                        paste: { actions.pasteItem(id: clip.item.id) },
                        togglePin: {
                            if let pin {
                                actions.perform(.unpin(pin.number))
                            } else {
                                actions.pinItem(id: clip.item.id)
                            }
                        })
                }
            }
            .padding(8)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ListPanelClip: Identifiable {
    let number: Int
    let item: ClipItem
    var id: UUID { item.id }
}

private struct ListPanelRow: View {
    let label: String
    let spokenName: String
    let item: ClipItem
    let isPinned: Bool
    let paste: () -> Void
    let togglePin: () -> Void

    @State private var isHovered = false

    init(label: String, spokenName: String, item: ClipItem, isPinned: Bool,
         paste: @escaping () -> Void, togglePin: @escaping () -> Void) {
        self.label = label
        self.spokenName = spokenName
        self.item = item
        self.isPinned = isPinned
        self.paste = paste
        self.togglePin = togglePin
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: paste) {
                HStack(spacing: 12) {
                    Text(label)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: 34, alignment: .trailing)
                    ClipContentView(item: item, maxLength: 160)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spokenName + ": " + item.preview(maxLength: 160))
            .accessibilityHint("Pastes it")

            Button(action: togglePin) {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((isPinned ? "Unpin " : "Pin ") + spokenName)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(isHovered ? 0.10 : 0),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { isHovered = $0 }
    }
}
