import Testing
@testable import MushroomSweeperCore

@Suite("README game rules")
struct GameModelTests {
    @Test("Teemo moves at the same speed regardless of segment length")
    func constantTeemoSpeed() {
        let origin = GamePoint(x: 0, y: 0)
        let near = GamePoint(x: 180, y: 0)
        let far = GamePoint(x: 0, y: 360)
        #expect(TeemoMotion.duration(from: origin, to: near) == 1)
        #expect(TeemoMotion.duration(from: origin, to: far) == 2)
        #expect(TeemoMotion.position(from: origin, to: far, elapsed: 1) == GamePoint(x: 0, y: 180))
    }

    @Test("Teemo faces its travel direction")
    func teemoHeading() {
        let origin = GamePoint(x: 0, y: 0)
        #expect(abs(TeemoMotion.heading(from: origin, to: GamePoint(x: 0, y: -1))) < 0.000_001)
        #expect(abs(TeemoMotion.heading(from: origin, to: GamePoint(x: 1, y: 0)) - .pi / 2) < 0.000_001)
        #expect(abs(TeemoMotion.heading(from: origin, to: GamePoint(x: -1, y: 0)) + .pi / 2) < 0.000_001)
        #expect(abs(abs(TeemoMotion.heading(from: origin, to: GamePoint(x: 0, y: 1))) - .pi) < 0.000_001)
    }

    @Test("mushrooms activate after two seconds and cannot overlap")
    func mushroomLifecycleAndSpacing() {
        var state = GameState()
        let firstPlant = state.plantMushroom(at: GamePoint(x: 100, y: 100), now: 10)
        let overlappingPlant = state.plantMushroom(at: GamePoint(x: 120, y: 100), now: 10)
        #expect(firstPlant)
        #expect(!overlappingPlant)
        #expect(!state.mushrooms[0].isActive(at: 11.99))
        #expect(state.mushrooms[0].isActive(at: 12))
    }

    @Test("a mushroom reveals itself, dissolves and vanishes five minutes after planting")
    func mushroomExpiry() {
        var state = GameState()
        let planted = state.plantMushroom(at: GamePoint(x: 100, y: 100), now: 0)
        #expect(planted)
        let mushroom = state.mushrooms[0]
        let faraway = GamePoint(x: 9_000, y: 9_000)

        #expect(!state.isMushroomRevealed(mushroom, cursor: faraway, now: 299))
        #expect(mushroom.fadeProgress(at: 299) == nil)
        #expect(mushroom.canTrigger(at: 299))

        // Expiring breaks stealth, then dissolves over `fadeDuration` without firing again.
        #expect(state.isMushroomRevealed(mushroom, cursor: faraway, now: 300))
        #expect(mushroom.fadeProgress(at: 300) == 0)
        #expect(abs((mushroom.fadeProgress(at: 300.6) ?? 0) - 0.5) < 0.000_001)
        #expect(mushroom.fadeProgress(at: 500) == 1)
        #expect(!mushroom.canTrigger(at: 300.6))

        state.removeVanishedMushrooms(at: 301.19)
        #expect(state.mushrooms.count == 1)
        state.removeVanishedMushrooms(at: 301.2)
        #expect(state.mushrooms.isEmpty)
    }

    @Test("a stomped mushroom fires once, reveals itself and dissolves away")
    func mushroomStompRetires() {
        var state = GameState()
        let planted = state.plantMushroom(at: GamePoint(x: 100, y: 100), now: 0)
        #expect(planted)
        let faraway = GamePoint(x: 9_000, y: 9_000)
        #expect(!state.isMushroomRevealed(state.mushrooms[0], cursor: faraway, now: 10))
        #expect(state.mushrooms[0].canTrigger(at: 10))

        let retired = state.retireMushroom(state.mushrooms[0].id, at: 10)
        #expect(retired)
        #expect(state.isMushroomRevealed(state.mushrooms[0], cursor: faraway, now: 10))
        #expect(!state.mushrooms[0].canTrigger(at: 10))
        #expect(state.mushrooms[0].fadeProgress(at: 10) == 0)

        // Spending it again must not restart the dissolve.
        let retiredTwice = state.retireMushroom(state.mushrooms[0].id, at: 10.5)
        #expect(!retiredTwice)

        state.removeVanishedMushrooms(at: 11.19)
        #expect(state.mushrooms.count == 1)
        state.removeVanishedMushrooms(at: 11.2)
        #expect(state.mushrooms.isEmpty)
    }

