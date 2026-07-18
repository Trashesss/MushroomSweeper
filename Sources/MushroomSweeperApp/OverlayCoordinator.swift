@preconcurrency import AppKit
import MushroomSweeperCore

struct GameRenderSnapshot {
    var state: GameState
    var cursor: GamePoint
    var now: TimeInterval
    var destroyedWards: [(id: UUID, position: GamePoint)] = []
}

@MainActor
final class OverlayCoordinator {
    private var panels: [NSPanel] = []
    private var snapshot = GameRenderSnapshot(state: GameState(), cursor: .init(x: 0, y: 0), now: 0)
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.reconcileScreens() } }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func show() { reconcileScreens() }

    func render(_ snapshot: GameRenderSnapshot) {
        self.snapshot = snapshot
        panels.compactMap { $0.contentView as? GameOverlayView }.forEach { $0.render(snapshot) }
    }

    func close() {
        panels.forEach { $0.close() }
        panels.removeAll()
    }

    private func reconcileScreens() {
        close()
        panels = NSScreen.screens.map(makePanel)
        panels.forEach { $0.orderFrontRegardless() }
        render(snapshot)
    }

    private func makePanel(for screen: NSScreen) -> NSPanel {
        let panel = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = GameOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size), screenFrame: screen.frame)
        return panel
    }
}

@MainActor
final class GameOverlayView: NSView {
    private static let teemoSize: CGFloat = 210
    private static let wardSize = CGSize(width: 176, height: 200)
    /// The equipped item's icon, parked clear of the arrow's lower-right tip.
    private static let cursorIconSize: CGFloat = 26

    /// The overhead camera renders the cap centred and 52pt across inside this frame, which is
    /// the circle `MushroomEntity.triggerRadius` fires on. Keep the two in step.
    private static let mushroomSize: CGFloat = 144

    private static let lensRadius: CGFloat = 230
    private static let lensLineWidth: CGFloat = 5
    private static let wardRadius: CGFloat = 180
    private static let wardLineWidth: CGFloat = 4

    /// Characters read as standing on the desktop plane; a planted mushroom is something the
    /// player looks down on. Each tilt gets one layer, so both framings survive the merge.
    private static let standingTilt: CGFloat = 30 * .pi / 180
    private static let overheadTilt: CGFloat = 62 * .pi / 180

    /// Teemo is a singleton in the model rather than an identified entity.
    private static let teemoMovingKey = "teemo-moving"
    private static let teemoStunnedKey = "teemo-stunned"
    private static func wardKey(_ id: UUID) -> String { "ward-\(id)" }
    private static func destroyKey(_ id: UUID) -> String { "destroy-\(id)" }
    private static func mushroomKey(_ id: UUID) -> String { "mushroom-\(id)" }

