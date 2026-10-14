import AppKit

/// Borderless, transparent window that floats above other windows on every
/// Space and never takes focus from the app the user is working in.
final class PetWindow: NSPanel {
    /// The robot stands in the bottom 220 × 220 pt; the rest is room for
    /// the thought bubble.
    static let size = NSSize(width: 300, height: 330)

    let petView: PetView
    private var mouseTimer: Timer?

    init() {
        petView = PetView(frame: NSRect(origin: .zero, size: Self.size))
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentView = petView
        ignoresMouseEvents = true

        // Only the robot itself catches the mouse; the transparent rest of
        // the window lets clicks through to whatever is underneath. A window
        // that ignores the mouse gets no events, so the pointer is polled.
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMouseThrough() }
        }
    }

    /// Called when a walk ends (or reaches an edge), to remember where the
    /// robot stopped and tell the page about the room around it.
    var onWalkEnded: (() -> Void)?

    /// Speed the page asked for, the eased current speed (both in points
    /// per second, y up) and the precise window position. Window origins
    /// snap to whole points, so a step of under a point must not be read
    /// back from the frame.
    private var walkTarget = CGVector.zero
    private var walkVelocity = CGVector.zero
    private var walkPosition = NSPoint.zero
    private var walkTimer: Timer?
    private var lastWalkStep: CFTimeInterval = 0
    private static let walkAcceleration: CGFloat = 90

    /// Moves the window at [velocity] points per second (y up), easing in
    /// and out, until told to stop with zero; keeps the robot on its screen
    /// and tells the page when it reaches an edge.
    func walk(_ velocity: CGVector) {
        walkTarget = velocity
        guard walkTimer == nil, velocity != .zero else { return }
        walkPosition = frame.origin
        lastWalkStep = CACurrentMediaTime()
        walkTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepWalk() }
        }
    }

    private func endWalk() {
        walkTimer?.invalidate()
        walkTimer = nil
        walkTarget = .zero
        walkVelocity = .zero
        onWalkEnded?()
    }

    private func stepWalk() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(now - lastWalkStep, 0.1))
        lastWalkStep = now
        // Moved by hand (a drag, "back home"): carry on from there.
        if petView.isHeld || hypot(frame.origin.x - walkPosition.x, frame.origin.y - walkPosition.y) > 1.5 {
            walkPosition = frame.origin
            if petView.isHeld { return }
        }
        let dvx = walkTarget.dx - walkVelocity.dx
        let dvy = walkTarget.dy - walkVelocity.dy
        let change = hypot(dvx, dvy)
        let maxChange = Self.walkAcceleration * dt
        if change <= maxChange {
            walkVelocity = walkTarget
        } else {
            walkVelocity.dx += dvx / change * maxChange
            walkVelocity.dy += dvy / change * maxChange
        }
        if walkVelocity == .zero && walkTarget == .zero {
            endWalk()
            return
        }
        let robot = petView.hitRect
        guard robot.width > 0, let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        // The robot's rectangle is in the flipped view; keep it inside the
        // screen's visible area (the bubble space may stick out). Past an
        // edge the robot stops there; one already beyond it (dragged partly
        // off screen) stays where it is rather than jumping back.
        let height = frame.height
        let minX = area.minX - robot.minX
        let maxX = area.maxX - robot.maxX
        let minY = area.minY - (height - robot.maxY)
        let maxY = area.maxY - (height - robot.minY)
        let old = walkPosition
        var next = NSPoint(x: old.x + walkVelocity.dx * dt, y: old.y + walkVelocity.dy * dt)
        var edge: String?
        if next.x < minX { next.x = min(minX, old.x); edge = "left" }
        if next.x > maxX { next.x = max(maxX, old.x); edge = "right" }
        if next.y < minY { next.y = min(minY, old.y); edge = "bottom" }
        if next.y > maxY { next.y = max(maxY, old.y); edge = "top" }
        setFrameOrigin(NSPoint(x: next.x.rounded(), y: next.y.rounded()))
        walkPosition = next
        if let edge {
            endWalk()
            petView.walkBlocked(at: edge)
        }
    }

    /// The visible area of the window's screen in the view's flipped
    /// coordinates, for the page to plan walks that fit.
    var screenInView: NSRect? {
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return nil }
        let origin = frame.origin
        return NSRect(
            x: area.minX - origin.x, y: origin.y + frame.height - area.maxY,
            width: area.width, height: area.height)
    }

    /// A point in the view as a global point with the origin at the top left
    /// of the main screen and y down, as browsers give window positions.
    func globalPoint(fromView point: NSPoint) -> NSPoint {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSPoint(x: frame.minX + point.x, y: mainHeight - frame.maxY + point.y)
    }

    /// The inverse of `globalPoint(fromView:)`.
    func viewPoint(fromGlobal point: NSPoint) -> NSPoint {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSPoint(x: point.x - frame.minX, y: point.y - mainHeight + frame.maxY)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func updateMouseThrough() {
        // Keep catching the mouse while a button is held, so a drag that
        // outruns the robot does not drop it.
        if !ignoresMouseEvents && NSEvent.pressedMouseButtons != 0 { return }
        let through = !petView.isOnRobot(screenPoint: NSEvent.mouseLocation)
        if through != ignoresMouseEvents { ignoresMouseEvents = through }
    }
}
