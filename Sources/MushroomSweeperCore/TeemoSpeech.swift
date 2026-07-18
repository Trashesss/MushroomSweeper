import Foundation

/// What Teemo is reacting to. Each cue owns its own pool of lines.
public enum SpeechCue: String, CaseIterable, Sendable {
    /// The first line of a visit, said as Teemo walks on screen.
    case spawn
    /// Idle chatter between mushrooms. Short and long walks share one pool.
    case moving
    case plantMushroom
    case mushroomTriggered
    /// Said on the last leg, as Teemo heads off screen.
    case exit
    case stunned

    /// Decides which cue wins when two land close together: a mushroom going off under the
    /// cursor must not be swallowed by the idle line Teemo happened to start a moment earlier.
    var priority: Int {
        switch self {
        case .moving: 0
        case .spawn, .exit: 1
        case .plantMushroom: 2
        case .mushroomTriggered: 3
        case .stunned: 4
        }
    }
}

public enum TeemoSpeech {
    public static func lines(for cue: SpeechCue) -> [String] {
        switch cue {
        case .spawn: spawnLines
        case .moving: movingLines
        case .plantMushroom: plantLines
        case .mushroomTriggered: triggeredLines
        case .exit: exitLines
        case .stunned: stunnedLines
        }
    }

    static let spawnLines = [
        "고글 확인. 모자 확인. 버섯 확인. 좋아, 출동 준비 완료!",
        "들려? 세상이 나한테 안녕 티모~ 라는데? 하하하핫 안녕 세상아~",
        "정찰대 규칙 제 212항! 옳은 일을 위해 힘을 합쳐 싸운다.",
        "반갑다 대원들! 오늘 지휘관은 나다. 신나게 놀아보자고~",
    ]

    /// The in-game voice line set splits these into short and long walks; this game does not
    /// distinguish walk length, so both sets are drawn from together.
    static let movingLines = [
        "고글을 어디에 뒀더라? 앗, 잠깐! 머리에 쓰고 있네? 하하하하핫...",
        "오늘도 현장에서 멋진 하루를!",
        "모든 길은 밴들 시티로 통하죠.",
        "밴들 정찰대는 모두의 친구랍니다!",
        "밴들 정찰 대원은 언제나 준비되어 있죠.",
        "안녕, 나무야~ 안녕, 돌? 안녕, 풀아~",
        "하아... 자연의 소리란...",
        "기분 좋은 산책만 한 것도 없죠.",
        "낯선 사람은 없어요. 아직 친해지지 못한 것일뿐.",
        "정찰하고, 관찰한다.",
        "문제가 있는 곳엔, 내가 있다고~!",
        "헛, 둘, 셋, 넷!",
        "헛, 둘, 셋, 넷, 둘, 둘, 셋, 넷!",
        "아, 오늘은 왠지 느낌이 좋은걸~",
        "후아~ 넓은 바깥 세상이 최고죠~",
        "정찰 다녀오겠습니다!",
        "규칙 제 154항! 미지의 세상을 두려워하지 말 것!",
        "세상엔 볼거리가 무궁무진하죠.",
        "정찰대의 규율을 깔보지 마시길.",
        "세상은 정말 넓고 탐험할 곳은 무궁무진하다고.",
        "요들은 절대 혼자인 법이 없죠. 저 강이 모두 우리의 친구거든요. 조약돌도 마찬가지고요.",
        "밴들 정찰대는 단순한 호칭이 아니라 삶의 방식이라고!",
        "규칙 제 13항! 하루하루가 곧 모험이다!",
        "모든 걸 각오하지 않았다면 아무 각오도 안 된거다.",
        "하아~ 전 아침을 깨우는 버섯 향기가 제일 좋아요!",
        "나는 밴들 정찰대의 규율을 따르고 요들 종족에 봉사할 것을 굳게 다짐합니다!",
    ]

    static let plantLines = [
        "버섯을 더하면 모든게 완벽해지죠~",
        "여기가 딱 좋겠어!",
        "발 밑 조심해~",
        "이 버섯은 네 이름을 써놨지!",
        "버섯이 버섯할 거래도!",
    ]

