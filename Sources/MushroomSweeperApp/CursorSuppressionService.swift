@preconcurrency import ApplicationServices
import Darwin
import Foundation
import MushroomSweeperCallbackCore
import MushroomSweeperCore
import os

/// MainActor serializes installation, timers, recovery, and teardown. The C
/// event-tap callback never dereferences this service or enters Swift.
@MainActor
final class CursorSuppressionService {
    struct Snapshot: Sendable {
        let tapState: VerifiedTapState
        let inputMonitoringGranted: Bool
        let generation: UInt64?
        let lastCleanup: CursorCleanupReason?
        let watchdogFailures: UInt64
        let disableCount: Int
    }

    private static let logger = Logger(subsystem: "dev.mushroomsweeper.debug", category: "cursor")
    private let clock: any MonotonicClock
    private var model = CursorSuppressionModel()
    private var lifecycle = TapLifecycleModel()
    private var callbackContext: OpaquePointer?
    private var notificationReadFD: Int32 = -1
    private var notificationWriteFD: Int32 = -1
    private var notificationSource: DispatchSourceRead?
    private var processedDisableSequence: UInt64 = 0
    private var deadlineTimer: DispatchSourceTimer?
    private var watchdogTimer: DispatchSourceTimer?
    private var watchdogFailures: UInt64 = 0
    var onSnapshot: ((Snapshot) -> Void)?

    init(clock: any MonotonicClock = SystemMonotonicClock()) { self.clock = clock }

    static func requestAccessibilityPrompt() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func install(promptForPermission: Bool) -> VerifiedTapState {
        dispatchPrecondition(condition: .onQueue(.main))
        shutdown(reason: .cancelled)
        let trusted = promptForPermission ? Self.requestAccessibilityPrompt() : AXIsProcessTrusted()
        guard trusted, createNotificationPipe() else {
            lifecycle.recordInstallation(enabled: false)
            publishSnapshot()
            return lifecycle.state
        }
        guard let context = MSCursorContextCreate(notificationWriteFD) else {
            lifecycle.recordInstallation(enabled: false)
            closeNotificationPipe()
            publishSnapshot()
            return lifecycle.state
        }
        callbackContext = context
        guard MSCursorContextInstallTap(context) else {
            lifecycle.recordInstallation(enabled: false)
            destroyCallbackContext()
            closeNotificationPipe()
            publishSnapshot()
            return lifecycle.state
        }
        let verified = MSCursorContextTapIsEnabled(context)
        lifecycle.recordInstallation(enabled: verified)
        MSCursorContextSetTapState(context, verified ? MSTapStateEnabled : MSTapStateFailed)
        installNotificationSource()
        publishSnapshot()
        return lifecycle.state
    }

    @discardableResult
    func suppressForTwoSeconds() -> Bool {
        guard lifecycle.state == .enabled, let context = callbackContext,
              MSCursorContextTapState(context) == MSTapStateEnabled,
              MSCursorContextBeginTwoSeconds(context) else {
            publishSnapshot()
            return false
        }
        let now = clock.nowNanoseconds()
        guard let generation = model.start(nowNanoseconds: now) else {
            MSCursorContextEnd(context)
            return false
        }
        scheduleDeadline(for: generation)
        scheduleWatchdog(for: generation)
        Self.logger.notice("suppression started generation=\(generation, privacy: .public) duration_ms=2000")
        publishSnapshot()
        return true
    }

    func shutdown(reason: CursorCleanupReason) {
        dispatchPrecondition(condition: .onQueue(.main))
        finishCurrent(reason: reason)
        notificationSource?.cancel()
        notificationSource = nil
        if let callbackContext { MSCursorContextInvalidateTap(callbackContext) }
        lifecycle.recordUninstalled()
        destroyCallbackContext()
        closeNotificationPipe()
        publishSnapshot()
    }

