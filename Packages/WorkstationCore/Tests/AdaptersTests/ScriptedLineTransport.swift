import Foundation
@testable import Adapters

/// `FakeLineTransport` que também responde com erro, fica sem responder ou cai num método.
final class ScriptedLineTransport: LineTransport, @unchecked Sendable {
    let inner = FakeLineTransport()
    private let lock = NSLock()
    private var errors: [String: (code: Int, message: String)] = [:]
    private var closing: Set<String> = []
    private var _methods: [String] = []

    var incoming: AsyncStream<String> { inner.incoming }
    /// Métodos chamados, na ordem.
    var methods: [String] { lock.withLock { _methods } }

    func fail(_ method: String, _ code: Int, _ message: String) { lock.withLock { errors[method] = (code, message) } }
    func recover(_ method: String) { lock.withLock { errors[method] = nil } }
    /// O processo termina ao receber este pedido.
    func die(on method: String) { _ = lock.withLock { closing.insert(method) } }

    func send(_ line: String) throws {
        let message = try JSONValue.parse(Data(line.utf8))
        let method = message["method"]?.string
        let (error, dies) = lock.withLock {
            if let method { _methods.append(method) }
            return (method.flatMap { errors[$0] }, method.map(closing.contains) ?? false)
        }
        if dies { return inner.close() }
        if let error, let id = message["id"] {
            inner.emit(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(error.code)), "message": .string(error.message)]])
            return
        }
        try inner.send(line)
    }

    func close() { inner.close() }
}
