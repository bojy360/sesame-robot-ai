import AppKit
import WebKit

/// The robot's three.js page in a transparent web view, under a mouse layer
/// that drags the window, turns a click into a poke and opens the menu on a
/// right click. The page never sees the mouse.
final class PetView: NSView, WKScriptMessageHandler {
    /// Called when a drag has moved the window.
    var onMoved: (() -> Void)?
    /// Called once the page has loaded the robot.
    var onReady: (() -> Void)?
    /// Called with the walk velocity the page wants, in points per second
    /// (y up); zero stops.
    var onWalk: ((CGVector) -> Void)?
    /// The page wants a target in the browser for shot `id`.
    var onBlastAim: ((Int) -> Void)?
    /// The cannon fired shot `id` from this point in the view; the ball
    /// lands after the given milliseconds.
    var onBlastFire: ((Int, NSPoint, Int) -> Void)?
    /// Shot `id` was called off.
    var onBlastCancel: ((Int) -> Void)?

    /// A mouse button is down on the robot; the window holds still.
    fileprivate(set) var isHeld = false
    /// Shown on a right click.
    var contextMenu: NSMenu?

    /// The robot's rectangle in this (flipped) view, reported by the page;
    /// the window lets the mouse through everywhere else.
    private(set) var hitRect = NSRect.zero

    private let webView: WKWebView
    private let mouseLayer = MouseLayer()

    override init(frame frameRect: NSRect) {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(BundleSchemeHandler(), forURLScheme: BundleSchemeHandler.scheme)
        webView = WKWebView(frame: frameRect, configuration: configuration)
        super.init(frame: frameRect)

        configuration.userContentController.add(WeakMessageHandler(self), name: "desk")
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)

        mouseLayer.frame = bounds
        mouseLayer.autoresizingMask = [.width, .height]
        mouseLayer.owner = self
        addSubview(mouseLayer)

        webView.load(URLRequest(url: BundleSchemeHandler.pageURL))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    /// Whether a point in screen coordinates is on the robot.
    func isOnRobot(screenPoint: NSPoint) -> Bool {
        guard let window else { return false }
        let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        return hitRect.contains(point)
    }

    /// Pauses rendering while the pet cannot be seen.
    func setActive(_ active: Bool) {
        webView.evaluateJavaScript("window.desk && window.desk.setActive(\(active))")
    }

    /// The phone's shallow brain: its phase (thinking shows waiting dots)
    /// and mood (the resting face).
    func setBrain(phase: String, mood: String) {
        call("setBrain", [phase, mood])
    }

    /// A thought from the phone, typed out in the bubble.
    func showThought(_ text: String, mood: String) {
        call("showThought", [text, mood])
    }

    /// A WeChat message: its OLED bitmap (base64) on the screen for 10 s,
    /// the text in the bubble, and a wave for the first of a burst.
    func showNotice(title: String, text: String, bitmap: String, wave: Bool) {
        call("showNotice", [title, text, bitmap, wave])
    }

    /// Lets the robot walk about and do tricks on its own.
    func setRoaming(_ on: Bool) {
        call("setRoaming", [on])
    }

    /// Whether a browser is linked to shoot at.
    func setBlasting(_ on: Bool) {
        call("setBlasting", [on])
    }

    /// The browser's target for shot `id` in this view's coordinates, or nil.
    func blastTarget(id: Int, at point: NSPoint?) {
        call("blastTarget", point.map { [id, $0.x, $0.y] } ?? [id])
    }

    /// The visible screen area in this view's coordinates.
    func setScreen(_ rect: NSRect) {
        call("setScreen", [rect.minX, rect.minY, rect.maxX, rect.maxY])
    }

    /// A walk ran into this screen edge (`left`, `right`, `top`, `bottom`).
    func walkBlocked(at edge: String) {
        call("blocked", [edge])
    }

    fileprivate func setDragging(_ on: Bool) {
        call("setDragging", [on])
    }

    /// The phone went away: no bubble, idle face.
    func clearBrain() {
        call("clearBrain", [])
    }

    fileprivate func poke() {
        call("poke", [])
    }

    /// Calls `window.desk.<name>(...)` with JSON-encoded arguments.
    private func call(_ name: String, _ arguments: [Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: arguments),
              let list = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.desk && window.desk.\(name)(...\(list))")
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "bounds":
            let value = { (key: String) in (body[key] as? NSNumber)?.doubleValue ?? 0 }
            hitRect = NSRect(x: value("x"), y: value("y"), width: value("width"), height: value("height"))
        case "ready":
            onReady?()
        case "walk":
            let value = { (key: String) in (body[key] as? NSNumber)?.doubleValue ?? 0 }
            onWalk?(CGVector(dx: value("vx"), dy: value("vy")))
        case "blastAim":
            guard let id = (body["id"] as? NSNumber)?.intValue else { return }
            onBlastAim?(id)
        case "blastFire":
            let value = { (key: String) in (body[key] as? NSNumber)?.doubleValue ?? 0 }
            guard let id = (body["id"] as? NSNumber)?.intValue else { return }
            onBlastFire?(id, NSPoint(x: value("x"), y: value("y")), Int(value("flightMs")))
        case "blastCancel":
            guard let id = (body["id"] as? NSNumber)?.intValue else { return }
            onBlastCancel?(id)
        case "error":
            NSLog("Sesame pet page error: %@", body["message"] as? String ?? "")
        default:
            break
        }
    }
}

/// Catches every mouse event over the pet.
private final class MouseLayer: NSView {
    weak var owner: PetView?
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStart = (NSEvent.mouseLocation, window.frame.origin)
        dragged = false
        owner?.isHeld = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = dragStart else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - start.mouse.x
        let dy = mouse.y - start.mouse.y
        if !dragged {
            if hypot(dx, dy) < 3 { return }
            dragged = true
            owner?.setDragging(true)
        }
        window.setFrameOrigin(NSPoint(x: start.origin.x + dx, y: start.origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        owner?.isHeld = false
        if dragged {
            owner?.setDragging(false)
            owner?.onMoved?()
        } else {
            owner?.poke()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = owner?.contextMenu else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

/// Breaks the retain cycle between the user content controller and the view.
@MainActor
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