    func snapshot() -> Snapshot {
        let generation: UInt64?
        if case let .suppressing(value, _) = model.phase { generation = value } else { generation = nil }
        return Snapshot(
            tapState: lifecycle.state,
            inputMonitoringGranted: CGPreflightListenEventAccess(),
            generation: generation,
            lastCleanup: model.lastCleanupReason,
            watchdogFailures: watchdogFailures,
            disableCount: lifecycle.disableCount
        )
    }

    private func handleDisableNotifications() {
        drainNotificationPipe()
        guard let context = callbackContext else { return }
        let sequence = MSCursorContextDisableSequence(context)
        while processedDisableSequence < sequence {
            processedDisableSequence += 1
            finishCurrent(reason: .tapDisabled)
            let decision = lifecycle.recordDisable()
            guard decision == .attemptSingleReenable else {
                MSCursorContextSetTapState(context, MSTapStateFailed)
                continue
            }
            let verified = MSCursorContextReenableTap(context)
            lifecycle.recordReenableResult(enabled: verified)
            MSCursorContextSetTapState(context, verified ? MSTapStateEnabled : MSTapStateFailed)
        }
        Self.logger.error("tap disable handled off-callback state=\(self.lifecycle.state.rawValue, privacy: .public) count=\(self.lifecycle.disableCount, privacy: .public)")
        publishSnapshot()
    }

    private func scheduleDeadline(for generation: UInt64) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(2), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.finish(generation: generation, reason: .deadline) }
        deadlineTimer?.cancel()
        deadlineTimer = timer
        timer.resume()
    }

    private func scheduleWatchdog(for generation: UInt64) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(2_100))
        timer.setEventHandler { [weak self] in
            guard let self, case let .suppressing(current, _) = self.model.phase, current == generation else { return }
            self.watchdogFailures &+= 1
            self.finish(generation: generation, reason: .watchdog)
            Self.logger.fault("watchdog forced idle generation=\(generation, privacy: .public)")
        }
        watchdogTimer?.cancel()
        watchdogTimer = timer
        timer.resume()
    }

    private func finishCurrent(reason: CursorCleanupReason) {
        guard case let .suppressing(generation, _) = model.phase else { return }
        finish(generation: generation, reason: reason)
    }

    private func finish(generation: UInt64, reason: CursorCleanupReason) {
        guard model.finish(generation: generation, reason: reason) else { return }
        if let callbackContext { MSCursorContextEnd(callbackContext) }
        deadlineTimer?.cancel(); deadlineTimer = nil
        watchdogTimer?.cancel(); watchdogTimer = nil
        Self.logger.notice("suppression ended generation=\(generation, privacy: .public) reason=\(reason.rawValue, privacy: .public)")
        publishSnapshot()
    }

    private func createNotificationPipe() -> Bool {
        var descriptors: [Int32] = [0, 0]
        guard pipe(&descriptors) == 0 else { return false }
        notificationReadFD = descriptors[0]
        notificationWriteFD = descriptors[1]
        guard fcntl(notificationReadFD, F_SETFL, O_NONBLOCK) != -1,
              fcntl(notificationWriteFD, F_SETFL, O_NONBLOCK) != -1 else {
            closeNotificationPipe()
            return false
        }
        return true
    }

    private func installNotificationSource() {
        let source = DispatchSource.makeReadSource(fileDescriptor: notificationReadFD, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.handleDisableNotifications() } }
        notificationSource = source
        source.resume()
    }

    private func drainNotificationPipe() {
        var buffer = [UInt8](repeating: 0, count: 64)
        while read(notificationReadFD, &buffer, buffer.count) > 0 {}
    }

    private func destroyCallbackContext() {
        if let callbackContext { MSCursorContextDestroy(callbackContext) }
        callbackContext = nil
        processedDisableSequence = 0
    }

    private func closeNotificationPipe() {
        if notificationReadFD >= 0 { close(notificationReadFD) }
        if notificationWriteFD >= 0 { close(notificationWriteFD) }
        notificationReadFD = -1
        notificationWriteFD = -1
    }

    private func publishSnapshot() { onSnapshot?(snapshot()) }
}
