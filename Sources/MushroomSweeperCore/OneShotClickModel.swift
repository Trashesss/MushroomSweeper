public enum OneShotClickPhase: Equatable, Sendable { case disarmed, awaitingDown, awaitingPairedUp }

public enum ClickDisposition: Equatable, Sendable { case passThrough, consume }

public struct OneShotClickModel: Equatable, Sendable {
    public private(set) var phase: OneShotClickPhase = .disarmed
    public private(set) var hitRect = DesktopRect(x: 0, y: 0, width: 0, height: 0)
    public init() {}
    public mutating func arm(hitRect: DesktopRect) { self.hitRect = hitRect; phase = .awaitingDown }
    public mutating func disarm() { phase = .disarmed }
    public mutating func tapDisabled() { phase = .disarmed }
    public mutating func leftDown(at point: DesktopPoint) -> ClickDisposition {
        guard phase == .awaitingDown, hitRect.contains(point) else { return .passThrough }
        phase = .awaitingPairedUp
        return .consume
    }
    public mutating func leftUp() -> ClickDisposition {
        guard phase == .awaitingPairedUp else { return .passThrough }
        phase = .disarmed
        return .consume
    }
}
