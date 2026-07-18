@preconcurrency import AppKit
@preconcurrency import GLTFKit2
@preconcurrency import SceneKit

@MainActor
final class AssetSceneView: SCNView {
    private var animationPlayers: [String: SCNAnimationPlayer] = [:]
    private var queuedAnimation: DispatchWorkItem?
    private var modelNode: SCNNode?
    private var currentHeading: Double = 0
    private var currentAnimation: String?
    private let resource: String

    /// Characters read as standing on the desktop plane, so a level camera makes anything
    /// walking toward the viewer look seen from below. A planted mushroom is instead
    /// something the player looks down on, matching the in-game trap.
    private static func cameraTilt(resource: String) -> CGFloat {
        switch resource {
        case "teemo_mushroom": 62 * .pi / 180
        default: 30 * .pi / 180
        }
    }

    init(resource: String, frame: CGRect) {
        self.resource = resource
        super.init(frame: frame, options: nil)
        backgroundColor = .clear
        scene = SCNScene()
        autoenablesDefaultLighting = true
        allowsCameraControl = false
        isPlaying = true
        loops = true
        antialiasingMode = .multisampling4X
        load(resource: resource)
    }

    required init?(coder: NSCoder) { nil }

    deinit { queuedAnimation?.cancel() }

    /// A planted mushroom never moves, and re-setting its frame invalidates layout for nothing.
    func setFrameIfMoved(_ rect: CGRect) {
        guard frame != rect else { return }
        frame = rect
    }

    func setHeading(_ radians: Double) {
        guard let modelNode else { return }
        let delta = atan2(sin(radians - currentHeading), cos(radians - currentHeading))
        guard abs(delta) > 0.000_1 else { return }
        currentHeading += delta
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.12
        modelNode.eulerAngles.y = CGFloat(currentHeading)
        SCNTransaction.commit()
    }

    /// Parsing `teemo_moving.glb` and `teemo_stunned.glb` means reading and decoding 8.8MB each,
    /// and a view is built every time Teemo spawns, is stunned, or a mushroom is planted. The
    /// parse is the expensive half and its result is immutable, so it is kept; the SceneKit
    /// conversion below stays per-instance, which is what gives each view its own animation players.
    private static var assetCache: [String: GLTFAsset] = [:]

    private static func asset(for resource: String) -> GLTFAsset? {
        if let cached = assetCache[resource] { return cached }
        guard let url = Bundle.module.url(forResource: resource, withExtension: "glb"),
              let asset = try? GLTFAsset(url: url, options: [:])
        else { return nil }
        assetCache[resource] = asset
        return asset
    }

    /// Warms the cache at launch so the first spawn or stun does not pay the parse mid-game.
    static func preload(_ resources: [String]) {
        for resource in resources { _ = asset(for: resource) }
    }

    private func load(resource: String) {
        guard let asset = Self.asset(for: resource) else { return }
        let source = GLTFSCNSceneSource(asset: asset)
        guard let imported = source.defaultScene else { return }
        install(imported)
        hide(materials: Self.hiddenMaterials(resource: resource))
        configureAnimation(resource: resource, animations: source.animations)
    }

    /// Submeshes the source model carries but this game never shows.
    private static func hiddenMaterials(resource: String) -> Set<String> {
        switch resource {
        case "teemo_moving", "teemo_stunned": ["Harmonica"]
        default: []
        }
    }

    /// GLTFKit2 imports one node per glTF primitive, so a submesh is hidden by its node.
    private func hide(materials names: Set<String>) {
        guard !names.isEmpty, let root = scene?.rootNode else { return }
        root.enumerateHierarchy { node, _ in
            guard let material = node.geometry?.firstMaterial, names.contains(material.name ?? "") else { return }
            node.isHidden = true
        }
    }

    private func install(_ imported: SCNScene) {
        let scene = SCNScene()
        let content = SCNNode()
        imported.rootNode.childNodes.forEach { content.addChildNode($0) }
        let (minimum, maximum) = content.boundingBox
        let center = SCNVector3(
            (minimum.x + maximum.x) / 2,
            (minimum.y + maximum.y) / 2,
            (minimum.z + maximum.z) / 2
        )
        let largest = max(maximum.x - minimum.x, maximum.y - minimum.y, maximum.z - minimum.z)
        let scale = largest > 0 ? 1.7 / largest : 1
        content.position = SCNVector3(-center.x, -center.y, -center.z)
        let model = SCNNode()
        model.scale = SCNVector3(scale, scale, scale)
        model.addChildNode(content)
        scene.rootNode.addChildNode(model)
        modelNode = model

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = 2.15
        let tilt = Self.cameraTilt(resource: resource)
        camera.position = SCNVector3(0, 5 * sin(tilt), 5 * cos(tilt))
        camera.eulerAngles = SCNVector3(-tilt, 0, 0)
        scene.rootNode.addChildNode(camera)

        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .omni
        light.light?.intensity = 1_100
        light.position = SCNVector3(2, 3, 5)
        scene.rootNode.addChildNode(light)
        self.scene = scene
    }

    private func configureAnimation(resource: String, animations: [GLTFSCNAnimation]) {
        animationPlayers = Dictionary(
            uniqueKeysWithValues: animations.map { ($0.name, $0.animationPlayer) }
        )
        switch resource {
        case "teemo_moving":
            play(named: "Run_Base", repeats: true)
        case "teemo_stunned":
            play(named: "Stunned", repeats: true)
        case "vision_ward_spawned":
            playSequence(first: "Spawn", then: "Idle1")
        case "vision_ward_destroy":
            play(named: "Death", repeats: false)
        case "teemo_mushroom":
            playSequence(first: "Spawn", then: "Idle")
        default:
            break
        }
    }

    /// Swaps the active clip, ignoring repeat requests for the clip already playing.
    func setAnimation(_ name: String, repeats: Bool) {
        guard currentAnimation != name else { return }
        queuedAnimation?.cancel()
        queuedAnimation = nil
        play(named: name, repeats: repeats)
    }

    private func play(named name: String, repeats: Bool) {
        guard let player = animationPlayers[name], let root = scene?.rootNode else { return }
        if let currentAnimation { root.removeAnimation(forKey: currentAnimation, blendOutDuration: 0.12) }
        player.animation.usesSceneTimeBase = false
        player.animation.repeatCount = repeats ? .greatestFiniteMagnitude : 1
        root.addAnimationPlayer(player, forKey: name)
        player.play()
        currentAnimation = name
    }

    private func playSequence(first: String, then second: String) {
        guard let firstPlayer = animationPlayers[first] else {
            play(named: second, repeats: true)
            return
        }
        play(named: first, repeats: false)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.play(named: second, repeats: true)
        }
        queuedAnimation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + firstPlayer.animation.duration, execute: work)
    }
}
