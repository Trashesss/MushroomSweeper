import Testing
@testable import MushroomSweeperCore

@Suite("Gate 0A cursor suppression policy")
struct CursorSuppressionModelTests {
    @Test("uses an exact two-second monotonic deadline")
    func exactDeadline() {
        var model = CursorSuppressionModel()
        #expect(model.start(nowNanoseconds: 500) == 1)
        #expect(model.phase == .suppressing(generation: 1, deadlineNanoseconds: 2_000_000_500))
        #expect(model.shouldSuppressMovement(at: 2_000_000_499))
        #expect(!model.shouldSuppressMovement(at: 2_000_000_500))
    }

    @Test("duplicate triggers cannot extend the active window")
    func duplicateStartIgnored() {
        var model = CursorSuppressionModel()
        #expect(model.start(nowNanoseconds: 10) == 1)
        #expect(model.start(nowNanoseconds: 1_000_000_000) == nil)
        #expect(model.phase == .suppressing(generation: 1, deadlineNanoseconds: 2_000_000_010))
    }

    @Test("rejects invalid deadlines without entering suppression")
    func invalidDeadline() {
        var model = CursorSuppressionModel()
        #expect(model.start(nowNanoseconds: 1, durationNanoseconds: 0) == nil)
        #expect(model.start(nowNanoseconds: .max, durationNanoseconds: 1) == nil)
        #expect(model.phase == .idle)
    }

    @Test("cleanup is idempotent and generation safe")
    func cleanupIsGenerationSafe() {
        var model = CursorSuppressionModel()
        #expect(model.start(nowNanoseconds: 0) == 1)
        let stale = model.finish(generation: 99, reason: .deadline)
        let finished = model.finish(generation: 1, reason: .tapDisabled)
        let duplicate = model.finish(generation: 1, reason: .deadline)
        #expect(!stale)
        #expect(finished)
        #expect(!duplicate)
        #expect(model.phase == .idle)
        #expect(model.lastCleanupReason == .tapDisabled)
    }

    @Test("a completed generation permits a new session")
    func nextGeneration() {
        var model = CursorSuppressionModel()
        #expect(model.start(nowNanoseconds: 0) == 1)
        let finished = model.finishCurrent(reason: .deadline)
        #expect(finished)
        #expect(model.start(nowNanoseconds: 3_000_000_000) == 2)
    }

    @Test("manual time is independent of wall clock")
    func manualClock() {
        let clock = ManualMonotonicClock(nanoseconds: 41)
        clock.advance(byNanoseconds: 1)
        #expect(clock.nowNanoseconds() == 42)
    }
}
