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
        let width = min(380 + ListPanelView.margin * 2, visible.width)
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

/// How strongly the box covers what is behind it.
///
/// The glass itself may be fully clear. Each piece of text then gets its own thin card and a soft edge in the
/// background colour, so it can be read on any wallpaper while the box around it stays transparent.
private struct ListPanelLook {
    /// 0 = clear glass, 1 = solid.
    let background: Double

    static let surface = Color(nsColor: .windowBackgroundColor)
    private static let least = 0.45

    /// Adds up with the background to `least`; nothing is needed above that.
    var card: Double { background >= Self.least ? 0 : 1 - (1 - Self.least) / (1 - background) }
    var edge: Double { 1 - background }
}

private struct ListPanelCard: ViewModifier {
    let look: ListPanelLook
    let isHovered: Bool

    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    init(look: ListPanelLook, isHovered: Bool = false) {
        self.look = look
        self.isHovered = isHovered
    }

    func body(content: Content) -> some View {
        content
            .shadow(color: ListPanelLook.surface.opacity(look.edge), radius: 1)
            .shadow(color: ListPanelLook.surface.opacity(look.edge * 0.8), radius: 4)
            .background(Color.primary.opacity(isHovered ? 0.12 : 0.04), in: shape)
            .background(ListPanelLook.surface.opacity(look.card), in: shape)
    }
}

private struct ListPanelView: View {
    static let margin: CGFloat = 16

    @ObservedObject var history: HistoryModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var filter: ListPanelSearch
    let actions: AppActions
    let close: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    init(history: HistoryModel, settings: AppSettings, filter: ListPanelSearch, actions: AppActions,
         close: @escaping () -> Void) {
        self.history = history
        self.settings = settings
        self.filter = filter
        self.actions = actions
        self.close = close
    }

    private var look: ListPanelLook {
        ListPanelLook(background: reduceTransparency ? 1 : settings.clipboardOpacity)
    }

    private var pins: [PinnedClip] {
        history.pins.filter { HistorySearch.matches($0.item, query: filter.query ?? "") }
    }

    /// Numbered before filtering, so a result keeps the number to say aloud.
    private var clips: [ListPanelClip] {
        history.items.enumerated()
            .map { ListPanelClip(number: $0.offset + 1, item: $0.element) }
            .filter { HistorySearch.matches($0.item, query: filter.query ?? "") }
    }

    var body: some View {
        let pins = self.pins
        let clips = self.clips
        VStack(spacing: 6) {
            header(found: pins.count + clips.count)
            if history.items.isEmpty && history.pins.isEmpty {
                empty
            } else {
                list(pins, clips)
            }
            opacityControl
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        // Only the background fades, never the text.
        .background(ListPanelLook.surface.opacity(look.background), in: shape)
        .glassEffect(.clear, in: shape)
        .padding(Self.margin)
    }

    // MARK: Header

    private func header(found: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Clipboard")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text("Say “\(example)” or click an item")
                        .font(.caption)
                }
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.12), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close clipboard box")
            }
            if let query = filter.query {
                searchChip(query, found: found)
            } else if !history.items.isEmpty {
                // Typing needs keyboard focus, which this box never takes; the main window has a search field.
                Label("Say “search list for invoice” to find something", systemImage: "magnifyingglass")
                    .font(.caption)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .modifier(ListPanelCard(look: look))
    }

    private var example: String {
        settings.listeningMode == .always && settings.wakeWordEnabled ? "clip, paste 3" : "paste 3"
    }

    private func searchChip(_ query: String, found: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .accessibilityHidden(true)
            Text("“\(query)”")
                .fontWeight(.medium)
                .lineLimit(1)
            Text("\(found) found")
                .lineLimit(1)
                .layoutPriority(1)
            Button {
                filter.query = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(width: 20, height: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search")
        }
        .font(.callout)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.25), in: Capsule())
    }

    // MARK: List

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.clipboard")
                .font(.system(size: 30))
                .accessibilityHidden(true)
            Text("Nothing copied yet")
                .font(.headline)
            Text("Select some text and say “copy”.")
                .font(.callout)
        }
        .padding(20)
        .modifier(ListPanelCard(look: look))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ pins: [PinnedClip], _ clips: [ListPanelClip]) -> some View {
        ScrollView {
            LazyVStack(spacing: 5) {
                if pins.isEmpty && clips.isEmpty {
                    Text("No matches")
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .modifier(ListPanelCard(look: look))
                        .padding(.top, 20)
                }
                if !pins.isEmpty {
                    sectionTitle("Pinned")
                    ForEach(pins) { pin in
                        ListPanelRow(
                            label: "P\(pin.number)", spokenName: "Pin \(pin.number)", item: pin.item,
                            isPinned: true, look: look,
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
                        isPinned: pin != nil, look: look,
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
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .modifier(ListPanelCard(look: look))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Opacity

    private var opacityControl: some View {
        HStack(spacing: 10) {
            Text("Opacity")
                .font(.caption)
                .accessibilityHidden(true)
            Slider(value: $settings.clipboardOpacity, in: 0...1)
                .controlSize(.small)
                .accessibilityLabel("Box opacity")
                // The box is solid while Reduce Transparency is on in System Settings.
                .disabled(reduceTransparency)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .modifier(ListPanelCard(look: look))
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
    let look: ListPanelLook
    let paste: () -> Void
    let togglePin: () -> Void

    @State private var isHovered = false

    init(label: String, spokenName: String, item: ClipItem, isPinned: Bool, look: ListPanelLook,
         paste: @escaping () -> Void, togglePin: @escaping () -> Void) {
        self.label = label
        self.spokenName = spokenName
        self.item = item
        self.isPinned = isPinned
        self.look = look
        self.paste = paste
        self.togglePin = togglePin
    }

    var body: some View {
        HStack(spacing: 2) {
            Button(action: paste) {
                HStack(spacing: 10) {
                    Text(label)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        ClipContentView(item: item, maxLength: 160,
                                        thumbnailSize: CGSize(width: 104, height: 66))
                        Text(ClipContentView.caption(item))
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spokenName + ": " + item.preview(maxLength: 160))
            .accessibilityValue(ClipContentView.caption(item))
            .accessibilityHint("Pastes it")

            Button(action: togglePin) {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12))
                    .foregroundStyle(isPinned ? Color.accentColor : Color.primary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((isPinned ? "Unpin " : "Pin ") + spokenName)
        }
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .modifier(ListPanelCard(look: look, isHovered: isHovered))
        .onHover { isHovered = $0 }
    }
}
