import AppKit

/// Menu-bar app (no Dock icon) that keeps the pet window on the desktop.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let originKey = "petOrigin"
    private static let roamingKey = "petRoaming"
    private static let blastingKey = "petBlasting"

    private let window = PetWindow()
    private let link = DeskLinkServer()
    private let browsers = BrowserLinkServer()
    private let shots = ShotOverlay()
    private var statusItem: NSStatusItem?
    private let toggleItem = NSMenuItem(title: "隐藏小蛛", action: #selector(toggleVisible), keyEquivalent: "")
    private let phoneItem = NSMenuItem(title: "手机未连接", action: nil, keyEquivalent: "")
    private let browserItem = NSMenuItem(title: "浏览器未连接", action: nil, keyEquivalent: "")
    private let roamItem = NSMenuItem(title: "自由活动", action: #selector(toggleRoaming), keyEquivalent: "")
    private let blastItem = NSMenuItem(title: "炸网页", action: #selector(toggleBlasting), keyEquivalent: "")

    /// Whether the robot walks about and does tricks on its own (default on).
    private var roaming: Bool {
        get { UserDefaults.standard.object(forKey: Self.roamingKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.roamingKey) }
    }

    /// Whether the robot keeps shooting at the browser instead of roaming
    /// (default off).
    private var blasting: Bool {
        get { UserDefaults.standard.object(forKey: Self.blastingKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: Self.blastingKey) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = makeMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "ant.fill", accessibilityDescription: "小蛛")
        item.menu = menu
        statusItem = item

        window.petView.contextMenu = menu
        window.petView.onMoved = { [weak self] in self?.moved() }
        window.petView.onReady = { [weak self] in
            guard let self else { return }
            self.sendScreen()
            self.window.petView.setRoaming(self.roaming)
            self.updateBlasting()
        }
        window.petView.onWalk = { [weak self] velocity in self?.window.walk(velocity) }
        window.onWalkEnded = { [weak self] in self?.moved() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)

        window.setFrameOrigin(savedOrigin() ?? defaultOrigin())
        window.orderFrontRegardless()

        link.onMessage = { [weak self] message in self?.handle(message) }
        link.onConnectedChange = { [weak self] connected in
            guard let self else { return }
            self.phoneItem.title = connected ? "手机已连接" : "手机未连接"
            if !connected { self.window.petView.clearBrain() }
        }
        link.start()

        window.petView.onBlastAim = { [weak self] id in
            self?.browsers.requestTarget(id: id) { point in
                guard let self else { return }
                self.window.petView.blastTarget(id: id, at: point.map { self.window.viewPoint(fromGlobal: $0) })
            }
        }
        window.petView.onBlastFire = { [weak self] id, muzzle, flightMs in
            guard let self else { return }
            guard let target = self.browsers.fire(id: id, flightMs: flightMs) else { return }
            self.shots.fly(
                from: self.window.screenPoint(fromView: muzzle),
                to: ShotOverlay.screenPoint(fromGlobal: target),
                duration: Double(flightMs) / 1000)
        }
        window.petView.onBlastCancel = { [weak self] id in self?.browsers.cancel(id: id) }
        browsers.onConnectedChange = { [weak self] connected in
            guard let self else { return }
            self.browserItem.title = connected ? "浏览器已连接" : "浏览器未连接"
            self.updateBlasting()
        }
        browsers.start()
    }

    private func updateBlasting() {
        window.petView.setBlasting(blasting && browsers.connected)
    }

    /// A message from the phone (`docs/desk-pet-protocol.md`).
    private func handle(_ message: [String: Any]) {
        let mood = message["mood"] as? String ?? "idle"
        switch message["type"] as? String {
        case "brain":
            window.petView.setBrain(phase: message["phase"] as? String ?? "off", mood: mood)
        case "thought":
            guard let text = message["text"] as? String, !text.isEmpty else { return }
            window.petView.showThought(text, mood: mood)
        case "notice":
            guard let bitmap = message["bitmap"] as? String else { return }
            window.petView.showNotice(
                title: message["title"] as? String ?? "",
                text: message["text"] as? String ?? "",
                bitmap: bitmap,
                wave: message["wave"] as? Bool ?? false)
        default:
            break
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        phoneItem.isEnabled = false
        menu.addItem(phoneItem)
        browserItem.isEnabled = false
        menu.addItem(browserItem)
        menu.addItem(.separator())
        roamItem.target = self
        roamItem.state = roaming ? .on : .off
        menu.addItem(roamItem)
        blastItem.target = self
        blastItem.state = blasting ? .on : .off
        menu.addItem(blastItem)
        toggleItem.target = self
        menu.addItem(toggleItem)
        let homeItem = NSMenuItem(title: "回到右下角", action: #selector(goHome), keyEquivalent: "")
        homeItem.target = self
        menu.addItem(homeItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    @objc private func toggleVisible() {
        if window.isVisible {
            window.orderOut(nil)
            toggleItem.title = "显示小蛛"
        } else {
            window.orderFrontRegardless()
            toggleItem.title = "隐藏小蛛"
        }
    }

    @objc private func toggleRoaming() {
        roaming.toggle()
        roamItem.state = roaming ? .on : .off
        window.petView.setRoaming(roaming)
    }

    @objc private func toggleBlasting() {
        blasting.toggle()
        blastItem.state = blasting ? .on : .off
        updateBlasting()
    }

    /// After a drag or a walk: remember the place and tell the page the room.
    private func moved() {
        saveOrigin()
        sendScreen()
    }

    private func sendScreen() {
        if let rect = window.screenInView { window.petView.setScreen(rect) }
    }

    @objc private func screensChanged() {
        sendScreen()
    }

    @objc private func goHome() {
        window.setFrameOrigin(defaultOrigin())
        moved()
        if !window.isVisible { toggleVisible() }
    }

    @objc private func occlusionChanged() {
        window.petView.setActive(window.occlusionState.contains(.visible))
    }

    /// Bottom-right corner of the main screen, standing on the Dock.
    private func defaultOrigin() -> NSPoint {
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return NSPoint(x: area.maxX - PetWindow.size.width - 24, y: area.minY)
    }

    private func saveOrigin() {
        UserDefaults.standard.set(NSStringFromPoint(window.frame.origin), forKey: Self.originKey)
    }

    /// The last position, if the robot would still be on a connected screen.
    private func savedOrigin() -> NSPoint? {
        guard let text = UserDefaults.standard.string(forKey: Self.originKey) else { return nil }
        let origin = NSPointFromString(text)
        let center = NSPoint(x: origin.x + PetWindow.size.width / 2, y: origin.y + PetWindow.size.height / 2)
        return NSScreen.screens.contains { $0.frame.contains(center) } ? origin : nil
    }
}
