import Testing
@testable import MushroomSweeperCore

@Suite("Verified tap lifecycle")
struct TapLifecycleModelTests {
    @Test("failed installation never reports enabled")
    func failedInstall() {
        var model = TapLifecycleModel()
        model.recordInstallation(enabled: false)
        #expect(model.state == .failed)
    }

    @Test("first disable gets one verified recovery attempt")
    func firstDisableRecovery() {
        var model = TapLifecycleModel()
        model.recordInstallation(enabled: true)
        #expect(model.recordDisable() == .attemptSingleReenable)
        #expect(model.state == .disabled)
        model.recordReenableResult(enabled: true)
        #expect(model.state == .enabled)
        #expect(model.reenableAttempts == 1)
    }

    @Test("failed recovery reports failed without granting another attempt")
    func failedRecovery() {
        var model = TapLifecycleModel()
        model.recordInstallation(enabled: true)
        #expect(model.recordDisable() == .attemptSingleReenable)
        model.recordReenableResult(enabled: false)
        #expect(model.state == .failed)
        #expect(model.recordDisable() == .failClosed)
        #expect(model.reenableAttempts == 1)
    }

    @Test("repeated disable fails closed without another attempt")
    func repeatedDisableFailsClosed() {
        var model = TapLifecycleModel()
        model.recordInstallation(enabled: true)
        #expect(model.recordDisable() == .attemptSingleReenable)
        model.recordReenableResult(enabled: true)
        #expect(model.recordDisable() == .failClosed)
        #expect(model.state == .failed)
        #expect(model.disableCount == 2)
        #expect(model.reenableAttempts == 1)
    }

    @Test("a newly installed tap receives a fresh retry budget")
    func reinstallResetsRetryBudget() {
        var model = TapLifecycleModel()
        model.recordInstallation(enabled: true)
        #expect(model.recordDisable() == .attemptSingleReenable)
        model.recordReenableResult(enabled: false)
        model.recordInstallation(enabled: true)
        #expect(model.reenableAttempts == 0)
        #expect(model.disableCount == 0)
        #expect(model.recordDisable() == .attemptSingleReenable)
    }
}