    static let triggeredLines = [
        "그거 좀 따가울거야.",
        "제발로 걸려들었네!",
        "그래서 정찰대는 항상 조심한다고!",
        "버섯이 기가 막히지?",
        "그러게 천천히 다녔어야지~",
    ]

    static let exitLines = [
        "지나온 길을 돌아보는게 좋을 때도 있다.",
        "규칙 제 92항에 따르면, 자신을 먼저 돌보지 못하면 다른 누구도 돌볼 수 없다는 말씀!",
        "모험가라면 쉬어야 할 때를 잘 알아야 하는 법!",
        "앗, 금방 다녀올게요. 비상용 마시멜로를 깜빡했거든요~",
        "가서 지침서를 좀 읽어보고 와야겠어.",
        "정찰대 규칙 제 151항! 요들이라면 차원문을 사랑하기 마련~",
    ]

    static let stunnedLines = [
        "정찰대의 정신은... 계속된다...",
        "다시 밴들... 시티로...",
        "아우, 이런...",
    ]

    /// Long lines need longer on screen to be readable, but nothing should outstay a short walk.
    public static func duration(for text: String) -> TimeInterval {
        min(6.0, max(2.5, 1.6 + Double(text.count) * 0.13))
    }
}

/// Which side of the bubble the tail hangs off, and so where the speaker is.
public enum SpeechTail: Sendable, Equatable {
    /// Teemo is on screen, standing under the bubble.
    case bottom
    /// He has walked off past that edge of the screen, so the bubble points after him rather
    /// than down at ground he is no longer standing on.
    case left
    case right
}

/// Where a line is spoken from: the point the tail reaches for, and which way it reaches.
public struct SpeechOrigin: Equatable, Sendable {
    public var anchor: GamePoint
    public var tail: SpeechTail

    public init(anchor: GamePoint, tail: SpeechTail = .bottom) {
        self.anchor = anchor
        self.tail = tail
    }
}

public struct SpeechBubble: Equatable, Sendable {
    public let text: String
    public let cue: SpeechCue
    public let startedAt: TimeInterval
    public let duration: TimeInterval
    /// Where the tail points. Tracks Teemo while he is on screen, and holds the spot he left
    /// from afterwards so a line can still finish on its own terms.
    public var anchor: GamePoint
    public var tail: SpeechTail

    public init(
        text: String,
        cue: SpeechCue,
        startedAt: TimeInterval,
        duration: TimeInterval,
        anchor: GamePoint,
        tail: SpeechTail = .bottom
    ) {
        self.text = text
        self.cue = cue
        self.startedAt = startedAt
        self.duration = duration
        self.anchor = anchor
        self.tail = tail
    }

    public var expiresAt: TimeInterval { startedAt + duration }
    public func isVisible(at now: TimeInterval) -> Bool { now < expiresAt }

    /// Eases the bubble in and back out so lines do not pop.
    public func opacity(at now: TimeInterval) -> Double {
        let fadeIn = 0.12, fadeOut = 0.3
        let elapsed = now - startedAt, remaining = expiresAt - now
        guard elapsed >= 0, remaining > 0 else { return 0 }
        return min(1, min(elapsed / fadeIn, remaining / fadeOut))
    }
}

/// Picks lines, avoiding an immediate repeat of the last line used for a cue.
public struct TeemoVoice: Sendable {
    private var lastLine: [SpeechCue: String] = [:]

    public init() {}

    public mutating func line<G: RandomNumberGenerator>(for cue: SpeechCue, using generator: inout G) -> String {
        let pool = TeemoSpeech.lines(for: cue)
        guard !pool.isEmpty else { return "" }
        // Dropping the previous line keeps a two-line pool alternating rather than stuttering.
        let candidates = pool.count > 1 ? pool.filter { $0 != lastLine[cue] } : pool
        let chosen = candidates.randomElement(using: &generator) ?? pool[0]
        lastLine[cue] = chosen
        return chosen
    }
}
