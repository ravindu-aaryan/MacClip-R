import AppKit
import ClipVoiceCore
import SwiftUI

@MainActor
final class ListPanelController: ListPanelPresenting {
    private let history: HistoryModel
    private let actions: AppActions
    private let settings: AppSettings
    private var panel: OverlayPanel?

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
    }

    // U4 shows only the matching entries.
    func search(_ query: String?) {
        if query != nil { show() }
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

private struct ListPanelView: View {
    static let margin: CGFloat = 16

    @ObservedObject var history: HistoryModel
    @ObservedObject var settings: AppSettings
    let actions: AppActions
    let close: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    init(history: HistoryModel, settings: AppSettings, actions: AppActions, close: @escaping () -> Void) {
        self.history = history
        self.settings = settings
        self.actions = actions
        self.close = close
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            if history.items.isEmpty {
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

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(history.items.enumerated()), id: \.element.id) { index, item in
                    ListPanelRow(number: index + 1, item: item) {
                        actions.pasteItem(id: item.id)
                    }
                }
            }
            .padding(8)
        }
    }
}

private struct ListPanelRow: View {
    let number: Int
    let item: ClipItem
    let paste: () -> Void

    @State private var isHovered = false

    var body: some View {
        let preview = item.preview(maxLength: 160)
        Button(action: paste) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(String(number))
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 34, alignment: .trailing)
                Text(preview)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(isHovered ? 0.10 : 0),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Item \(number): " + preview)
        .accessibilityHint("Pastes this text")
    }
}
