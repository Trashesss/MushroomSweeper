@preconcurrency import AppKit
import MushroomSweeperCore

@MainActor
final class GameEngine {
    private struct TeemoRun {
        var points: [GamePoint]
        var index: Int
        var from: GamePoint
        var startedAt: TimeInterval
        var duration: TimeInterval
        var castEndsAt: TimeInterval?
    }

    private struct DestroyEffect {
        var ward: ControlWardEntity
        var expiresAt: TimeInterval
    }

    /// Teemo talks on roughly half his legs: constant chatter turns into noise on a desktop.
    private static let movingChatterChance = 0.55

    private let cursorService: CursorSuppressionService
    private let overlays: OverlayCoordinator
    private var state = GameState()
    private var cursor = GamePoint(x: 0, y: 0)
    private var timer: Timer?
    private var globalClickMonitor: Any?
    private var spawnDeadline: TimeInterval = 0
    private var teemoRun: TeemoRun?
    private var destroyEffects: [DestroyEffect] = []

    var onStatusChanged: ((String) -> Void)?

    init(cursorService: CursorSuppressionService, overlays: OverlayCoordinator) {
        self.cursorService = cursorService
        self.overlays = overlays
    }

    func start() {
        cursor = Self.point(NSEvent.mouseLocation)
        if ProcessInfo.processInfo.environment["MUSHROOMSWEEPER_DEMO"] == "1" {
            spawnDeadline = Self.now
            if let screen = NSScreen.main {
                _ = state.placeWard(at: GamePoint(x: screen.frame.midX + 240, y: screen.frame.midY))
            }
        } else {
            spawnDeadline = Self.now + .random(in: 30...60)
        }
        // `.common`, not the default mode: a scheduled timer stalls for as long as a menu is
        // tracking or a window is resizing, which freezes Teemo mid-stride.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            let location = NSEvent.mouseLocation
            DispatchQueue.main.async { self?.handleClick(at: Self.point(location)) }
        }
        publish()
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        globalClickMonitor = nil
    }

    func equip(_ equipment: Equipment) {
        state.equipped = equipment
        publishStatus()
        publish()
    }

    func spawnTeemoNow() {
        guard state.teemo == nil else { return }
        spawnTeemo()
    }

    var statusText: String {
        "장착: \(state.equipped.rawValue) · 와드 \(state.wardInventory) · 렌즈 \(state.lens.charges)/2 · 버섯 \(state.mushrooms.count)"
    }

    private func tick() {
        let now = Self.now
        let previousCursor = cursor
        cursor = Self.point(NSEvent.mouseLocation)
        state.lens.refresh(at: now)
        state.refreshSpeech(at: now)
        destroyEffects.removeAll { $0.expiresAt <= now }
        if state.removeVanishedMushrooms(at: now) { publishStatus() }
        if state.teemo == nil, now >= spawnDeadline { spawnTeemo() }
        advanceTeemo(at: now)
        triggerMushroomIfNeeded(at: now)
        // This app sits in the menu bar for hours, so an idle tick must cost nothing. Placed
        // wards keep themselves on screen without a frame; only the cursor-tracking icon and
        // anything animating need one.
        if cursor != previousCursor || !isIdle(at: now) { publish() }
    }

    private func isIdle(at now: TimeInterval) -> Bool {
        state.teemo == nil
            && state.mushrooms.isEmpty
            && destroyEffects.isEmpty
            && state.selectedWardID == nil
            && !state.lens.isActive(at: now)
            // A bubble fades, and a line can outlive Teemo, so it needs frames of its own.
            && state.speech?.isVisible(at: now) != true
    }

    private func spawnTeemo() {
        guard let screen = NSScreen.screens.randomElement() else { return }
        let frame = screen.visibleFrame.insetBy(dx: 100, dy: 100)
        let count = Int.random(in: 3...7)
        var points: [GamePoint] = []
        for _ in 0..<count {
            for _ in 0..<30 {
                let candidate = GamePoint(x: .random(in: frame.minX...frame.maxX), y: .random(in: frame.minY...frame.maxY))
                if points.allSatisfy({ $0.distance(to: candidate) >= 100 }) && state.mushrooms.allSatisfy({ $0.position.distance(to: candidate) >= 80 }) {
                    points.append(candidate); break
                }
            }
        }
        guard !points.isEmpty else { spawnDeadline = Self.now + 30; return }
        let isDemo = ProcessInfo.processInfo.environment["MUSHROOMSWEEPER_DEMO"] == "1"
        if isDemo { points[0] = GamePoint(x: screen.frame.midX, y: screen.frame.midY) }
        let start = isDemo
            ? GamePoint(x: points[0].x - 300, y: points[0].y)
            : GamePoint(x: screen.frame.minX - 90, y: points[0].y)
        state.teemo = TeemoEntity(
            position: start,
            headingRadians: TeemoMotion.heading(from: start, to: points[0])
        )
        teemoRun = TeemoRun(
            points: points,
            index: 0,
            from: start,
            startedAt: Self.now,
            duration: TeemoMotion.duration(from: start, to: points[0])
        )
        state.say(.spawn, at: Self.now, from: SpeechOrigin(anchor: start))
        publishStatus()
    }

    private func advanceTeemo(at now: TimeInterval) {
        guard var run = teemoRun, var teemo = state.teemo else { return }

        if let castEndsAt = run.castEndsAt {
            guard now >= castEndsAt else { return }
            let planted = run.points[run.index]
            run.castEndsAt = nil
            run.index += 1
            run.from = planted
            run.startedAt = now
            run.duration = TeemoMotion.duration(from: planted, to: target(of: run))
            teemoRun = run
            teemo.isCasting = false
            state.teemo = teemo
            // A fresh leg is the natural place for a line: either Teemo is heading off, or he
            // has more ground to cover and might chat about it.
            if run.index >= run.points.count {
                state.say(.exit, at: now, from: SpeechOrigin(anchor: planted))
            } else if Double.random(in: 0...1) < Self.movingChatterChance {
                state.say(.moving, at: now, from: SpeechOrigin(anchor: planted))
            }
            return
        }

        let target = target(of: run)
        let progress = run.duration > 0 ? min(1, (now - run.startedAt) / run.duration) : 1
        teemo.headingRadians = TeemoMotion.heading(from: run.from, to: target)
        teemo.position = TeemoMotion.position(from: run.from, to: target, elapsed: now - run.startedAt)
        state.teemo = teemo
        guard progress >= 1 else { return }

        guard run.index < run.points.count else {
            state.lastExit = Self.exitOrigin(of: target)
            state.teemo = nil
            teemoRun = nil
            spawnDeadline = now + .random(in: 120...300)
            publishStatus()
            return
        }

        _ = state.plantMushroom(at: target, now: now)
        state.say(.plantMushroom, at: now, from: SpeechOrigin(anchor: target))
        run.castEndsAt = now + TeemoMotion.castDuration
        teemoRun = run
        teemo.isCasting = true
        state.teemo = teemo
    }

    private func target(of run: TeemoRun) -> GamePoint {
        run.index < run.points.count ? run.points[run.index] : exitTarget(from: run.from)
    }

    private func exitTarget(from point: GamePoint) -> GamePoint {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: point.x, y: point.y)) }) {
            return GamePoint(x: screen.frame.maxX + 100, y: point.y)
        }
        return GamePoint(x: point.x + 300, y: point.y)
    }

    /// `exitTarget` deliberately overshoots past the screen so Teemo walks fully out of frame.
    /// A bubble anchored out there would never be drawn, so it is pulled back to the edge he
    /// crossed, and its tail is turned to point after him rather than down at empty desktop.
    private static func exitOrigin(of point: GamePoint) -> SpeechOrigin {
        let host = NSScreen.screens.min {
            abs($0.frame.midY - point.y) < abs($1.frame.midY - point.y)
        }
        guard let frame = host?.frame else { return SpeechOrigin(anchor: point) }
        // Just inside the edge: the anchor has to be on screen for the bubble to be drawn at all.
        let inset: CGFloat = 6
        let leftwards = point.x < frame.midX
        return SpeechOrigin(
            anchor: GamePoint(
                x: leftwards ? frame.minX + inset : frame.maxX - inset,
                y: min(max(point.y, frame.minY + inset), frame.maxY - inset)
            ),
            tail: leftwards ? .left : .right
        )
    }

    private func triggerMushroomIfNeeded(at now: TimeInterval) {
        guard let mushroom = state.triggeredMushroom(cursor: cursor, now: now) else { return }
        if cursorService.suppressForTwoSeconds() {
            state.retireMushroom(mushroom.id, at: now)
            state.say(.mushroomTriggered, at: now, from: state.speechOrigin(fallback: mushroom.position))
            onStatusChanged?("버섯 발동! 실제 커서가 2초간 정지합니다")
        }
    }

    private func handleClick(at point: GamePoint) {
        let now = Self.now
        if let selectedID = state.selectedWardID,
           let selected = state.wards.first(where: { $0.id == selectedID }),
           selected.position.distance(to: GamePoint(x: point.x - 44, y: point.y - 44)) <= 24 {
            if let removed = state.removeSelectedWard() {
                destroyEffects.append(DestroyEffect(ward: removed, expiresAt: now + 0.9))
                onStatusChanged?("제어 와드를 제거했습니다")
            }
            publish(); return
        }
        // Checked before wards: a mushroom's hitbox is the tighter of the two.
        if let mushroom = state.revealedMushroom(at: point, now: now) {
            state.retireMushroom(mushroom.id, at: now)
            onStatusChanged?("버섯을 제거했습니다")
            publish(); return
        }
        if let ward = state.wards.min(by: { $0.position.distance(to: point) < $1.position.distance(to: point) }),
           ward.position.distance(to: point) <= 48 {
            state.selectedWardID = ward.id
            onStatusChanged?("제어 와드 탐지 범위 · × 버튼 표시")
            publish(); return
        }

        switch state.equipped {
        case .controlWard:
            if state.placeWard(at: point) != nil { onStatusChanged?("제어 와드 설치 · 남은 수량 \(state.wardInventory)") }
            else { onStatusChanged?("제어 와드가 없습니다") }
        case .oracleLens:
            if state.lens.activate(at: now) { onStatusChanged?("예언자의 렌즈 10초 발동 · 충전 \(state.lens.charges)/2") }
            else { onStatusChanged?("렌즈 사용 불가 · 활성 중이거나 충전 대기") }
        case .hammer:
            if let teemo = state.teemo, teemo.position.distance(to: point) <= 85 {
                state.teemo?.isStunned = true
                state.teemo?.isCasting = false
                teemoRun = nil
                state.say(.stunned, at: now, from: SpeechOrigin(anchor: teemo.position))
                onStatusChanged?("뿅! 티모가 기절했습니다 ㅋㅋ")
                DispatchQueue.main.asyncAfter(deadline: .now() + TeemoMotion.stunDuration) { [weak self] in
                    guard let self, var teemo = self.state.teemo, teemo.isStunned else { return }
                    // Walk off rather than blink out. An empty point list makes `advanceTeemo`
                    // head straight for the exit target, the same retreat he takes once every
                    // mushroom is planted, and that path clears him and re-arms the spawn timer.
                    teemo.isStunned = false
                    self.state.teemo = teemo
                    let from = teemo.position
                    self.teemoRun = TeemoRun(
                        points: [],
                        index: 0,
                        from: from,
                        startedAt: Self.now,
                        duration: TeemoMotion.duration(from: from, to: self.exitTarget(from: from))
                    )
                    self.publish()
                }
            }
        }
        publishStatus()
        publish()
    }

    private func publish() {
        overlays.render(GameRenderSnapshot(
            state: state,
            cursor: cursor,
            now: Self.now,
            destroyedWards: destroyEffects.map { ($0.ward.id, $0.ward.position) }
        ))
    }

    private func publishStatus() { onStatusChanged?(statusText) }
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private static func point(_ point: CGPoint) -> GamePoint { GamePoint(x: point.x, y: point.y) }
}
