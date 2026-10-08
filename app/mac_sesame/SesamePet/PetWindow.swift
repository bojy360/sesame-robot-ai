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
