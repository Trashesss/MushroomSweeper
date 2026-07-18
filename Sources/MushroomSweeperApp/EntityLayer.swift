@preconcurrency import AppKit
@preconcurrency import GLTFKit2
@preconcurrency import SceneKit

/// Parsed glTF assets, kept for the lifetime of the app.
///
/// Parsing `teemo_moving.glb` / `teemo_stunned.glb` means decoding 8.8MB each, and an entity
/// is built every time Teemo spawns, is stunned, or a mushroom is planted. The parse is the
/// expensive half and its result is immutable, so it is cached; the SceneKit conversion stays
/// per-entity, which is what gives each entity its own correctly-bound animation players.
@MainActor
enum AssetLibrary {
    private static var cache: [String: GLTFAsset] = [:]

    static func asset(named resource: String) -> GLTFAsset? {
        if let cached = cache[resource] { return cached }
        guard let url = Bundle.module.url(forResource: resource, withExtension: "glb"),
              let asset = try? GLTFAsset(url: url, options: [:])
        else { return nil }
        cache[resource] = asset
        return asset
    }

    /// Warms the cache at launch so the first spawn or stun does not pay the parse mid-game.
    static func preload(_ resources: [String]) {
        for resource in resources { _ = asset(named: resource) }
    }

    /// Submeshes the source models carry but this game never shows.
    static func hiddenMaterials(resource: String) -> Set<String> {
        switch resource {
        case "teemo_moving", "teemo_stunned": ["Harmonica"]
        default: []
        }
    }
}

/// One renderable entity: a node in a shared scene plus the animation players bound to it.
///
/// Players are attached to this entity's own node rather than the scene root, so several
/// entities built from the same asset animate independently in one scene.
@MainActor
final class EntityNode {
    let node = SCNNode()
    /// Scale that normalises the source model to `EntityLayer.modelSpan` world units.
    private let unitScale: CGFloat
    private var players: [String: SCNAnimationPlayer] = [:]
    private var currentAnimation: String?
    private var queuedAnimation: DispatchWorkItem?
    private var currentHeading: Double = 0
    private var appliedSize: CGFloat = 0
    private var appliedCenter: CGPoint?

    init?(resource: String) {
        guard let asset = AssetLibrary.asset(named: resource) else { return nil }
        let source = GLTFSCNSceneSource(asset: asset)
        guard let imported = source.defaultScene else { return nil }

        let content = SCNNode()
        imported.rootNode.childNodes.forEach { content.addChildNode($0) }
        let (minimum, maximum) = content.boundingBox
        let center = SCNVector3(
            (minimum.x + maximum.x) / 2,
            (minimum.y + maximum.y) / 2,
            (minimum.z + maximum.z) / 2
        )
        let largest = max(maximum.x - minimum.x, maximum.y - minimum.y, maximum.z - minimum.z)
        unitScale = largest > 0 ? EntityLayer.modelSpan / largest : 1
        content.position = SCNVector3(-center.x, -center.y, -center.z)
        node.addChildNode(content)

        // A new node sits at the scene origin, which is the middle of the screen, and building a
        // Teemo model takes ~570ms. Starting hidden stops it flashing there until its first
        // `place(...)`; every caller reveals it once positioned.
        node.isHidden = true
        hide(materials: AssetLibrary.hiddenMaterials(resource: resource))
        players = Dictionary(
            uniqueKeysWithValues: source.animations.map { ($0.name, $0.animationPlayer) }
        )
        configureAnimation(resource: resource)
    }

    deinit { queuedAnimation?.cancel() }

    var isHidden: Bool {
        get { node.isHidden }
        set { node.isHidden = newValue }
    }

    var opacity: CGFloat {
        get { node.opacity }
        set { node.opacity = newValue }
    }

    /// GLTFKit2 imports one node per glTF primitive, so a submesh is hidden by its node.
    private func hide(materials names: Set<String>) {
        guard !names.isEmpty else { return }
        node.enumerateHierarchy { child, _ in
            guard let material = child.geometry?.firstMaterial,
                  names.contains(material.name ?? "") else { return }
            child.isHidden = true
        }
    }

    /// Positions the entity so its model centre lands on `center`, drawn `size` points tall.
    ///
    /// `size` is the height of the per-entity box the old one-view-per-entity design used, so
    /// on-screen dimensions carry over unchanged.
    func place(center: CGPoint, size: CGFloat, in layer: EntityLayer) {
        if size != appliedSize {
            let scale = unitScale * (size / EntityLayer.viewportSpan)
            node.scale = SCNVector3(scale, scale, scale)
            appliedSize = size
        }
        // A planted mushroom never moves; skip the transform churn when nothing changed.
        guard appliedCenter != center else { return }

        node.position = layer.scenePosition(forViewPoint: center)
        appliedCenter = center
    }

    func setHeading(_ radians: Double) {
        let delta = atan2(sin(radians - currentHeading), cos(radians - currentHeading))
        guard abs(delta) > 0.000_1 else { return }
        currentHeading += delta
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.12
        node.eulerAngles.y = CGFloat(currentHeading)
        SCNTransaction.commit()
    }

