import Testing
@testable import MushroomSweeperCore

@Suite("Desktop coordinates and one-shot routing")
struct CoordinateAndClickTests {
    @Test("Core Graphics and AppKit points round trip")
    func pointRoundTrip() {
        let space = DesktopCoordinateSpace(
            appKitReferenceFrame: DesktopRect(x: 0, y: 0, width: 1440, height: 900),
            coreGraphicsReferenceFrame: DesktopRect(x: 0, y: 0, width: 1440, height: 900)
        )
        let cg = DesktopPoint(x: -300, y: 125)
        #expect(space.coreGraphics(fromAppKitGlobal: space.appKitGlobal(fromCoreGraphics: cg)) == cg)
    }

    @Test("negative-origin secondary screen maps to panel local")
    func negativeScreenOrigin() {
        let space = DesktopCoordinateSpace(
            appKitReferenceFrame: DesktopRect(x: 0, y: 0, width: 1440, height: 900),
            coreGraphicsReferenceFrame: DesktopRect(x: 0, y: 0, width: 1440, height: 900)
        )
        let screen = DesktopRect(x: -1280, y: 0, width: 1280, height: 800)
        let appKit = space.appKitGlobal(fromCoreGraphics: DesktopPoint(x: -1200, y: 300))
        #expect(space.panelLocal(fromAppKitGlobal: appKit, screenFrame: screen) == DesktopPoint(x: 80, y: 600))
    }

    @Test("AppKit rect converts using its top edge")
    func rectConversion() {
        let space = DesktopCoordinateSpace(
            appKitReferenceFrame: DesktopRect(x: 0, y: 0, width: 1440, height: 900),
            coreGraphicsReferenceFrame: DesktopRect(x: 0, y: 0, width: 1440, height: 900)
        )
        #expect(space.coreGraphicsRect(fromAppKitGlobal: DesktopRect(x: 10, y: 100, width: 50, height: 30)) == DesktopRect(x: 10, y: 770, width: 50, height: 30))
    }

    @Test("nonzero reference origins map displays above and below the primary")
    func verticallyOffsetDisplays() {
        let space = DesktopCoordinateSpace(
            appKitReferenceFrame: DesktopRect(x: 40, y: 20, width: 1440, height: 900),
            coreGraphicsReferenceFrame: DesktopRect(x: 100, y: 200, width: 1440, height: 900)
        )
        #expect(space.appKitGlobal(fromCoreGraphics: DesktopPoint(x: 100, y: -100)) == DesktopPoint(x: 40, y: 1220))
        #expect(space.appKitGlobal(fromCoreGraphics: DesktopPoint(x: 100, y: 1300)) == DesktopPoint(x: 40, y: -180))
        let below = DesktopPoint(x: -500, y: 1400)
        #expect(space.coreGraphics(fromAppKitGlobal: space.appKitGlobal(fromCoreGraphics: below)) == below)
    }

    @Test("unrelated click pairs pass through unchanged")
    func unrelatedPasses() {
        var model = OneShotClickModel()
        model.arm(hitRect: DesktopRect(x: 10, y: 10, width: 20, height: 20))
        #expect(model.leftDown(at: DesktopPoint(x: 9, y: 20)) == .passThrough)
        #expect(model.leftUp() == .passThrough)
        #expect(model.phase == .awaitingDown)
    }

    @Test("accepted hit consumes exactly its paired down and up then disarms")
    func acceptedPair() {
        var model = OneShotClickModel()
        model.arm(hitRect: DesktopRect(x: 10, y: 10, width: 20, height: 20))
        #expect(model.leftDown(at: DesktopPoint(x: 30, y: 30)) == .consume)
        #expect(model.leftUp() == .consume)
        #expect(model.phase == .disarmed)
        #expect(model.leftDown(at: DesktopPoint(x: 20, y: 20)) == .passThrough)
    }


    @Test("tap disable disarms before down and between a paired down/up")
    func tapDisableDisarms() {
        var before = OneShotClickModel()
        before.arm(hitRect: DesktopRect(x: 0, y: 0, width: 10, height: 10))
        before.tapDisabled()
        #expect(before.leftDown(at: DesktopPoint(x: 5, y: 5)) == .passThrough)

        var between = OneShotClickModel()
        between.arm(hitRect: DesktopRect(x: 0, y: 0, width: 10, height: 10))
        #expect(between.leftDown(at: DesktopPoint(x: 5, y: 5)) == .consume)
        between.tapDisabled()
        #expect(between.leftUp() == .passThrough)
        #expect(between.phase == .disarmed)
    }
}
