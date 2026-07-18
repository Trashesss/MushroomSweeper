@preconcurrency import ApplicationServices
import MushroomSweeperCallbackCore

/// Every lifecycle call is main-queue serialized; the callback touches only
/// its independent C atomic context.
@MainActor
final class PointerObservationService {
    private var context: OpaquePointer?

    var isInstalled: Bool { context.map(MSObservationContextTapIsEnabled) ?? false }
    var sampleCount: UInt64 { context.map(MSObservationContextSampleCount) ?? 0 }

    @discardableResult
    func install() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        shutdown()
        guard CGPreflightListenEventAccess(), let newContext = MSObservationContextCreate() else { return false }
        context = newContext
        guard MSObservationContextInstallTap(newContext) else {
            MSObservationContextDestroy(newContext)
            context = nil
            return false
        }
        return MSObservationContextTapIsEnabled(newContext)
    }

    func shutdown() {
        dispatchPrecondition(condition: .onQueue(.main))
        if let context {
            MSObservationContextInvalidateTap(context)
            MSObservationContextDestroy(context)
        }
        context = nil
    }
}
