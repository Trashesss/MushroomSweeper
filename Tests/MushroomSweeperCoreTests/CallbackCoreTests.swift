import MushroomSweeperCallbackCore
import Testing

@Suite("C event callback diagnostics")
struct CallbackCoreTests {
    @Test("single atomic deadline rejects reentrant activation without extension")
    func atomicActivation() {
        let context = MSCursorContextCreate(-1)
        #expect(context != nil)
        guard let context else { return }
        defer { MSCursorContextDestroy(context) }
        MSCursorContextSetTapState(context, MSTapStateEnabled)
        #expect(MSCursorContextBeginTwoSeconds(context))
        let originalDeadline = MSCursorContextDeadline(context)
        #expect(!MSCursorContextBeginTwoSeconds(context))
        #expect(MSCursorContextDeadline(context) == originalDeadline)
        #expect(MSCursorContextIsSuppressing(context))
        MSCursorContextEnd(context)
        #expect(!MSCursorContextIsSuppressing(context))
    }

    @Test("direct callback suppresses active movement and passes idle movement")
    func callbackRegressionAndLatencyDiagnostic() {
        var diagnostic = MSCursorCallbackDiagnostic()
        #expect(MSCursorRunCallbackDiagnostic(10_000, &diagnostic))
        #expect(diagnostic.activeCallbackSuppressed)
        #expect(diagnostic.idleCallbackPassed)
        #expect(diagnostic.iterations == 10_000)
        // Generous CI regression ceiling; the manual harness retains the PRD's
        // much stricter p99/max performance acceptance requirement.
        #expect(diagnostic.maximumNanoseconds < 2_000_000)
    }

    @Test("tap disable interleaving after deadline CAS clears only the candidate")
    func disableInterleave() {
        #expect(MSCursorRunDisableInterleaveDiagnostic())
    }

    @Test("C click callback fails closed when disabled before or during a pair")
    func clickDisableDiagnostics() {
        #expect(MSClickRunDisableBeforeDownDiagnostic())
        #expect(MSClickRunDisableBetweenPairDiagnostic())
    }
}
