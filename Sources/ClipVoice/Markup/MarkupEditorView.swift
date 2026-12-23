import AppKit
import SwiftUI

/// Tools on top, the screenshot in the middle, zoom, dragging and saving at the bottom.
struct MarkupEditorView: View {
    @ObservedObject var document: MarkupDocument
    let canvas: NSScrollView
    let dragView: MarkupDragView
    let zoomToFit: () -> Void
    let zoomToActualSize: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            tools.padding(10)
            Divider()
            MarkupHostedView(view: canvas)
            Divider()
            footer.padding(10)
        }
    }

    private var tools: some View {
        HStack(spacing: 14) {
            Picker("Tool", selection: $document.tool) {
                ForEach(MarkupTool.allCases) { tool in
                    Image(systemName: tool.symbol)
                        .accessibilityLabel(tool.title)
                        .help(tool.title)
                        .tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            HStack(spacing: 6) {
                ForEach(MarkupColor.allCases) { color in colorButton(color) }
            }

            Picker("Line width", selection: Binding(get: { document.lineWidth },
                                                    set: { document.setLineWidth($0) })) {
                ForEach(MarkupLineWidth.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer(minLength: 0)

            iconButton("Undo", symbol: "arrow.uturn.backward") { document.undoManager.undo() }
                .disabled(!document.undoManager.canUndo)
            iconButton("Redo", symbol: "arrow.uturn.forward") { document.undoManager.redo() }
                .disabled(!document.undoManager.canRedo)
            iconButton("Delete", symbol: "trash") { document.deleteSelection() }
                .disabled(document.selectedID == nil)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Fit", action: zoomToFit).help("Fit the screenshot to the window")
            Button("100%", action: zoomToActualSize).help("Show the screenshot at its real size")
            Text(document.isSaving ? "Saving…" : document.message)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            MarkupHostedView(view: dragView).frame(width: 130, height: 44)
            Button("Save", action: save)
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(document.isSaving)
                .help("Save a copy. The original screenshot is not changed.")
        }
    }

    private func colorButton(_ color: MarkupColor) -> some View {
        let isSelected = document.color == color
        return Button {
            document.setColor(color)
        } label: {
            Circle()
                .fill(Color(cgColor: color.cgColor))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 1))
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(color.title)
        .accessibilityLabel(color.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .help(title)
            .accessibilityLabel(title)
    }
}

/// Puts an AppKit view that the window controller owns into SwiftUI.
private struct MarkupHostedView<Content: NSView>: NSViewRepresentable {
    let view: Content
    func makeNSView(context: Context) -> Content { view }
    func updateNSView(_ nsView: Content, context: Context) {}
}
