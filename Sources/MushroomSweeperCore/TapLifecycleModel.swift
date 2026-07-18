public enum VerifiedTapState: String, Equatable, Sendable {
    case uninstalled, enabled, disabled, failed
}

public enum TapDisableDecision: Equatable, Sendable {
    case attemptSingleReenable
    case failClosed
}

/// Pure policy for truthful event-tap state and one bounded recovery attempt.
public struct TapLifecycleModel: Equatable, Sendable {
    public private(set) var state: VerifiedTapState = .uninstalled
    public private(set) var reenableAttempts = 0
    public private(set) var disableCount = 0

    public init() {}

    public mutating func recordInstallation(enabled: Bool) {
        reenableAttempts = 0
        disableCount = 0
        state = enabled ? .enabled : .failed
    }

    public mutating func recordUninstalled() { state = .uninstalled }

    public mutating func recordDisable() -> TapDisableDecision {
        disableCount += 1
        state = .disabled
        guard reenableAttempts == 0 else {
            state = .failed
            return .failClosed
        }
        reenableAttempts = 1
        return .attemptSingleReenable
    }

    public mutating func recordReenableResult(enabled: Bool) {
        state = enabled ? .enabled : .failed
    }
}
