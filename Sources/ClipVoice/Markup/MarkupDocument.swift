import Combine
import Foundation

/// The shapes on one screenshot, what is selected, and undo.
@MainActor
final class MarkupDocument: ObservableObject {
    let image: MarkupImage
    let undoManager = UndoManager()

    @Published private(set) var shapes: [MarkupShape] = []
    @Published var selectedID: UUID?
    /// The shape being drawn or dragged. It replaces the one with the same id until the mouse is released.
    @Published var draft: MarkupShape?
    @Published var tool: MarkupTool = .arrow
    @Published private(set) var color: MarkupColor = .red
    @Published private(set) var lineWidth: MarkupLineWidth = .medium
    @Published var isSaving = false
    @Published var message = ""

    init(image: MarkupImage) {
        self.image = image
    }

    var visibleShapes: [MarkupShape] {
        guard let draft else { return shapes }
        guard let index = shapes.firstIndex(where: { $0.id == draft.id }) else { return shapes + [draft] }
        var result = shapes
        result[index] = draft
        return result
    }

    var selected: MarkupShape? { shapes.first { $0.id == selectedID } }

    func newShape(_ kind: MarkupShape.Kind, at point: CGPoint) -> MarkupShape {
        MarkupShape(kind: kind, start: point, end: point, color: color, lineWidth: lineWidth.points * image.scale)
    }

    /// Keeps the draft as one undo step.
    func commitDraft() {
        guard draft != nil else { return }
        let result = visibleShapes
        draft = nil
        replaceShapes(with: result)
    }

    func deleteSelection() {
        guard let selectedID else { return }
        draft = nil
        self.selectedID = nil
        replaceShapes(with: shapes.filter { $0.id != selectedID })
    }

    /// For new shapes and the selected one.
    func setColor(_ newColor: MarkupColor) {
        color = newColor
        changeSelected { $0.color = newColor }
    }

    func setLineWidth(_ newWidth: MarkupLineWidth) {
        lineWidth = newWidth
        let pixels = newWidth.points * image.scale
        changeSelected { $0.lineWidth = pixels }
    }

    private func changeSelected(_ change: (inout MarkupShape) -> Void) {
        guard let index = shapes.firstIndex(where: { $0.id == selectedID }), shapes[index].kind != .blur else { return }
        var result = shapes
        change(&result[index])
        replaceShapes(with: result)
    }

    private func replaceShapes(with newShapes: [MarkupShape]) {
        guard newShapes != shapes else { return }
        let old = shapes
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.draft = nil
                target.replaceShapes(with: old)
            }
        }
        shapes = newShapes
        if let selectedID, !newShapes.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
    }
}