    @Test("a revealed mushroom is harmless, so it can be walked onto and clicked away")
    func revealedMushroomDoesNotTrigger() {
        var state = GameState()
        let spot = GamePoint(x: 100, y: 100)
        let planted = state.plantMushroom(at: spot, now: 0)
        #expect(planted)

        // Hidden: the cursor sets it off.
        #expect(state.triggeredMushroom(cursor: spot, now: 10) != nil)

        // A ward in range reveals it, so the cursor may rest on it instead of setting it off.
        let wardID = state.placeWard(at: GamePoint(x: 200, y: 100))
        #expect(wardID != nil)
        #expect(state.triggeredMushroom(cursor: spot, now: 10) == nil)
        #expect(state.revealedMushroom(at: spot, now: 10) != nil)

        // Remove the ward and it is a live trap again.
        #expect(state.removeSelectedWard()?.id == wardID)
        #expect(state.triggeredMushroom(cursor: spot, now: 10) != nil)

        // The lens reveals it under the cursor too, which likewise defuses it.
        let activated = state.lens.activate(at: 10)
        #expect(activated)
        #expect(state.triggeredMushroom(cursor: spot, now: 10) == nil)
    }

    @Test("only a revealed mushroom can be clicked away")
    func mushroomClickedAway() {
        var state = GameState()
        let planted = state.plantMushroom(at: GamePoint(x: 100, y: 100), now: 0)
        #expect(planted)
        let onTheCap = GamePoint(x: 100 + MushroomEntity.triggerRadius - 1, y: 100)
        let offTheCap = GamePoint(x: 100 + MushroomEntity.triggerRadius + 1, y: 100)

        // Armed and stealthy: invisible, so there is nothing to click.
        #expect(state.revealedMushroom(at: onTheCap, now: 10) == nil)

        // A ward reveals it, and only clicks that land on the cap count.
        let wardID = state.placeWard(at: GamePoint(x: 200, y: 100))
        #expect(wardID != nil)
        #expect(state.revealedMushroom(at: offTheCap, now: 10) == nil)
        let clicked = state.revealedMushroom(at: onTheCap, now: 10)
        #expect(clicked != nil)

        let retired = state.retireMushroom(clicked!.id, at: 10)
        #expect(retired)
        #expect(state.mushrooms[0].fadeProgress(at: 10) == 0)
        #expect(state.revealedMushroom(at: onTheCap, now: 10) == nil)
    }

    @Test("five control wards reveal invisible mushrooms and are removable")
    func controlWardInventoryAndReveal() {
        var state = GameState()
        let planted = state.plantMushroom(at: GamePoint(x: 100, y: 100), now: 0)
        #expect(planted)
        let wardID = state.placeWard(at: GamePoint(x: 200, y: 100))
        #expect(wardID != nil)
        #expect(state.wardInventory == 4)
        #expect(state.isMushroomRevealed(state.mushrooms[0], cursor: GamePoint(x: 900, y: 900), now: 3))
        #expect(state.removeSelectedWard()?.id == wardID)
        #expect(!state.isMushroomRevealed(state.mushrooms[0], cursor: GamePoint(x: 900, y: 900), now: 3))
    }

    @Test("oracle lens lasts ten seconds and recharges after sixty")
    func lensCharges() {
        var lens = LensState()
        let firstActivation = lens.activate(at: 100)
        #expect(firstActivation)
        #expect(lens.charges == 1)
        #expect(lens.isActive(at: 109.99))
        #expect(!lens.isActive(at: 110))
        lens.refresh(at: 110)
        let secondActivation = lens.activate(at: 110)
        #expect(secondActivation)
        #expect(lens.charges == 0)
        lens.refresh(at: 159.99)
        #expect(lens.charges == 0)
        lens.refresh(at: 160)
        #expect(lens.charges == 1)
    }

    @Test("only one equipment is selected")
    func equipmentSelection() {
        var state = GameState()
        state.equipped = .hammer
        #expect(state.equipped == .hammer)
        state.equipped = .oracleLens
        #expect(state.equipped == .oracleLens)
    }
}
