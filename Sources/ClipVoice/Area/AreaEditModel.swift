import ClipVoiceCore
import CoreGraphics

/// Pure editing logic for the single selection box. Every point and rect here is in AppKit global
/// coordinates (points, y up). Box edges are always whole points inside one display.
struct AreaEditModel {
    struct Display: Equatable {
        let uuid: String
        let frame: CGRect
    }

    struct Box: Equatable {
        var displayIndex: Int
        var rect: CGRect
    }

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1)
        static let right = Edges(rawValue: 2)
        static let bottom = Edges(rawValue: 4)
        static let top = Edges(rawValue: 8)
    }

    enum Hit: Equatable {
        case edges(Edges)
        case inside
        case outside
    }

    private enum Drag {
        case draw(displayIndex: Int, anchor: CGPoint, previous: Box?)
        case move(start: CGPoint, original: Box)
        case resize(edges: Edges, start: CGPoint, original: Box)
    }

    let displays: [Display]
    private(set) var box: Box?
    private var drag: Drag?

    /// How far outside / inside an edge the pointer still grabs it.
    private static let grabDistance: CGFloat = 8
    /// Shorter movements count as a click, which keeps the existing box.
    private static let drawThreshold: CGFloat = 4

    /// `initial` must already have passed `Displays.usable`.
    init(displays: [Display], initial: ScreenArea?) {
        self.displays = displays
        if let initial, let index = displays.firstIndex(where: { $0.uuid == initial.displayUUID }) {
            box = Box(displayIndex: index,
                      rect: AreaGeometry.appKitRect(fromLocal: initial.rect, screenFrame: displays[index].frame))
        }
    }

    /// The box in storage coordinates; nil if there is none or it is too small.
    var area: ScreenArea? {
        guard let box else { return nil }
        let display = displays[box.displayIndex]
        let local = AreaGeometry.localRect(fromAppKit: box.rect, screenFrame: display.frame)
        guard let rect = AreaGeometry.clamped(local, toDisplaySize: display.frame.size) else { return nil }
        return ScreenArea(displayUUID: display.uuid, rect: rect)
    }

    func hit(at point: CGPoint, displayIndex: Int) -> Hit {
        guard let box, box.displayIndex == displayIndex else { return .outside }
        let rect = box.rect
        let outer = Self.grabDistance
        guard point.x >= rect.minX - outer, point.x <= rect.maxX + outer,
              point.y >= rect.minY - outer, point.y <= rect.maxY + outer else { return .outside }
        // Shrinks for small boxes, so their middle can still be used to move them.
        let innerX = min(outer, rect.width / 4)
        let innerY = min(outer, rect.height / 4)
        var edges: Edges = []
        if point.x <= rect.minX + innerX {
            edges.insert(.left)
        } else if point.x >= rect.maxX - innerX {
            edges.insert(.right)
        }
        if point.y <= rect.minY + innerY {
            edges.insert(.bottom)
        } else if point.y >= rect.maxY - innerY {
            edges.insert(.top)
        }
        return edges.isEmpty ? .inside : .edges(edges)
    }

    mutating func beginDrag(at point: CGPoint, displayIndex: Int) {
        guard displays.indices.contains(displayIndex) else { return }
        let target = hit(at: point, displayIndex: displayIndex)
        if let box, target == .inside {
            drag = .move(start: point, original: box)
        } else if let box, case .edges(let edges) = target {
            drag = .resize(edges: edges, start: point, original: box)
        } else {
            let anchor = Self.pinned(point, to: displays[displayIndex].frame)
            drag = .draw(displayIndex: displayIndex, anchor: anchor, previous: box)
        }
    }

    mutating func continueDrag(to point: CGPoint) {
        guard let drag else { return }
        switch drag {
        case .draw(let index, let anchor, let previous):
            let end = Self.pinned(point, to: displays[index].frame)
            let width = abs(end.x - anchor.x)
            let height = abs(end.y - anchor.y)
            if max(width, height) < Self.drawThreshold {
                box = previous
            } else {
                box = Box(displayIndex: index,
                          rect: CGRect(x: min(anchor.x, end.x), y: min(anchor.y, end.y),
                                       width: width, height: height))
            }

        case .move(let start, let original):
            let frame = displays[original.displayIndex].frame
            let rect = original.rect
            let x = rect.minX + (point.x - start.x).rounded()
            let y = rect.minY + (point.y - start.y).rounded()
            box = Box(displayIndex: original.displayIndex,
                      rect: CGRect(x: max(frame.minX, min(x, frame.maxX - rect.width)),
                                   y: max(frame.minY, min(y, frame.maxY - rect.height)),
                                   width: rect.width, height: rect.height))

        case .resize(let edges, let start, let original):
            let frame = displays[original.displayIndex].frame
            let pointer = Self.pinned(point, to: frame)
            let side = AreaGeometry.minimumSide
            var minX = original.rect.minX
            var maxX = original.rect.maxX
            var minY = original.rect.minY
            var maxY = original.rect.maxY
            let dx = (point.x - start.x).rounded()
            let dy = (point.y - start.y).rounded()
            // Pointer at the screen's edge: go all the way, wherever the handle was grabbed.
            if edges.contains(.left) {
                let x = pointer.x == frame.minX ? frame.minX : minX + dx
                minX = max(frame.minX, min(x, maxX - side))
            } else if edges.contains(.right) {
                let x = pointer.x == frame.maxX ? frame.maxX : maxX + dx
                maxX = min(frame.maxX, max(x, minX + side))
            }
            if edges.contains(.bottom) {
                let y = pointer.y == frame.minY ? frame.minY : minY + dy
                minY = max(frame.minY, min(y, maxY - side))
            } else if edges.contains(.top) {
                let y = pointer.y == frame.maxY ? frame.maxY : maxY + dy
                maxY = min(frame.maxY, max(y, minY + side))
            }
            box = Box(displayIndex: original.displayIndex,
                      rect: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        }
    }

    mutating func endDrag() {
        if case .draw(_, _, let previous)? = drag, area == nil {
            box = previous
        }
        drag = nil
    }

    /// Whole points inside `frame`. The pointer cannot quite reach every screen edge, so the last
    /// point counts as the edge.
    private static func pinned(_ point: CGPoint, to frame: CGRect) -> CGPoint {
        CGPoint(x: pinned(point.x, frame.minX, frame.maxX),
                y: pinned(point.y, frame.minY, frame.maxY))
    }

    private static func pinned(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        let whole = value.rounded()
        if whole <= low + 1 { return low }
        if whole >= high - 1 { return high }
        return whole
    }
}
