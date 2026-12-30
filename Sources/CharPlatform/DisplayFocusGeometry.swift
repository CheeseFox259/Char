import CoreGraphics

/// Only numeric window geometry. No titles, contents or screen images.
public struct WindowGeometry: Sendable {
    public let processID: Int32
    public let number: UInt32
    public let layer: Int
    public let bounds: CGRect
    public let alpha: Double
    public init(processID: Int32, number: UInt32, layer: Int, bounds: CGRect, alpha: Double = 1.0) {
        self.processID = processID; self.number = number; self.layer = layer; self.bounds = bounds; self.alpha = alpha
    }
}
public struct DisplayGeometry: Sendable {
    public let id: UInt32
    public let bounds: CGRect
    public init(id: UInt32, bounds: CGRect) { self.id = id; self.bounds = bounds }
}
public enum DisplayFocusGeometry {
    public static func windowBounds(axBounds: CGRect?, processID: Int32, displays: [DisplayGeometry] = [], windows: @autoclosure () -> [WindowGeometry]) -> CGRect? {
        if let axBounds, valid(axBounds) {
            if displays.isEmpty || displayID(for: axBounds, displays: displays) != nil {
                return axBounds
            }
        }
        // CGWindowList supplies front-to-back order; ignore invisible (alpha <= 0.01) helper
        // windows (such as macOS fullscreen's off-display NSToolbarFullScreenWindow at y = -32)
        // and prefer the frontmost window that actually intersects an active display.
        let candidates = windows().filter {
            $0.processID == processID && $0.layer == 0 && $0.alpha > 0.01 && valid($0.bounds)
        }
        guard !candidates.isEmpty else { return axBounds.flatMap { valid($0) ? $0 : nil } }
        if !displays.isEmpty {
            if let primary = candidates.first(where: {
                $0.bounds.width >= 40 && $0.bounds.height >= 40 && displayID(for: $0.bounds, displays: displays) != nil
            }) {
                return primary.bounds
            }
            if let visibleOnDisplay = candidates.first(where: { displayID(for: $0.bounds, displays: displays) != nil }) {
                return visibleOnDisplay.bounds
            }
        }
        return candidates.first?.bounds
    }
    public static func displayID(for bounds: CGRect, displays: [DisplayGeometry]) -> UInt32? {
        guard valid(bounds) else { return nil }
        var bestID: UInt32?, bestArea: CGFloat = 0
        for display in displays where valid(display.bounds) {
            let overlap = bounds.intersection(display.bounds)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > bestArea { bestArea = area; bestID = display.id }
        }
        return bestID
    }
    private static func valid(_ bounds: CGRect) -> Bool {
        bounds.origin.x.isFinite && bounds.origin.y.isFinite && bounds.width.isFinite && bounds.height.isFinite && bounds.width > 0 && bounds.height > 0
    }
}
