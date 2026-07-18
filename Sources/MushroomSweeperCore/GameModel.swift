import Foundation

public struct GamePoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: GamePoint) -> Double {
        hypot(x - other.x, y - other.y)
    }
}

public enum TeemoMotion {
    public static let speed: Double = 180

    /// Matches the `Spell4_0` clip in `teemo_moving.glb`; Teemo holds position for its duration.
    public static let castDuration: TimeInterval = 0.47

    /// Matches the `Stunned` clip in `teemo_stunned.glb`; Teemo leaves once it finishes.
    public static let stunDuration: TimeInterval = 0.93

    public static func duration(from: GamePoint, to: GamePoint, speed: Double = speed) -> TimeInterval {
        guard speed > 0 else { return 0 }
        return from.distance(to: to) / speed
    }

    public static func position(from: GamePoint, to: GamePoint, elapsed: TimeInterval, speed: Double = speed) -> GamePoint {
        let duration = duration(from: from, to: to, speed: speed)
        guard duration > 0 else { return to }
        let progress = min(1, max(0, elapsed / duration))
        return GamePoint(
            x: from.x + (to.x - from.x) * progress,
            y: from.y + (to.y - from.y) * progress
        )
    }

    public static func heading(from: GamePoint, to: GamePoint) -> Double {
        atan2(to.x - from.x, -(to.y - from.y))
    }
}

public enum Equipment: String, CaseIterable, Sendable {
    case controlWard = "제어 와드"
    case oracleLens = "예언자의 렌즈"
    case hammer = "뿅망치"
}

public struct MushroomEntity: Identifiable, Equatable, Sendable {
    /// Delay before a planted mushroom arms and goes stealthy.
    public static let armingDelay: TimeInterval = 2
    /// How long a mushroom stays planted before it starts to vanish.
    public static let lifetime: TimeInterval = 300
    /// The dissolve that shows the player a mushroom is leaving.
    public static let fadeDuration: TimeInterval = 1.2
    /// Half the mushroom's on-screen footprint: it fires exactly where the cap is drawn.
    public static let triggerRadius: Double = 26

    public let id: UUID
    public var position: GamePoint
    public let plantedAt: TimeInterval
    /// When the mushroom was spent — stomped or cleared away — and so began to leave.
    public var retiredAt: TimeInterval?

    public init(id: UUID = UUID(), position: GamePoint, plantedAt: TimeInterval) {
        self.id = id
        self.position = position
        self.plantedAt = plantedAt
    }

    /// Whichever comes first: being spent, or outliving `lifetime`.
    public var fadeStartsAt: TimeInterval { min(retiredAt ?? .greatestFiniteMagnitude, plantedAt + Self.lifetime) }
    public var vanishesAt: TimeInterval { fadeStartsAt + Self.fadeDuration }

    public func isActive(at now: TimeInterval) -> Bool { now >= plantedAt + Self.armingDelay }
    public func hasVanished(at now: TimeInterval) -> Bool { now >= vanishesAt }

    /// 0 when the mushroom starts dissolving and 1 once it is gone; nil while it is still planted.
    public func fadeProgress(at now: TimeInterval) -> Double? {
        guard now >= fadeStartsAt else { return nil }
        return min(1, (now - fadeStartsAt) / Self.fadeDuration)
    }

    /// A mushroom fires once: stomping it spends it, and it leaves rather than rearming.
    public func canTrigger(at now: TimeInterval) -> Bool {
        isActive(at: now) && retiredAt == nil && fadeProgress(at: now) == nil
    }

    public func covers(_ point: GamePoint) -> Bool {
        position.distance(to: point) <= Self.triggerRadius
    }
}

public struct ControlWardEntity: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var position: GamePoint

    public init(id: UUID = UUID(), position: GamePoint) {
        self.id = id
        self.position = position
    }
}

public struct TeemoEntity: Equatable, Sendable {
    public var position: GamePoint
    public var isStunned: Bool
    public var isCasting: Bool
    public var headingRadians: Double

    public init(position: GamePoint, isStunned: Bool = false, isCasting: Bool = false, headingRadians: Double = 0) {
        self.position = position
        self.isStunned = isStunned
        self.isCasting = isCasting
        self.headingRadians = headingRadians
    }
}

public struct LensState: Equatable, Sendable {
    public private(set) var charges = 2
    public private(set) var activeUntil: TimeInterval?
    private var rechargeDeadlines: [TimeInterval] = []

    public init() {}

    public mutating func refresh(at now: TimeInterval) {
        let restored = rechargeDeadlines.filter { $0 <= now }.count
        rechargeDeadlines.removeAll { $0 <= now }
        charges = min(2, charges + restored)
        if let activeUntil, activeUntil <= now { self.activeUntil = nil }
    }

    @discardableResult
    public mutating func activate(at now: TimeInterval) -> Bool {
        refresh(at: now)
        guard charges > 0, activeUntil == nil else { return false }
        charges -= 1
        activeUntil = now + 10
        rechargeDeadlines.append(now + 60)
        return true
    }

    public func isActive(at now: TimeInterval) -> Bool {
        guard let activeUntil else { return false }
        return now < activeUntil
    }
}

