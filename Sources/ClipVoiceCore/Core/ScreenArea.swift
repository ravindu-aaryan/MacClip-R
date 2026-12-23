import AppKit
import ColorSync

/// The saved screenshot area.
///
/// `rect` is in POINTS, relative to the display, origin at the display's TOP-LEFT, y down.
/// This is exactly what SCStreamConfiguration.sourceRect takes for a display filter.
public struct ScreenArea: Codable, Equatable, Sendable {
    /// Stable across restarts and reconnects, unlike CGDirectDisplayID.
    public let displayUUID: String
    public let rect: CGRect

    public init(displayUUID: String, rect: CGRect) {
        self.displayUUID = displayUUID
        self.rect = rect
    }
}

/// Pure conversions. AppKit global coordinates: points, origin bottom-left of the primary screen, y up.
public enum AreaGeometry {
    public static let minimumSide: CGFloat = 10

    /// Display-local top-left rect -> AppKit global rect. `screenFrame` is NSScreen.frame.
    public static func appKitRect(fromLocal rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX + rect.minX,
               y: screenFrame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }

    /// AppKit global rect -> display-local top-left rect.
    public static func localRect(fromAppKit rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: rect.minX - screenFrame.minX,
               y: screenFrame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }

    /// Snaps a local rect to whole points inside the display; nil if what is left is too small.
    public static func clamped(_ rect: CGRect, toDisplaySize size: CGSize) -> CGRect? {
        let result = rect.standardized.integral.intersection(CGRect(origin: .zero, size: size))
        guard !result.isNull, result.width >= minimumSide, result.height >= minimumSide else { return nil }
        return result
    }
}

@MainActor
public enum Displays {
    public static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (screen.deviceDescription[key] as? NSNumber)?.uint32Value
    }

    public static func uuid(of screen: NSScreen) -> String? {
        guard let id = displayID(of: screen),
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, uuid) else { return nil }
        return string as String
    }

    /// The connected screen holding this area, or nil if it is unplugged.
    public static func screen(for area: ScreenArea) -> NSScreen? {
        NSScreen.screens.first { uuid(of: $0) == area.displayUUID }
    }

    /// The screen under the mouse pointer. Panels appear here.
    public static var active: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    /// The area clamped to its connected screen; nil if the screen is gone or the area no longer fits.
    public static func usable(_ area: ScreenArea?) -> ScreenArea? {
        guard let area, let screen = screen(for: area),
              let rect = AreaGeometry.clamped(area.rect, toDisplaySize: screen.frame.size) else { return nil }
        return ScreenArea(displayUUID: area.displayUUID, rect: rect)
    }
}
