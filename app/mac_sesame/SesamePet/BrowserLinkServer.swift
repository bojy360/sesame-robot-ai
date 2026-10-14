import Foundation
import Network

/// Loopback WebSocket server for the 小蛛炸网页 browser extension
/// (`docs/browser-blast-protocol.md`): asks the linked browsers for something
/// to shoot at on the page the user is looking at, and tells the one that
/// answered when the cannon fires. Only browser extensions may connect; more
/// than one browser can be linked at a time.
@MainActor
final class BrowserLinkServer {
    static let port: NWEndpoint.Port = 47821
    /// How long the browsers get to name a target (the screenshot takes a moment).
    private static let aimTimeout: TimeInterval = 3

    /// Whether any browser is linked.
    var onConnectedChange: ((Bool) -> Void)?
    private(set) var connected = false {
        didSet { if connected != oldValue { onConnectedChange?(connected) } }
    }

    private var listener: NWListener?
    private var connections: [NWConnection] = []
    /// Connections that said hello.
    private var browsers: [NWConnection] = []
    /// The aim waiting for answers.
    private var pending: (id: Int, waiting: [NWConnection], timer: Timer, completion: (CGPoint?) -> Void)?
    /// The browser whose target the next shot with this id is for, and
    /// where that target is (global, top-left origin).
    private var shooter: (id: Int, connection: NWConnection, target: CGPoint)?

    func start() {
        let webSocket = NWProtocolWebSocket.Options()
        webSocket.autoReplyPing = true
        // Web pages can open sockets to localhost too; only extensions get in.
        webSocket.setClientRequestHandler(.main) { _, headers in
            let origin = headers.first { $0.name.lowercased() == "origin" }?.value ?? ""
            let allowed = ["chrome-extension://", "moz-extension://", "safari-web-extension://"]
                .contains { origin.hasPrefix($0) }
            return NWProtocolWebSocket.Response(status: allowed ? .accept : .reject, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: Self.port)
        } catch {
            NSLog("Browser link listener failed: %@", "\(error)")
            restartLater()
            return
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard case .failed(let error) = state else { return }
            NSLog("Browser link listener failed: %@", "\(error)")
            MainActor.assumeIsolated {
                guard let self, self.listener === listener else { return }
                listener.cancel()
                self.listener = nil
                self.restartLater()
            }
        }
        self.listener = listener
        listener.start(queue: .main)
    }

    private func restartLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.listener == nil else { return }
                self.start()
            }
        }
    }

    /// Asks every linked browser for a target; calls back once with the
    /// first one's point (global, origin at the top left of the main screen,
    /// y down) or nil when none has one.
    func requestTarget(id: Int, completion: @escaping (CGPoint?) -> Void) {
        finishAim(with: nil)
        guard !browsers.isEmpty else {
            completion(nil)
            return
        }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.aimTimeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishAim(with: nil) }
        }
        pending = (id, browsers, timer, completion)
        for browser in browsers { send(["type": "aim", "id": id], to: browser) }
    }

    /// The cannon fired shot `id`; the ball lands in `flightMs`. Returns
    /// the target it flies to (global, top-left origin).
    func fire(id: Int, flightMs: Int) -> CGPoint? {
        guard let shooter, shooter.id == id else { return nil }
        self.shooter = nil
        send(["type": "fire", "id": id, "flightMs": flightMs], to: shooter.connection)
        return shooter.target
    }

    /// Shot `id` was called off: no more waiting, no crosshair.
    func cancel(id: Int) {
        if pending?.id == id { finishAim(with: nil) }
        for browser in browsers { send(["type": "cancel", "id": id], to: browser) }
        if shooter?.id == id { shooter = nil }
    }

    private func finishAim(with point: CGPoint?) {
        guard let pending else { return }
        NSLog("Browser blast %d: %@", pending.id, point.map { "target at \($0)" } ?? "no target")
        self.pending = nil
        pending.timer.invalidate()
        pending.completion(point)
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                MainActor.assumeIsolated { self?.closed(connection) }
            default:
                break
            }
        }
        connection.start(queue: .main)
        receive(on: connection)
    }

    private func closed(_ connection: NWConnection) {
        connections.removeAll { $0 === connection }
        browsers.removeAll { $0 === connection }
        connected = !browsers.isEmpty
        if shooter?.connection === connection { shooter = nil }
        if var pending {
            pending.waiting.removeAll { $0 === connection }
            self.pending = pending
            if pending.waiting.isEmpty { finishAim(with: nil) }
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                guard let self, self.connections.contains(where: { $0 === connection }) else { return }
                if let error {
                    NSLog("Browser link receive failed: %@", "\(error)")
                    connection.cancel()
                    return
                }
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                    as? NWProtocolWebSocket.Metadata
                if metadata?.opcode == .close || context?.isFinal == true {
                    connection.cancel()
                    return
                }
                if metadata?.opcode == .text, let data,
                   let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    self.handle(message, from: connection)
                }
                self.receive(on: connection)
            }
        }
    }

    private func handle(_ message: [String: Any], from connection: NWConnection) {
        switch message["type"] as? String {
        case "hello":
            if !browsers.contains(where: { $0 === connection }) { browsers.append(connection) }
            connected = true
        case "target":
            guard let id = (message["id"] as? NSNumber)?.intValue else { return }
            let x = (message["x"] as? NSNumber)?.doubleValue
            let y = (message["y"] as? NSNumber)?.doubleValue
            guard var pending, pending.id == id else {
                // Answered too late: take its crosshair away.
                if x != nil { send(["type": "cancel", "id": id], to: connection) }
                return
            }
            pending.waiting.removeAll { $0 === connection }
            self.pending = pending
            if let x, let y {
                shooter = (id, connection, CGPoint(x: x, y: y))
                finishAim(with: CGPoint(x: x, y: y))
            } else if pending.waiting.isEmpty {
                finishAim(with: nil)
            }
        default:
            break
        }
    }

    private func send(_ message: [String: Any], to connection: NWConnection) {
        var body = message
        body["v"] = 1
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "message", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }
}
