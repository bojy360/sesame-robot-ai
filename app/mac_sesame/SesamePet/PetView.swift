import AppKit
import WebKit

/// The robot's three.js page in a transparent web view, under a mouse layer
/// that drags the window, turns a click into a poke and opens the menu on a
/// right click. The page never sees the mouse.
final class PetView: NSView, WKScriptMessageHandler {
    /// Called when a drag has moved the window.
    var onMoved: (() -> Void)?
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

    fileprivate func poke() {
        webView.evaluateJavaScript("window.desk && window.desk.poke()")
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "bounds":
            let value = { (key: String) in (body[key] as? NSNumber)?.doubleValue ?? 0 }
            hitRect = NSRect(x: value("x"), y: value("y"), width: value("width"), height: value("height"))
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
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = dragStart else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - start.mouse.x
        let dy = mouse.y - start.mouse.y
        if !dragged && hypot(dx, dy) < 3 { return }
        dragged = true
        window.setFrameOrigin(NSPoint(x: start.origin.x + dx, y: start.origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        if dragged {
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
