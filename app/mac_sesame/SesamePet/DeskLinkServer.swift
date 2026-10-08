import Foundation
import Network

/// WebSocket server, advertised with Bonjour, that the phone App connects to
/// in order to mirror its shallow brain onto the pet
/// (`docs/desk-pet-protocol.md`). Keeps one phone at a time: a new
/// connection replaces the old one.
@MainActor
final class DeskLinkServer {
    static let serviceType = "_sesame-pet._tcp"

    /// Each JSON message from the phone.
    var onMessage: (([String: Any]) -> Void)?
    /// Whether a phone is connected (true once it says hello).
    var onConnectedChange: ((Bool) -> Void)?

    private var listener: NWListener?
    private var connection: NWConnection?
    private(set) var connected = false {
        didSet { if connected != oldValue { onConnectedChange?(connected) } }
    }

    func start() {
        let webSocket = NWProtocolWebSocket.Options()
        webSocket.autoReplyPing = true
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            NSLog("Desk link listener failed: %@", "\(error)")
            restartLater()
            return
        }
        // A nil name advertises the computer's name.
        listener.service = NWListener.Service(
            name: nil, type: Self.serviceType, domain: nil,
            txtRecord: NWTXTRecord(["v": "1"]))
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard case .failed(let error) = state else { return }
            NSLog("Desk link listener failed: %@", "\(error)")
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

    private func accept(_ newConnection: NWConnection) {
        connection?.cancel()
        connection = newConnection
        connected = false
        newConnection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                MainActor.assumeIsolated { self?.closed(newConnection) }
            default:
                break
            }
        }
        newConnection.start(queue: .main)
        receive(on: newConnection)
    }

    private func closed(_ closedConnection: NWConnection) {
        guard connection === closedConnection else { return }
        connection = nil
        connected = false
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                guard let self, self.connection === connection else { return }
                if let error {
                    NSLog("Desk link receive failed: %@", "\(error)")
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
                    self.handle(message)
                }
                self.receive(on: connection)
            }
        }
    }

    private func handle(_ message: [String: Any]) {
        if message["type"] as? String == "hello" { connected = true }
        onMessage?(message)
    }
}
