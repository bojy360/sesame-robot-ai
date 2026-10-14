import AppKit
import QuartzCore

/// Transparent, click-through window over the target's screen, just above
/// the pet, in which the cannonball flies from the muzzle to the element on
/// the web page, trailing smoke. The browser blows the element up as the
/// ball lands (`docs/browser-blast-protocol.md`).
@MainActor
final class ShotOverlay {
    private static let ballSize: CGFloat = 16

    private var flights = 0

    private lazy var panel: NSPanel = {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let view = NSView()
        view.wantsLayer = true
        panel.contentView = view
        return panel
    }()

    private lazy var smoke: CGImage? = {
        let size = 64
        guard let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0.5), CGColor(gray: 1, alpha: 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: colors, locations: [0, 0.4, 1])
        else { return nil }
        let center = CGPoint(x: size / 2, y: size / 2)
        context.drawRadialGradient(
            gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(size / 2), options: [])
        return context.makeImage()
    }()

    /// A global point with the origin at the top left of the main screen and
    /// y down (as browsers give positions) in AppKit screen coordinates.
    static func screenPoint(fromGlobal point: NSPoint) -> NSPoint {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSPoint(x: point.x, y: mainHeight - point.y)
    }

    /// Lobs a ball from `start` to `end` (AppKit screen coordinates) taking
    /// `duration` seconds.
    func fly(from start: NSPoint, to end: NSPoint, duration: TimeInterval) {
        let screen = NSScreen.screens.first { $0.frame.contains(end) } ?? NSScreen.main ?? NSScreen.screens[0]
        if flights == 0 || panel.frame != screen.frame {
            panel.setFrame(screen.frame, display: false)
        }
        panel.orderFrontRegardless()
        guard let root = panel.contentView?.layer else { return }
        flights += 1

        // The view is not flipped: layer coordinates are the screen's, y up.
        let origin = panel.frame.origin
        let a = CGPoint(x: start.x - origin.x, y: start.y - origin.y)
        let b = CGPoint(x: end.x - origin.x, y: end.y - origin.y)
        // Rises to `lift` above the straight line at the middle, like the
        // barrel's upward aim.
        let lift = max(60, hypot(b.x - a.x, b.y - a.y) * 0.3)
        let control = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + lift * 2)
        let path = CGMutablePath()
        path.move(to: a)
        path.addQuadCurve(to: b, control: control)

        let trail = CAEmitterLayer()
        trail.frame = root.bounds
        trail.emitterShape = .point
        trail.emitterPosition = b
        let cell = CAEmitterCell()
        cell.contents = smoke
        cell.birthRate = 90
        cell.lifetime = 0.7
        cell.lifetimeRange = 0.2
        cell.velocity = 12
        cell.emissionRange = .pi * 2
        cell.scale = 0.12
        cell.scaleSpeed = 0.3
        cell.alphaSpeed = -1.1
        cell.color = CGColor(gray: 0.72, alpha: 0.55)
        trail.emitterCells = [cell]
        root.addSublayer(trail)

        let ball = CAGradientLayer()
        ball.type = .radial
        ball.colors = [
            CGColor(red: 0.54, green: 0.56, blue: 0.6, alpha: 1),
            CGColor(red: 0.17, green: 0.18, blue: 0.21, alpha: 1),
            CGColor(red: 0.04, green: 0.05, blue: 0.06, alpha: 1),
        ]
        ball.locations = [0, 0.45, 1]
        // Highlight at the top left; y is up in these unit coordinates.
        ball.startPoint = CGPoint(x: 0.35, y: 0.65)
        ball.endPoint = CGPoint(x: 1.05, y: -0.05)
        ball.bounds = CGRect(x: 0, y: 0, width: Self.ballSize, height: Self.ballSize)
        ball.cornerRadius = Self.ballSize / 2
        ball.masksToBounds = true
        ball.position = b
        root.addSublayer(ball)

        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        // Small out of the barrel, nearer the viewer at the top of the arc.
        let grow = CAKeyframeAnimation(keyPath: "transform.scale")
        grow.values = [0.45, 1.35, 1.0]
        grow.keyTimes = [0, 0.5, 1]
        grow.duration = duration
        let follow = CAKeyframeAnimation(keyPath: "emitterPosition")
        follow.path = path
        follow.duration = duration
        follow.timingFunction = CAMediaTimingFunction(name: .linear)

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                ball.removeFromSuperlayer()
                trail.birthRate = 0
                // Let the last smoke fade before the window goes.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated {
                        trail.removeFromSuperlayer()
                        guard let self else { return }
                        self.flights -= 1
                        if self.flights == 0 { self.panel.orderOut(nil) }
                    }
                }
            }
        }
        ball.add(move, forKey: "move")
        ball.add(grow, forKey: "grow")
        trail.add(follow, forKey: "follow")
        CATransaction.commit()
    }
}
