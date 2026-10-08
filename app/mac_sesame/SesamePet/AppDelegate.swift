import AppKit

/// Menu-bar app (no Dock icon) that keeps the pet window on the desktop.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let originKey = "petOrigin"

    private let window = PetWindow()
    private var statusItem: NSStatusItem?
    private let toggleItem = NSMenuItem(title: "隐藏小蛛", action: #selector(toggleVisible), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = makeMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "ant.fill", accessibilityDescription: "小蛛")
        item.menu = menu
        statusItem = item

        window.petView.contextMenu = menu
        window.petView.onMoved = { [weak self] in self?.saveOrigin() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)

        window.setFrameOrigin(savedOrigin() ?? defaultOrigin())
        window.orderFrontRegardless()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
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

    @objc private func goHome() {
        window.setFrameOrigin(defaultOrigin())
        saveOrigin()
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
