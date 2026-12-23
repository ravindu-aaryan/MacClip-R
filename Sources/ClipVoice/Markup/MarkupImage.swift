import CoreGraphics
import Foundation
import ImageIO

/// The screenshot being edited, and everything that draws on top of it. Never changes the file.
@MainActor
final class MarkupImage {
    let width: Int
    let height: Int
    /// Pixels per point, from the file's DPI.
    let scale: CGFloat

    /// 8-bit RGBX copy of the screenshot. Row 0 in memory is the top row. Never drawn into again.
    private let source: CGContext
    private let image: CGImage
    private var blurCache: [UUID: (rect: CGRect, image: CGImage)] = [:]

    var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url),
              let file = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(file, 0, nil) else { return nil }
        let size = CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height)
        guard let context = Self.makeContext(width: decoded.width, height: decoded.height,
                                             space: decoded.colorSpace) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(size)
        context.interpolationQuality = .none
        context.draw(decoded, in: size)
        guard let image = context.makeImage() else { return nil }

        let properties = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        // PNG stores pixels per metre, so 144 DPI comes back as 143.99.
        let scale = (dpi / 72 * 100).rounded() / 100
        self.scale = scale >= 0.5 && scale <= 8 ? CGFloat(scale) : 1
        self.source = context
        self.image = image
        width = decoded.width
        height = decoded.height
    }

    // MARK: Drawing

    /// Draws the screenshot and the shapes. The context's units must be image pixels, y up.
    func draw(_ shapes: [MarkupShape], in context: CGContext) {
        context.draw(image, in: bounds)
        for shape in shapes {
            switch shape.kind {
            case .blur:
                if let blur = blur(for: shape) {
                    context.draw(blur.image, in: blur.rect)
                } else {
                    // Never leave readable what the user wanted to hide.
                    context.setFillColor(MarkupColor.black.cgColor)
                    context.fill(shape.rect.integral)
                }
            case .box:
                context.setStrokeColor(shape.color.cgColor)
                context.setLineWidth(shape.lineWidth)
                context.setLineJoin(.round)
                context.stroke(shape.rect)
            case .arrow:
                drawArrow(shape, in: context)
            }
        }
    }

    /// A new flat image. At full size, every pixel under a blur comes only from the coarse blocks.
    func render(_ shapes: [MarkupShape], maxSide: Int? = nil) -> CGImage? {
        let factor = maxSide.map { min(1, CGFloat($0) / CGFloat(max(width, height))) } ?? 1
        guard let context = Self.makeContext(width: max(1, Int(CGFloat(width) * factor)),
                                             height: max(1, Int(CGFloat(height) * factor)),
                                             space: source.colorSpace) else { return nil }
        context.scaleBy(x: CGFloat(context.width) / CGFloat(width), y: CGFloat(context.height) / CGFloat(height))
        context.interpolationQuality = factor == 1 ? .none : .high
        draw(shapes, in: context)
        return context.makeImage()
    }

    private func drawArrow(_ shape: MarkupShape, in context: CGContext) {
        let length = shape.length
        guard length > 0 else { return }
        let dx = (shape.end.x - shape.start.x) / length, dy = (shape.end.y - shape.start.y) / length
        let head = min(shape.lineWidth * 4 + 4 * scale, length)
        let half = head * 0.45
        let base = CGPoint(x: shape.end.x - dx * head, y: shape.end.y - dy * head)

        context.setStrokeColor(shape.color.cgColor)
        context.setFillColor(shape.color.cgColor)
        context.setLineWidth(shape.lineWidth)
        context.setLineCap(.round)
        if head < length {
            context.move(to: shape.start)
            // A little into the head, so that no gap shows.
            context.addLine(to: CGPoint(x: base.x + dx * head * 0.2, y: base.y + dy * head * 0.2))
            context.strokePath()
        }
        context.move(to: shape.end)
        context.addLine(to: CGPoint(x: base.x - dy * half, y: base.y + dx * half))
        context.addLine(to: CGPoint(x: base.x + dy * half, y: base.y - dx * half))
        context.closePath()
        context.fillPath()
    }

    // MARK: Blur

    /// Side of one block. The box never gets more than about three blocks across its shorter side, because
    /// large letters stay readable with more. This is much coarser than the design's minimum (1/12, 12 px).
    private static func blockSide(for size: CGSize) -> CGFloat {
        max(24, min(size.width, size.height) / 3)
    }

    /// Opaque and on whole pixels, so no original pixel shows through or along the edges.
    private func blur(for shape: MarkupShape) -> (rect: CGRect, image: CGImage)? {
        let rect = shape.rect.integral.intersection(bounds)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        if let cached = blurCache[shape.id], cached.rect == rect { return cached }
        guard let image = makeBlur(rect, seed: shape.seed) else { return nil }
        blurCache[shape.id] = (rect, image)
        return (rect, image)
    }

    /// Averages coarse blocks, adds noise to each average so that guessed text cannot be compared with it,
    /// then smooths the blocks into each other. Everything after the averages uses only the averages.
    private func makeBlur(_ rect: CGRect, seed: UInt64) -> CGImage? {
        guard let memory = source.data else { return nil }
        let pixels = memory.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = source.bytesPerRow
        let left = Int(rect.minX), top = height - Int(rect.maxY)
        let boxWidth = Int(rect.width), boxHeight = Int(rect.height)
        let block = Self.blockSide(for: rect.size)
        let columns = max(1, Int(rect.width / block)), rows = max(1, Int(rect.height / block))

        var noise = MarkupNoise(state: seed)
        var blocks = [UInt8](repeating: 255, count: columns * rows * 4)
        for row in 0..<rows {
            let y0 = top + boxHeight * row / rows, y1 = top + boxHeight * (row + 1) / rows
            for column in 0..<columns {
                let x0 = left + boxWidth * column / columns, x1 = left + boxWidth * (column + 1) / columns
                let step = max(1, min(x1 - x0, y1 - y0) / 32)     // enough samples, also for a huge box
                var red = 0, green = 0, blue = 0, count = 0
                for y in stride(from: y0, to: y1, by: step) {
                    for x in stride(from: x0, to: x1, by: step) {
                        let offset = y * bytesPerRow + x * 4
                        red += Int(pixels[offset])
                        green += Int(pixels[offset + 1])
                        blue += Int(pixels[offset + 2])
                        count += 1
                    }
                }
                guard count > 0 else { continue }
                let shift = Int.random(in: -14...14, using: &noise)
                let target = (row * columns + column) * 4
                blocks[target] = UInt8(min(255, max(0, red / count + shift)))
                blocks[target + 1] = UInt8(min(255, max(0, green / count + shift)))
                blocks[target + 2] = UInt8(min(255, max(0, blue / count + shift)))
            }
        }

        guard let space = source.colorSpace,
              let provider = CGDataProvider(data: Data(blocks) as CFData),
              let small = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: columns * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent),
              let context = Self.makeContext(width: boxWidth, height: boxHeight, space: space) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: boxWidth, height: boxHeight)
        // Plain blocks first: smooth scaling can leave the edges partly transparent.
        context.interpolationQuality = .none
        context.draw(small, in: whole)
        context.interpolationQuality = .high
        context.draw(small, in: whole)
        return context.makeImage()
    }

    /// Without an alpha channel, so nothing can be hidden behind transparent pixels.
    private static func makeContext(width: Int, height: Int, space: CGColorSpace?) -> CGContext? {
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        if let space, space.model == .rgb, space.supportsOutput,
           let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: space, bitmapInfo: info) {
            return context
        }
        guard let standard = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                         bytesPerRow: 0, space: standard, bitmapInfo: info)
    }
}

/// SplitMix64. Repeatable, so a blur does not flicker while it is dragged.
private struct MarkupNoise: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