    private let screenFrame: CGRect
    private var snapshot = GameRenderSnapshot(state: GameState(), cursor: .init(x: 0, y: 0), now: 0)
    private var drawnLastFrame: [CGRect] = []
    private let overheadLayer: EntityLayer
    private let standingLayer: EntityLayer
    private var wasStunned = false
    private let controlWardImage = Bundle.module.url(forResource: "ControlWard", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    private let oracleLensImage = Bundle.module.url(forResource: "OracleLens", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    private let hammerImage = Bundle.module.url(forResource: "Hammer", withExtension: "png").flatMap(NSImage.init(contentsOf:))

    init(frame: CGRect, screenFrame: CGRect) {
        self.screenFrame = screenFrame
        let bounds = CGRect(origin: .zero, size: frame.size)
        overheadLayer = EntityLayer(frame: bounds, tilt: Self.overheadTilt)
        standingLayer = EntityLayer(frame: bounds, tilt: Self.standingTilt)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // Mushrooms sit on the desktop plane, so they draw beneath anything standing on it.
        addSubview(overheadLayer)
        addSubview(standingLayer)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { false }

    func render(_ snapshot: GameRenderSnapshot) {
        self.snapshot = snapshot
        // Teemo, wards and destroy effects share the standing layer, so their keys are collected
        // and swept together; sweeping per kind would drop the other kinds' entities.
        var standingKeys: Set<String> = []
        reconcileTeemo(into: &standingKeys)
        reconcileWards(into: &standingKeys)
        reconcileDestroyEffects(into: &standingKeys)
        standingLayer.retain(only: standingKeys)
        reconcileMushrooms()
        invalidateDrawnRegions()
    }

    /// This view is the full screen, so `needsDisplay` would rerasterise a screen-sized backing
    /// store 30 times a second to repaint two rings and a 26pt icon. Only what `draw(_:)` painted
    /// last frame and paints this one is actually stale.
    private func invalidateDrawnRegions() {
        let regions = drawnRegions()
        for rect in drawnLastFrame + regions { setNeedsDisplay(rect) }
        drawnLastFrame = regions
    }

    private func drawnRegions() -> [CGRect] {
        var regions: [CGRect] = []
        if let center = lensRingCenter {
            regions.append(Self.ringRect(center: center, radius: Self.lensRadius, lineWidth: Self.lensLineWidth))
        }
        if let center = selectedWardCenter {
            regions.append(Self.ringRect(center: center, radius: Self.wardRadius, lineWidth: Self.wardLineWidth))
            regions.append(Self.closeButtonRect(at: center))
        }
        if let cursor = equipmentIconCursor {
            regions.append(Self.cursorIconRect(at: cursor))
        }
        if let layout = speechBubbleLayout {
            regions.append(layout.boundingRect)
        }
        return regions
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawDetectionRanges()
        drawEquipmentGhost()
        drawSpeechBubble()
    }

    /// Teemo's frame is footed at his position, so his head sits well up inside it. The tail is
    /// parked just clear of the cap rather than floating off above him.
    private static let speechAnchorHeight: CGFloat = 112

    private var speechBubbleLayout: SpeechBubbleLayout? {
        // No margin, unlike the rings: the bubble is clamped to whichever screen draws it, so a
        // margin would let two screens each draw their own clamped copy near a shared edge.
        guard let speech = snapshot.state.speech,
              speech.isVisible(at: snapshot.now),
              contains(speech.anchor)
        else { return nil }
        let anchor = local(speech.anchor)
        // Only a bottom tail reaches up past Teemo's feet to his head; a side tail is already
        // level with him, pointing off the screen edge he left by.
        let lift = speech.tail == .bottom ? Self.speechAnchorHeight : Self.teemoSize * 0.3
        return SpeechBubbleLayout(
            text: speech.text,
            anchor: CGPoint(x: anchor.x, y: anchor.y + lift),
            tail: speech.tail,
            bounds: bounds
        )
    }

    private func drawSpeechBubble() {
        guard let speech = snapshot.state.speech, let layout = speechBubbleLayout else { return }
        layout.draw(alpha: CGFloat(speech.opacity(at: snapshot.now)))
    }

    private func local(_ point: GamePoint) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
    }

    private func contains(_ point: GamePoint, margin: CGFloat = 0) -> Bool {
        screenFrame.insetBy(dx: -margin, dy: -margin).contains(CGPoint(x: point.x, y: point.y))
    }

    private func reconcileMushrooms() {
        let visible = snapshot.state.mushrooms.filter { contains($0.position, margin: Self.mushroomSize) }
        overheadLayer.retain(only: Set(visible.map { Self.mushroomKey($0.id) }))
        for mushroom in visible {
            guard let entity = overheadLayer.entity(Self.mushroomKey(mushroom.id), resource: "teemo_mushroom") else { continue }
            // Centred, not footed like the standing models: the overhead cap is the hitbox.
            entity.place(center: local(mushroom.position), size: Self.mushroomSize, in: overheadLayer)
            // Hidden rather than removed: a mushroom the lens re-reveals must not replay `Spawn`.
            entity.isHidden = !snapshot.state.isMushroomRevealed(mushroom, cursor: snapshot.cursor, now: snapshot.now)
            entity.opacity = Self.mushroomAlpha(mushroom, now: snapshot.now)
        }
    }

    private static func mushroomAlpha(_ mushroom: MushroomEntity, now: TimeInterval) -> CGFloat {
        if let fade = mushroom.fadeProgress(at: now) { return CGFloat(1 - fade) }
        if !mushroom.isActive(at: now) { return 1 }
        return 0.78
    }

    /// Where `draw(_:)` paints, in view space — `nil` when that element is not on this screen.
    /// `drawnRegions()` turns these into the rects it invalidates, so the two stay in step.
    private var lensRingCenter: CGPoint? {
        guard snapshot.state.lens.isActive(at: snapshot.now), contains(snapshot.cursor, margin: Self.lensRadius) else { return nil }
        return local(snapshot.cursor)
    }

    private var selectedWardCenter: CGPoint? {
        guard let selected = snapshot.state.selectedWardID,
              let ward = snapshot.state.wards.first(where: { $0.id == selected }),
              contains(ward.position, margin: Self.wardRadius) else { return nil }
        return local(ward.position)
    }

    private var equipmentIconCursor: CGPoint? {
        guard contains(snapshot.cursor, margin: 60) else { return nil }
        return local(snapshot.cursor)
    }

    private static func ringRect(center: CGPoint, radius: CGFloat, lineWidth: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            .insetBy(dx: -lineWidth, dy: -lineWidth)
    }

    private static func closeButtonRect(at p: CGPoint) -> CGRect {
        CGRect(x: p.x + 30, y: p.y + 30, width: 28, height: 28)
    }

    private static func cursorIconRect(at p: CGPoint) -> CGRect {
        CGRect(x: p.x + 16, y: p.y - cursorIconSize - 4, width: cursorIconSize, height: cursorIconSize)
    }

    private func drawDetectionRanges() {
        if let center = lensRingCenter {
            drawRing(center: center, radius: Self.lensRadius, color: NSColor.systemRed.withAlphaComponent(0.42), lineWidth: Self.lensLineWidth)
        }
        if let p = selectedWardCenter {
            drawRing(center: p, radius: Self.wardRadius, color: NSColor.systemPink.withAlphaComponent(0.3), lineWidth: Self.wardLineWidth)
            let xRect = Self.closeButtonRect(at: p)
            NSColor.systemRed.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: xRect).fill()
            let text = NSAttributedString(string: "×", attributes: [
                .font: NSFont.boldSystemFont(ofSize: 23), .foregroundColor: NSColor.white
            ])
            text.draw(at: CGPoint(x: xRect.minX + 6, y: xRect.minY + 1))
        }
    }

    private func drawRing(center: CGPoint, radius: CGFloat, color: NSColor, lineWidth: CGFloat) {
        color.setStroke()
        let path = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        path.lineWidth = lineWidth
        path.setLineDash([12, 8], count: 2, phase: 0)
        path.stroke()
    }

    private func drawEquipmentGhost() {
        guard let p = equipmentIconCursor else { return }
        switch snapshot.state.equipped {
        case .controlWard:
            drawCursorIcon(controlWardImage, at: p)
        case .oracleLens:
            drawCursorIcon(oracleLensImage, at: p)
        case .hammer:
            drawCursorIcon(hammerImage, at: p)
        }
    }

    private func drawCursorIcon(_ image: NSImage?, at p: CGPoint) {
        guard let image else { return }
        image.draw(
            in: Self.cursorIconRect(at: p),
            from: .zero,
            operation: .sourceOver,
            fraction: 0.85
        )
    }

    /// Moving and stunned are separate models, so a hammer hit means swapping between them.
    ///
    /// Both stay resident and only their visibility is toggled: building either one costs
    /// 200-360ms of main-thread work, which would land exactly on the hit and consume a third of
    /// the 0.93s stun window, blanking Teemo until it finished.
    private func reconcileTeemo(into keys: inout Set<String>) {
        keys.insert(Self.teemoMovingKey)
        keys.insert(Self.teemoStunnedKey)
        let moving = standingLayer.entity(Self.teemoMovingKey, resource: "teemo_moving")
        let stunned = standingLayer.entity(Self.teemoStunnedKey, resource: "teemo_stunned")

        guard let teemo = snapshot.state.teemo, contains(teemo.position, margin: Self.teemoSize) else {
            for model in [moving, stunned] {
                model?.isHidden = true
                model?.setAnimationPaused(true)
            }
            wasStunned = false
            return
        }

        let shown = teemo.isStunned ? stunned : moving
        let hidden = teemo.isStunned ? moving : stunned
        hidden?.isHidden = true
        hidden?.setAnimationPaused(true)

        guard let entity = shown else { return }
        let size = Self.teemoSize
        let p = local(teemo.position)
        // Position before revealing, so a model built this frame never shows at the scene origin.
        // The old frame was footed at `p.y - size * 0.23`, putting the model centre 0.27 above it.
        entity.place(center: CGPoint(x: p.x, y: p.y + size * 0.27), size: size, in: standingLayer)
        entity.isHidden = false
        entity.setAnimationPaused(false)
        // The stun clip has been looping unseen, so start it from the top on the hit itself.
        if teemo.isStunned, !wasStunned { entity.replayCurrentAnimation() }
        wasStunned = teemo.isStunned

        entity.setHeading(teemo.headingRadians)
        if !teemo.isStunned {
            entity.setAnimation(teemo.isCasting ? "Spell4_0" : "Run_Base", repeats: !teemo.isCasting)
        }
    }

    private func reconcileWards(into keys: inout Set<String>) {
        let visible = snapshot.state.wards.filter { contains($0.position, margin: Self.wardSize.height) }
        for ward in visible {
            let key = Self.wardKey(ward.id)
            guard let entity = standingLayer.entity(key, resource: "vision_ward_spawned") else { continue }
            keys.insert(key)
            let p = local(ward.position)
            let size = Self.wardSize.height
            // The old frame was footed at `p.y - size * 0.3`, putting the centre 0.2 above it.
            entity.place(center: CGPoint(x: p.x, y: p.y + size * 0.2), size: size, in: standingLayer)
            entity.isHidden = false
        }
    }

    private func reconcileDestroyEffects(into keys: inout Set<String>) {
        for effect in snapshot.destroyedWards where contains(effect.position, margin: Self.wardSize.height) {
            let key = Self.destroyKey(effect.id)
            guard let entity = standingLayer.entity(key, resource: "vision_ward_destroy") else { continue }
            keys.insert(key)
            let p = local(effect.position)
            let size = Self.wardSize.height
            entity.place(center: CGPoint(x: p.x, y: p.y + size * 0.2), size: size, in: standingLayer)
            entity.isHidden = false
        }
    }
}
