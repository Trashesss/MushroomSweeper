import AppKit
import ApplicationServices
import MushroomSweeperCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let cursorService = CursorSuppressionService()
    private let observationService = PointerObservationService()
    private var overlayCoordinator: OverlayCoordinator?
    private var gameEngine: GameEngine?
    private var statusItem: NSStatusItem?
    private var capabilityItem: NSMenuItem?
    private var activityItem: NSMenuItem?
    private var equipmentItems: [Equipment: NSMenuItem] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.applicationIconImage = Self.teemoIcon(size: 512)
        let overlays = OverlayCoordinator()
        overlayCoordinator = overlays
        overlays.show()
        configureStatusMenu()

        cursorService.onSnapshot = { [weak self] snapshot in self?.renderCursor(snapshot) }
        _ = cursorService.install(promptForPermission: false)
        _ = observationService.install()

        AssetLibrary.preload([
            "teemo_moving", "teemo_stunned", "teemo_mushroom",
            "vision_ward_spawned", "vision_ward_destroy"
        ])

        let game = GameEngine(cursorService: cursorService, overlays: overlays)
        game.onStatusChanged = { [weak self] text in self?.activityItem?.title = text }
        gameEngine = game
        game.start()
        updateEquipmentChecks(.controlWard)
        renderCursor(cursorService.snapshot())
    }

    func applicationWillTerminate(_ notification: Notification) {
        gameEngine?.stop()
        cursorService.shutdown(reason: .applicationTermination)
        observationService.shutdown()
        overlayCoordinator?.close()
    }

    private func configureStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.teemoIcon(size: 19)
        item.button?.imagePosition = .imageOnly
        item.button?.toolTip = "티모네 버섯농장 망치기"
        let menu = NSMenu(title: "MushroomSweeper")
        let title = NSMenuItem(title: "티모네 버섯농장 망치기", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let capability = NSMenuItem(title: "권한 확인 중", action: nil, keyEquivalent: "")
        capability.isEnabled = false
        capabilityItem = capability
        menu.addItem(capability)
        let activity = NSMenuItem(title: "게임 시작 중", action: nil, keyEquivalent: "")
        activity.isEnabled = false
        activityItem = activity
        menu.addItem(activity)
        menu.addItem(.separator())

        addEquipment(.controlWard, key: "1", menu: menu)
        addEquipment(.oracleLens, key: "2", menu: menu)
        addEquipment(.hammer, key: "3", menu: menu)
        menu.addItem(.separator())

        let spawn = NSMenuItem(title: "티모 지금 등장 (디버그)", action: #selector(spawnTeemo), keyEquivalent: "t")
        spawn.target = self
        menu.addItem(spawn)
        let rebuild = NSMenuItem(title: "오버레이 다시 만들기", action: #selector(rebuildOverlays), keyEquivalent: "r")
        rebuild.target = self
        menu.addItem(rebuild)
        menu.addItem(.separator())

        let accessibility = NSMenuItem(title: "손쉬운 사용 권한 요청…", action: #selector(requestAccessibility), keyEquivalent: "")
        accessibility.target = self
        menu.addItem(accessibility)
        let input = NSMenuItem(title: "입력 모니터링 권한 요청…", action: #selector(requestInputMonitoring), keyEquivalent: "")
        input.target = self
        menu.addItem(input)
        menu.addItem(.separator())

        let assetNotice = NSMenuItem(title: "제공 에셋: 티모 · 버섯 · 제어 와드", action: nil, keyEquivalent: "")
        assetNotice.isEnabled = false
        menu.addItem(assetNotice)
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    private static func teemoIcon(size: CGFloat) -> NSImage? {
        guard let url = Bundle.module.url(forResource: "TeemoAppIcon", withExtension: "png"),
              let source = NSImage(contentsOf: url) else { return nil }

        let canvas = NSImage(size: NSSize(width: size, height: size))
        canvas.lockFocus()
        defer { canvas.unlockFocus() }

        NSGraphicsContext.current?.imageInterpolation = .high
        let padding = size * 0.04
        let available = size - padding * 2
        let sourceSize = source.size
        let scale = min(available / sourceSize.width, available / sourceSize.height)
        let drawSize = NSSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let destination = NSRect(
            x: (size - drawSize.width) / 2,
            y: (size - drawSize.height) / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        source.draw(in: destination, from: .zero, operation: .sourceOver, fraction: 1)
        return canvas
    }

    private func addEquipment(_ equipment: Equipment, key: String, menu: NSMenu) {
        let item = NSMenuItem(title: "장착: \(equipment.rawValue)", action: #selector(selectEquipment(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = equipment.rawValue
        item.image = Self.icon(for: equipment)
        equipmentItems[equipment] = item
        menu.addItem(item)
    }

    private static func icon(for equipment: Equipment) -> NSImage? {
        let resource: String
        switch equipment {
        case .controlWard: resource = "ControlWard"
        case .oracleLens: resource = "OracleLens"
        case .hammer: resource = "Hammer"
        }
        guard let url = Bundle.module.url(forResource: resource, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 18, height: 18)
        return image
    }

    @objc private func selectEquipment(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let equipment = Equipment.allCases.first(where: { $0.rawValue == raw }) else { return }
        gameEngine?.equip(equipment)
        updateEquipmentChecks(equipment)
    }

    private func updateEquipmentChecks(_ selected: Equipment) {
        for (equipment, item) in equipmentItems { item.state = equipment == selected ? .on : .off }
    }

    @objc private func spawnTeemo() { gameEngine?.spawnTeemoNow() }
    @objc private func rebuildOverlays() { overlayCoordinator?.show() }
    @objc private func requestAccessibility() { _ = cursorService.install(promptForPermission: true) }

    @objc private func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        _ = observationService.install()
        renderCursor(cursorService.snapshot())
    }

    private func renderCursor(_ snapshot: CursorSuppressionService.Snapshot) {
        let observer = observationService.isInstalled ? "입력 감지됨" : "입력 모니터링 필요"
        let accessibility = snapshot.tapState == .enabled ? "커서 정지 준비됨" : "손쉬운 사용 필요"
        capabilityItem?.title = "\(accessibility) · \(observer)"
    }
}
