import Foundation

public protocol MonotonicClock: Sendable {
    func nowNanoseconds() -> UInt64
}

public struct SystemMonotonicClock: MonotonicClock {
    public init() {}
    public func nowNanoseconds() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
}

public final class ManualMonotonicClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64

    public init(nanoseconds: UInt64 = 0) { value = nanoseconds }
    public func nowNanoseconds() -> UInt64 { lock.withLock { value } }
    public func advance(byNanoseconds delta: UInt64) { lock.withLock { value &+= delta } }
}
