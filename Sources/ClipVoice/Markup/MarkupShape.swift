import CoreGraphics
import Foundation

enum MarkupTool: String, CaseIterable, Identifiable {
    case select, arrow, box, blur
    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select and move"
        case .arrow: return "Arrow"
        case .box: return "Box"
        case .blur: return "Blur"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .blur: return "checkerboard.rectangle"
        }
    }

    /// nil for the select tool, which draws nothing.
    var kind: MarkupShape.Kind? {
        switch self {
        case .select: return nil
        case .arrow: return .arrow
        case .box: return .box
        case .blur: return .blur
        }
    }
}

enum MarkupColor: String, CaseIterable, Identifiable, Sendable {
    case red, yellow, blue, black, white
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var cgColor: CGColor {
        switch self {
        case .red: return CGColor(srgbRed: 0.94, green: 0.16, blue: 0.16, alpha: 1)
        case .yellow: return CGColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)
        case .blue: return CGColor(srgbRed: 0.04, green: 0.42, blue: 1, alpha: 1)
        case .black: return CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        case .white: return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }
}

enum MarkupLineWidth: String, CaseIterable, Identifiable, Sendable {
    case thin, medium, thick
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// In points of the screen that was captured.
    var points: CGFloat {
        switch self {
        case .thin: return 2
        case .medium: return 4
        case .thick: return 8
        }
    }
}

/// One annotation. Coordinates are image pixels with the origin at the bottom left, independent of the zoom.
struct MarkupShape: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case arrow, box, blur }

    let id: UUID
    let kind: Kind
    /// Tail of an arrow, or one corner of a box.
    var start: CGPoint
    /// Tip of an arrow, or the opposite corner of a box.
    var end: CGPoint
    var color: MarkupColor
    /// In image pixels.
    var lineWidth: CGFloat
    /// For the noise in a blur. Never written to a file.
    let seed: UInt64

    init(kind: Kind, start: CGPoint, end: CGPoint, color: MarkupColor, lineWidth: CGFloat) {
        id = UUID()
        self.kind = kind
        self.start = start
        self.end = end
        self.color = color
        self.lineWidth = lineWidth
        seed = UInt64.random(in: .min ... .max)
    }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }

    /// Points that can be dragged: both ends of an arrow, or the four corners.
    var handles: [CGPoint] {
        if kind == .arrow { return [start, end] }
        return [start, end, CGPoint(x: start.x, y: end.y), CGPoint(x: end.x, y: start.y)]
    }

    func movingHandle(_ index: Int, to point: CGPoint) -> MarkupShape {
        var copy = self
        switch index {
        case 0: copy.start = point
        case 1: copy.end = point
        case 2: copy.start.x = point.x; copy.end.y = point.y
        default: copy.end.x = point.x; copy.start.y = point.y
        }
        return copy
    }

    /// Moved, but with its centre kept inside `bounds` so that it cannot get lost.
    func moved(dx: CGFloat, dy: CGFloat, within bounds: CGRect) -> MarkupShape {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let x = min(max(centre.x + dx, bounds.minX), bounds.maxX) - centre.x
        let y = min(max(centre.y + dy, bounds.minY), bounds.maxY) - centre.y
        var copy = self
        copy.start = CGPoint(x: start.x + x, y: start.y + y)
        copy.end = CGPoint(x: end.x + x, y: end.y + y)
        return copy
    }

    /// Whether `point` is on the visible part of the shape. The inside of a box is checked separately.
    func isHit(at point: CGPoint, tolerance: CGFloat) -> Bool {
        let reach = max(tolerance, lineWidth / 2 + tolerance / 2)
        switch kind {
        case .blur:
            return rect.contains(point)
        case .box:
            guard rect.insetBy(dx: -reach, dy: -reach).contains(point) else { return false }
            let inside = rect.insetBy(dx: reach, dy: reach)
            return inside.isNull || !inside.contains(point)
        case .arrow:
            let dx = end.x - start.x, dy = end.y - start.y
            let squared = dx * dx + dy * dy
            guard squared > 0 else { return false }
            let along = ((point.x - start.x) * dx + (point.y - start.y) * dy) / squared
            let t = min(max(along, 0), 1)
            return hypot(point.x - start.x - t * dx, point.y - start.y - t * dy) <= reach * 1.5
        }
    }
}
