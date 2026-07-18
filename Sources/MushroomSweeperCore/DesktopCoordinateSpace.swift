public struct DesktopPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct DesktopRect: Equatable, Sendable {
    public var origin: DesktopPoint
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        origin = DesktopPoint(x: x, y: y); self.width = width; self.height = height
    }
    public var maxX: Double { origin.x + width }
    public var maxY: Double { origin.y + height }
    public func contains(_ point: DesktopPoint) -> Bool {
        point.x >= origin.x && point.x <= maxX && point.y >= origin.y && point.y <= maxY
    }
}

/// Converts between Core Graphics' top-left main-display coordinates and
/// AppKit's bottom-left global coordinates, then into a screen-local panel.
public struct DesktopCoordinateSpace: Equatable, Sendable {
    public let appKitReferenceFrame: DesktopRect
    public let coreGraphicsReferenceFrame: DesktopRect
    public init(appKitReferenceFrame: DesktopRect, coreGraphicsReferenceFrame: DesktopRect) {
        self.appKitReferenceFrame = appKitReferenceFrame
        self.coreGraphicsReferenceFrame = coreGraphicsReferenceFrame
    }

    public func appKitGlobal(fromCoreGraphics point: DesktopPoint) -> DesktopPoint {
        DesktopPoint(
            x: appKitReferenceFrame.origin.x + point.x - coreGraphicsReferenceFrame.origin.x,
            y: appKitReferenceFrame.maxY - (point.y - coreGraphicsReferenceFrame.origin.y)
        )
    }

    public func coreGraphics(fromAppKitGlobal point: DesktopPoint) -> DesktopPoint {
        DesktopPoint(
            x: coreGraphicsReferenceFrame.origin.x + point.x - appKitReferenceFrame.origin.x,
            y: coreGraphicsReferenceFrame.origin.y + appKitReferenceFrame.maxY - point.y
        )
    }

    public func panelLocal(fromAppKitGlobal point: DesktopPoint, screenFrame: DesktopRect) -> DesktopPoint {
        DesktopPoint(x: point.x - screenFrame.origin.x, y: point.y - screenFrame.origin.y)
    }

    public func coreGraphicsRect(fromAppKitGlobal rect: DesktopRect) -> DesktopRect {
        let topLeft = coreGraphics(fromAppKitGlobal: DesktopPoint(x: rect.origin.x, y: rect.maxY))
        return DesktopRect(x: topLeft.x, y: topLeft.y, width: rect.width, height: rect.height)
    }
}