public struct GameState: Sendable {
    public var equipped: Equipment = .controlWard
    public var wardInventory = 5
    public var lens = LensState()
    public var teemo: TeemoEntity?
    public var mushrooms: [MushroomEntity] = []
    public var wards: [ControlWardEntity] = []
    public var selectedWardID: UUID?
    public var speech: SpeechBubble?
    /// The edge Teemo was last seen leaving by. His mushrooms outlive his visit by minutes, so
    /// when one goes off he is usually gone — the gloating line belongs where he walked out,
    /// pointing after him off the side of the screen.
    public var lastExit: SpeechOrigin?
    private var voice = TeemoVoice()

    public init() {}

    /// Where a line Teemo speaks should come from: himself if he is still around, otherwise the
    /// edge he left by, and only failing both the fallback the caller supplies.
    public func speechOrigin(fallback: GamePoint) -> SpeechOrigin {
        if let teemo { return SpeechOrigin(anchor: teemo.position, tail: .bottom) }
        if let lastExit { return lastExit }
        return SpeechOrigin(anchor: fallback, tail: .bottom)
    }

    /// Starts a line for `cue`. A line already on screen is only interrupted by something at
    /// least as important, so idle chatter never talks over a mushroom going off.
    @discardableResult
    public mutating func say<G: RandomNumberGenerator>(
        _ cue: SpeechCue,
        at now: TimeInterval,
        from origin: SpeechOrigin,
        using generator: inout G
    ) -> Bool {
        if let current = speech, current.isVisible(at: now), cue.priority < current.cue.priority { return false }
        let text = voice.line(for: cue, using: &generator)
        guard !text.isEmpty else { return false }
        speech = SpeechBubble(
            text: text,
            cue: cue,
            startedAt: now,
            duration: TeemoSpeech.duration(for: text),
            anchor: origin.anchor,
            tail: origin.tail
        )
        return true
    }

    @discardableResult
    public mutating func say(_ cue: SpeechCue, at now: TimeInterval, from origin: SpeechOrigin) -> Bool {
        var generator = SystemRandomNumberGenerator()
        return say(cue, at: now, from: origin, using: &generator)
    }

    /// Keeps the tail on Teemo while he walks, and clears the bubble once its line is done.
    public mutating func refreshSpeech(at now: TimeInterval) {
        guard let current = speech else { return }
        guard current.isVisible(at: now) else { speech = nil; return }
        // He is back under the bubble, so a tail left pointing off screen must come back down.
        if let teemo {
            speech?.anchor = teemo.position
            speech?.tail = .bottom
        }
    }

    @discardableResult
    public mutating func plantMushroom(at point: GamePoint, now: TimeInterval, minimumSpacing: Double = 72) -> Bool {
        guard mushrooms.allSatisfy({ $0.position.distance(to: point) >= minimumSpacing }) else { return false }
        mushrooms.append(MushroomEntity(position: point, plantedAt: now))
        return true
    }

    @discardableResult
    public mutating func placeWard(at point: GamePoint) -> UUID? {
        guard wardInventory > 0 else { return nil }
        wardInventory -= 1
        let ward = ControlWardEntity(position: point)
        wards.append(ward)
        selectedWardID = ward.id
        return ward.id
    }

    @discardableResult
    public mutating func removeSelectedWard() -> ControlWardEntity? {
        guard let selectedWardID, let index = wards.firstIndex(where: { $0.id == selectedWardID }) else { return nil }
        self.selectedWardID = nil
        return wards.remove(at: index)
    }

    /// Spends a mushroom: it breaks stealth and dissolves instead of staying armed.
    @discardableResult
    public mutating func retireMushroom(_ id: UUID, at now: TimeInterval) -> Bool {
        guard let index = mushrooms.firstIndex(where: { $0.id == id && $0.retiredAt == nil }) else { return false }
        mushrooms[index].retiredAt = now
        return true
    }

    /// The mushroom the cursor sets off. A revealed mushroom is spared: the player can see it,
    /// so it is theirs to walk onto and clear away rather than a trap that still bites.
    public func triggeredMushroom(cursor: GamePoint, now: TimeInterval) -> MushroomEntity? {
        mushrooms.first {
            $0.canTrigger(at: now) && $0.covers(cursor) && !isMushroomRevealed($0, cursor: cursor, now: now)
        }
    }

    /// The mushroom under a click, only while the player can actually see it there.
    public func revealedMushroom(at point: GamePoint, now: TimeInterval) -> MushroomEntity? {
        mushrooms.first {
            $0.retiredAt == nil && $0.covers(point) && isMushroomRevealed($0, cursor: point, now: now)
        }
    }

    @discardableResult
    public mutating func removeVanishedMushrooms(at now: TimeInterval) -> Bool {
        let before = mushrooms.count
        mushrooms.removeAll { $0.hasVanished(at: now) }
        return mushrooms.count != before
    }

    public func isMushroomRevealed(_ mushroom: MushroomEntity, cursor: GamePoint, now: TimeInterval) -> Bool {
        if !mushroom.isActive(at: now) { return true }
        // Being stomped, cleared away or expiring all break stealth, so the player sees it go.
        if mushroom.fadeProgress(at: now) != nil { return true }
        if wards.contains(where: { $0.position.distance(to: mushroom.position) <= 180 }) { return true }
        return lens.isActive(at: now) && cursor.distance(to: mushroom.position) <= 230
    }
}