    /// Replays the current clip from its first frame.
    ///
    /// A model kept resident goes on running its looping clip while hidden, so without this it
    /// would reappear mid-cycle — a stun would start halfway through the stun animation.
    func replayCurrentAnimation() {
        guard let name = currentAnimation, let player = players[name] else { return }
        player.stop()
        player.play()
    }

    /// Suspends the clip of a resident model that is currently not shown.
    func setAnimationPaused(_ paused: Bool) {
        guard let name = currentAnimation, let player = players[name] else { return }
        player.paused = paused
    }

    /// Swaps the active clip, ignoring repeat requests for the clip already playing.
    func setAnimation(_ name: String, repeats: Bool) {
        guard currentAnimation != name else { return }
        queuedAnimation?.cancel()
        queuedAnimation = nil
        play(named: name, repeats: repeats)
    }

    private func configureAnimation(resource: String) {
        switch resource {
        case "teemo_moving": play(named: "Run_Base", repeats: true)
        case "teemo_stunned": play(named: "Stunned", repeats: true)
        case "vision_ward_spawned": playSequence(first: "Spawn", then: "Idle1")
        case "vision_ward_destroy": play(named: "Death", repeats: false)
        case "teemo_mushroom": playSequence(first: "Spawn", then: "Idle")
        default: break
        }
    }

    private func play(named name: String, repeats: Bool) {
        guard let player = players[name] else { return }
        if let currentAnimation { node.removeAnimation(forKey: currentAnimation, blendOutDuration: 0.12) }
        player.animation.usesSceneTimeBase = false
        player.animation.repeatCount = repeats ? .greatestFiniteMagnitude : 1
        node.addAnimationPlayer(player, forKey: name)
        player.play()
        currentAnimation = name
    }

    private func playSequence(first: String, then second: String) {
        guard let firstPlayer = players[first] else {
            play(named: second, repeats: true)
            return
        }
        play(named: first, repeats: false)
        let work = DispatchWorkItem { [weak self] in self?.play(named: second, repeats: true) }
        queuedAnimation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + firstPlayer.animation.duration, execute: work)
    }
}

/// A screen-sized SceneKit view holding every entity that shares one camera tilt.
///
/// The previous design gave each entity its own `SCNView`, which measured ~5x the CPU of this
/// one: cost tracked the number of views rather than the number of models, because each view
/// carries its own Metal swapchain, display link and multisample resolve.
@MainActor
final class EntityLayer: SCNView {
    /// World units are points. Models are normalised to this span, then scaled by the ratio of
    /// their on-screen size to `viewportSpan`, reproducing the old per-view framing exactly.
    static let modelSpan: CGFloat = 1.7
    /// The old per-entity camera used `orthographicScale = 2.15`, so a view spanned 4.3 units.
    static let viewportSpan: CGFloat = 4.3

    /// Ortho projection means distance does not affect size, only clipping; this just needs to
    /// clear the deepest entity once positions are measured in points.
    private static let cameraDistance: CGFloat = 6_000

    private let tilt: CGFloat
    /// Keys are namespaced by entity kind: a destroyed ward's effect reuses the ward's own id,
    /// so a bare id would hand back the outgoing ward's node for the destroy animation.
    private var entities: [String: EntityNode] = [:]

    init(frame: CGRect, tilt: CGFloat) {
        self.tilt = tilt
        super.init(frame: frame, options: nil)
        backgroundColor = .clear
        autoenablesDefaultLighting = true
        allowsCameraControl = false
        isPlaying = true
        loops = true
        antialiasingMode = .multisampling4X

        let scene = SCNScene()
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = frame.height / 2
        camera.camera?.zNear = 1
        camera.camera?.zFar = Self.cameraDistance * 2
        camera.position = SCNVector3(
            0,
            Self.cameraDistance * sin(tilt),
            Self.cameraDistance * cos(tilt)
        )
        camera.eulerAngles = SCNVector3(-tilt, 0, 0)
        scene.rootNode.addChildNode(camera)

        // One directional light replaces the per-entity omni light the old design carried.
        // Under an orthographic camera every model is lit identically either way, so this keeps
        // shading consistent without paying for one dynamic light per entity.
        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .directional
        light.light?.intensity = 1_100
        light.eulerAngles = SCNVector3(-tilt, 0, 0)
        scene.rootNode.addChildNode(light)

        self.scene = scene
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { false }

    /// Maps a point in this view to a scene position, offsetting along the camera's own right
    /// and up axes so a tilted camera still lands the entity on that exact point.
    func scenePosition(forViewPoint point: CGPoint) -> SCNVector3 {
        let dx = point.x - bounds.width / 2
        let dy = point.y - bounds.height / 2
        return SCNVector3(dx, dy * cos(tilt), -dy * sin(tilt))
    }

    /// Returns the entity for `key`, building it from `resource` the first time.
    func entity(_ key: String, resource: String) -> EntityNode? {
        if let existing = entities[key] { return existing }
        guard let created = EntityNode(resource: resource) else { return nil }
        entities[key] = created
        scene?.rootNode.addChildNode(created.node)
        return created
    }

    func remove(_ key: String) {
        entities[key]?.node.removeFromParentNode()
        entities[key] = nil
    }

    /// Drops every entity whose key is not in `keys`.
    func retain(only keys: Set<String>) {
        for key in entities.keys where !keys.contains(key) { remove(key) }
    }
}
