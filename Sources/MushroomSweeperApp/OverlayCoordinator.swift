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

    private let screenFrame: CGRect
    private var snapshot = GameRenderSnapshot(state: GameState(), cursor: .init(x: 0, y: 0), now: 0)
    private var drawnLastFrame: [CGRect] = []
    private var teemoView: AssetSceneView?
    private var teemoResource: String?
    private var wardViews: [UUID: AssetSceneView] = [:]
    private var destroyViews: [UUID: AssetSceneView] = [:]
    private var mushroomViews: [UUID: AssetSceneView] = [:]
    private let controlWardImage = Bundle.module.url(forResource: "ControlWard", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    private let oracleLensImage = Bundle.module.url(forResource: "OracleLens", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    private let hammerImage = Bundle.module.url(forResource: "Hammer", withExtension: "png").flatMap(NSImage.init(contentsOf:))

    init(frame: CGRect, screenFrame: CGRect) {
        self.screenFrame = screenFrame
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { false }

    func render(_ snapshot: GameRenderSnapshot) {
        self.snapshot = snapshot
        reconcileTeemo()
        reconcileMushrooms()
        reconcileWards()
        reconcileDestroyEffects()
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
        return regions
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawDetectionRanges()
        drawEquipmentGhost()
    }

    private func local(_ point: GamePoint) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
    }

    private func contains(_ point: GamePoint, margin: CGFloat = 0) -> Bool {
        screenFrame.insetBy(dx: -margin, dy: -margin).contains(CGPoint(x: point.x, y: point.y))
    }

    private func reconcileMushrooms() {
        let visible = snapshot.state.mushrooms.filter { contains($0.position, margin: Self.mushroomSize) }
        let visibleIDs = Set(visible.map(\.id))
        for (id, view) in mushroomViews where !visibleIDs.contains(id) { view.removeFromSuperview(); mushroomViews[id] = nil }
        for mushroom in visible {
            let view = mushroomViews[mushroom.id] ?? {
                let created = AssetSceneView(resource: "teemo_mushroom", frame: .zero)
                mushroomViews[mushroom.id] = created; addSubview(created); return created
            }()
            let p = local(mushroom.position)
            let size = Self.mushroomSize
            // Centred, not footed like the standing models: the overhead cap is the hitbox.
            view.setFrameIfMoved(CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size))
            // Hidden rather than removed: a mushroom the lens re-reveals must not replay `Spawn`.
            view.isHidden = !snapshot.state.isMushroomRevealed(mushroom, cursor: snapshot.cursor, now: snapshot.now)
            view.alphaValue = Self.mushroomAlpha(mushroom, now: snapshot.now)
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

    private func reconcileTeemo() {
        guard let teemo = snapshot.state.teemo, contains(teemo.position, margin: Self.teemoSize) else {
            teemoView?.removeFromSuperview(); teemoView = nil; teemoResource = nil
            return
        }
        let resource = teemo.isStunned ? "teemo_stunned" : "teemo_moving"
        if teemoView == nil || teemoResource != resource {
            teemoView?.removeFromSuperview()
            teemoView = AssetSceneView(resource: resource, frame: .zero)
            teemoResource = resource
            addSubview(teemoView!)
        }
        let p = local(teemo.position)
        let size = Self.teemoSize
        teemoView?.setFrameIfMoved(CGRect(x: p.x - size / 2, y: p.y - size * 0.23, width: size, height: size))
        teemoView?.setHeading(teemo.headingRadians)
        if !teemo.isStunned {
            teemoView?.setAnimation(teemo.isCasting ? "Spell4_0" : "Run_Base", repeats: !teemo.isCasting)
        }
    }

    private func reconcileWards() {
        let visible = snapshot.state.wards.filter { contains($0.position, margin: Self.wardSize.height) }
        let visibleIDs = Set(visible.map(\.id))
        for (id, view) in wardViews where !visibleIDs.contains(id) { view.removeFromSuperview(); wardViews[id] = nil }
        for ward in visible {
            let view = wardViews[ward.id] ?? {
                let created = AssetSceneView(resource: "vision_ward_spawned", frame: .zero)
                wardViews[ward.id] = created; addSubview(created); return created
            }()
            let p = local(ward.position)
            let size = Self.wardSize
            view.setFrameIfMoved(CGRect(x: p.x - size.width / 2, y: p.y - size.height * 0.3, width: size.width, height: size.height))
        }
    }

    private func reconcileDestroyEffects() {
        let activeIDs = Set(snapshot.destroyedWards.map(\.id))
        for (id, view) in destroyViews where !activeIDs.contains(id) { view.removeFromSuperview(); destroyViews[id] = nil }
        for effect in snapshot.destroyedWards where contains(effect.position, margin: Self.wardSize.height) {
            let view = destroyViews[effect.id] ?? {
                let created = AssetSceneView(resource: "vision_ward_destroy", frame: .zero)
                destroyViews[effect.id] = created; addSubview(created); return created
            }()
            let p = local(effect.position)
            let size = Self.wardSize.height
            view.setFrameIfMoved(CGRect(x: p.x - size / 2, y: p.y - size * 0.3, width: size, height: size))
        }
    }
}
