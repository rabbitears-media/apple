import Foundation
import Network
import RabbitEarsAPI

/// A TLS handshake alone, which accepts whatever key it is shown and reports its pin.
enum TLSProbe {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var pin: String?
        var continuation: CheckedContinuation<String, any Error>?

        func finish(_ result: Result<String, any Error>) {
            let continuation = lock.withLock {
                defer { self.continuation = nil }
                return self.continuation
            }
            continuation?.resume(with: result)
        }
    }

    static func presentedKey(host: String, port: Int) async throws -> String {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { throw URLError(.badURL) }
        let queue = DispatchQueue(label: "\(AppIdentifier.base).tls-probe")
        let box = Box()
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions,
            { _, trust, complete in
                let pin = ServerTrust.spkiSha256(sec_trust_copy_ref(trust).takeRetainedValue())
                box.lock.withLock { box.pin = pin }
                complete(pin != nil)
            }, queue)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: tls))
        defer { connection.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.lock.withLock { box.continuation = continuation }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let pin = box.lock.withLock { box.pin }
                        box.finish(pin.map { .success($0) } ?? .failure(URLError(.secureConnectionFailed)))
                    case .failed(let error), .waiting(let error): box.finish(.failure(error))
                    case .cancelled: box.finish(.failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }
}
