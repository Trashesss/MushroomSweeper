@preconcurrency import ApplicationServices
import Darwin
import Foundation
import MushroomSweeperCallbackCore

/// Lifecycle is main-queue serialized. The tap callback has no Swift owner.
@MainActor
final class OneShotClickRouter {
    private var context: OpaquePointer?
    private var readFD: Int32 = -1
    private var writeFD: Int32 = -1
    private var notificationSource: DispatchSourceRead?
    private var handledSequence: UInt64 = 0
    private var handledDisableSequence: UInt64 = 0
    var onAcceptedAction: (() -> Void)?
    var onDisabled: (() -> Void)?

    @discardableResult
    func install() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        shutdown()
        var descriptors: [Int32] = [0, 0]
        guard pipe(&descriptors) == 0 else { return false }
        readFD = descriptors[0]
        writeFD = descriptors[1]
        guard fcntl(readFD, F_SETFL, O_NONBLOCK) != -1,
              fcntl(writeFD, F_SETFL, O_NONBLOCK) != -1 else {
            closePipe()
            return false
        }
        guard let newContext = MSClickContextCreate(writeFD) else {
            closePipe()
            return false
        }
        context = newContext
        guard MSClickContextInstallTap(newContext) else {
            destroyContext()
            closePipe()
            return false
        }
        let reader = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: .main)
        reader.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.handleActions() } }
        notificationSource = reader
        reader.resume()
        return MSClickContextTapIsEnabled(newContext)
    }

    func arm(coreGraphicsHitRect rect: CGRect) -> Bool {
        guard let context, MSClickContextTapIsEnabled(context) else { return false }
        MSClickContextArm(context, rect.origin.x, rect.origin.y, rect.width, rect.height)
        return true
    }

    func shutdown() {
        dispatchPrecondition(condition: .onQueue(.main))
        if let context { MSClickContextDisarm(context) }
        notificationSource?.cancel()
        notificationSource = nil
        if let context { MSClickContextInvalidateTap(context) }
        destroyContext()
        closePipe()
        handledSequence = 0
        handledDisableSequence = 0
    }

    private func handleActions() {
        var buffer = [UInt8](repeating: 0, count: 32)
        while read(readFD, &buffer, buffer.count) > 0 {}
        guard let context else { return }
        let disableSequence = MSClickContextDisableSequence(context)
        if handledDisableSequence < disableSequence {
            handledDisableSequence = disableSequence
            MSClickContextDisarm(context)
            onDisabled?()
        }
        let sequence = MSClickContextActionSequence(context)
        while handledSequence < sequence {
            handledSequence += 1
            onAcceptedAction?()
        }
    }

    private func destroyContext() {
        if let context { MSClickContextDestroy(context) }
        context = nil
    }

    private func closePipe() {
        if readFD >= 0 { close(readFD) }
        if writeFD >= 0 { close(writeFD) }
        readFD = -1
        writeFD = -1
    }
}
