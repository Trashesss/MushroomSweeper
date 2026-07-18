public enum CursorSuppressionPhase: Equatable, Sendable {
    case idle
    case suppressing(generation: UInt64, deadlineNanoseconds: UInt64)
}

public enum CursorCleanupReason: String, Equatable, Sendable {
    case deadline, cancelled, tapDisabled, applicationTermination, watchdog
}

/// Deterministic lifecycle policy, isolated from the privileged event tap.
public struct CursorSuppressionModel: Equatable, Sendable {
    public static let defaultDurationNanoseconds: UInt64 = 2_000_000_000
    public private(set) var phase: CursorSuppressionPhase = .idle
    public private(set) var lastCleanupReason: CursorCleanupReason?
    private var nextGeneration: UInt64 = 1

    public init() {}

    @discardableResult
    public mutating func start(nowNanoseconds: UInt64, durationNanoseconds: UInt64 = Self.defaultDurationNanoseconds) -> UInt64? {
        guard case .idle = phase, durationNanoseconds > 0 else { return nil }
        let (deadlineNanoseconds, overflow) = nowNanoseconds.addingReportingOverflow(durationNanoseconds)
        guard !overflow else { return nil }
        let generation = nextGeneration
        nextGeneration &+= 1
        phase = .suppressing(generation: generation, deadlineNanoseconds: deadlineNanoseconds)
        lastCleanupReason = nil
        return generation
    }

    public func shouldSuppressMovement(at nowNanoseconds: UInt64) -> Bool {
        guard case let .suppressing(_, deadline) = phase else { return false }
        return nowNanoseconds < deadline
    }

    @discardableResult
    public mutating func finish(generation: UInt64, reason: CursorCleanupReason) -> Bool {
        guard case let .suppressing(current, _) = phase, current == generation else { return false }
        phase = .idle
        lastCleanupReason = reason
        return true
    }

    @discardableResult
    public mutating func finishCurrent(reason: CursorCleanupReason) -> Bool {
        guard case let .suppressing(generation, _) = phase else { return false }
        return finish(generation: generation, reason: reason)
    }
}
