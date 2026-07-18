import Testing
@testable import MushroomSweeperCore

/// Deterministic stand-in for the system generator, so line choice is reproducible.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 2_862_933_555_777_941_757 &+ 3_037_000_493 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

@Suite("Teemo speech")
struct TeemoSpeechTests {
    private let anchor = GamePoint(x: 100, y: 100)

    @Test("every cue has lines to draw from")
    func everyCueHasLines() {
        for cue in SpeechCue.allCases {
            #expect(!TeemoSpeech.lines(for: cue).isEmpty)
        }
    }

    @Test("a bubble stays up for its duration, then expires")
    func bubbleLifetime() {
        var state = GameState()
        let started = state.say(.spawn, at: 100, from: SpeechOrigin(anchor: anchor))
        #expect(started)
        let speech = try! #require(state.speech)
        #expect(speech.isVisible(at: speech.expiresAt - 0.01))
        #expect(!speech.isVisible(at: speech.expiresAt))

        state.refreshSpeech(at: speech.expiresAt)
        #expect(state.speech == nil)
    }

    @Test("longer lines stay up longer, within bounds")
    func durationScalesWithLength() {
        let short = TeemoSpeech.duration(for: "발 밑 조심해~")
        let long = TeemoSpeech.duration(for: String(repeating: "가", count: 200))
        #expect(short < long)
        #expect(short >= 2.5)
        #expect(long <= 6.0)
    }

    @Test("a bubble fades in and out rather than popping")
    func bubbleFades() {
        var state = GameState()
        state.say(.spawn, at: 0, from: SpeechOrigin(anchor: anchor))
        let speech = try! #require(state.speech)
        #expect(speech.opacity(at: 0) == 0)
        #expect(speech.opacity(at: speech.duration / 2) == 1)
        #expect(speech.opacity(at: speech.expiresAt - 0.15) < 1)
        #expect(speech.opacity(at: speech.expiresAt) == 0)
    }

    @Test("idle chatter never talks over a more important line")
    func higherPriorityCueWins() {
        var state = GameState()
        state.say(.mushroomTriggered, at: 0, from: SpeechOrigin(anchor: anchor))
        let triggered = try! #require(state.speech).text

        // Lower priority is refused while the important line is still up.
        let chatterAccepted = state.say(.moving, at: 0.5, from: SpeechOrigin(anchor: anchor))
        #expect(!chatterAccepted)
        #expect(state.speech?.text == triggered)

        // Equal or higher priority interrupts.
        let stunAccepted = state.say(.stunned, at: 0.5, from: SpeechOrigin(anchor: anchor))
        #expect(stunAccepted)
        #expect(state.speech?.cue == .stunned)
    }

    @Test("a lower priority cue is allowed once the previous line has expired")
    func lowerPriorityCueWaitsItsTurn() {
        var state = GameState()
        state.say(.mushroomTriggered, at: 0, from: SpeechOrigin(anchor: anchor))
        let expiry = try! #require(state.speech).expiresAt
        let accepted = state.say(.moving, at: expiry, from: SpeechOrigin(anchor: anchor))
        #expect(accepted)
        #expect(state.speech?.cue == .moving)
    }

    @Test("the same line never repeats back to back")
    func avoidsImmediateRepeats() {
        var voice = TeemoVoice()
        var generator = SeededGenerator(seed: 42)
        // The stun pool is the smallest, so it is the easiest to make stutter.
        var previous = voice.line(for: .stunned, using: &generator)
        for _ in 0..<200 {
            let next = voice.line(for: .stunned, using: &generator)
            #expect(next != previous)
            #expect(TeemoSpeech.stunnedLines.contains(next))
            previous = next
        }
    }

    @Test("once Teemo has left, a line comes from the edge he left by, pointing after him")
    func anchorFallsBackToExitPosition() {
        var state = GameState()
        let exit = SpeechOrigin(anchor: GamePoint(x: 1_800, y: 500), tail: .right)
        let mushroom = GamePoint(x: 300, y: 300)

        // While he is on the field, Teemo speaks for himself, from under the bubble.
        state.teemo = TeemoEntity(position: GamePoint(x: 400, y: 400))
        state.lastExit = exit
        #expect(state.speechOrigin(fallback: mushroom) == SpeechOrigin(anchor: GamePoint(x: 400, y: 400), tail: .bottom))

        // Once gone, his mushrooms still talk — from where he walked out, not from the trap.
        state.teemo = nil
        #expect(state.speechOrigin(fallback: mushroom) == exit)

        // Before he has ever visited there is nothing to fall back to but the caller's point.
        state.lastExit = nil
        #expect(state.speechOrigin(fallback: mushroom) == SpeechOrigin(anchor: mushroom, tail: .bottom))
    }

    @Test("a side tail comes back down once Teemo is on screen again")
    func tailReturnsToBottomWhenTeemoReturns() {
        var state = GameState()
        state.lastExit = SpeechOrigin(anchor: GamePoint(x: 1_800, y: 500), tail: .right)
        state.say(.mushroomTriggered, at: 0, from: state.speechOrigin(fallback: GamePoint(x: 300, y: 300)))
        #expect(state.speech?.tail == .right)

        state.teemo = TeemoEntity(position: GamePoint(x: 700, y: 400))
        state.refreshSpeech(at: 0.5)
        #expect(state.speech?.tail == .bottom)
        #expect(state.speech?.anchor == GamePoint(x: 700, y: 400))
    }

    @Test("the tail follows Teemo while he walks, and holds still once he is gone")
    func anchorTracksTeemo() {
        var state = GameState()
        state.teemo = TeemoEntity(position: GamePoint(x: 10, y: 10))
        state.say(.moving, at: 0, from: SpeechOrigin(anchor: GamePoint(x: 10, y: 10)))

        state.teemo?.position = GamePoint(x: 60, y: 40)
        state.refreshSpeech(at: 0.5)
        #expect(state.speech?.anchor == GamePoint(x: 60, y: 40))

        // A stun line outlives Teemo, so it must keep the position he was struck at.
        state.teemo = nil
        state.refreshSpeech(at: 1.0)
        #expect(state.speech?.anchor == GamePoint(x: 60, y: 40))
    }
}
