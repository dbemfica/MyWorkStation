import Foundation
@testable import Adapters

/// Servidor JSON-RPC simulado: responde por script, registra o que o cliente enviou
/// e permite emitir notificações e pedidos do servidor sob demanda.
final class FakeLineTransport: LineTransport, @unchecked Sendable {
    typealias Handler = @Sendable (_ method: String, _ params: JSONValue) -> JSONValue?
    let incoming: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var handlers: [String: Handler] = [:]
    private var _sent: [JSONValue] = []

    init() {
        (incoming, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
    }

    func on(_ method: String, _ handler: @escaping Handler) { lock.withLock { handlers[method] = handler } }
    func on(_ method: String, result: JSONValue) { on(method) { _, _ in result } }

    var sent: [JSONValue] { lock.withLock { _sent } }
    func sent(_ method: String) -> [JSONValue] { sent.filter { $0["method"]?.string == method } }

    func send(_ line: String) throws {
        let message = try JSONValue.parse(Data(line.utf8))
        let handler: Handler? = lock.withLock {
            _sent.append(message)
            return message["method"]?.string.flatMap { handlers[$0] }
        }
        guard let id = message["id"], message["method"] != nil else { return }
        let method = message["method"]!.string!
        if let handler, let result = handler(method, message["params"] ?? .null) {
            emit(["jsonrpc": "2.0", "id": id, "result": result])
        } else if handler == nil {
            emit(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": .string("método não simulado: \(method)")]])
        }
    }

    func emit(_ message: JSONValue) {
        continuation.yield(String(decoding: try! message.data(), as: UTF8.self))
    }

    func notify(_ method: String, _ params: JSONValue) { emit(["jsonrpc": "2.0", "method": .string(method), "params": params]) }
    func serverRequest(id: Int, _ method: String, _ params: JSONValue) {
        emit(["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params])
    }

    func close() { continuation.finish() }

    func waitFor(_ method: String, count: Int = 1) async {
        for _ in 0..<400 where sent(method).count < count { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

enum Fixture {
    static func json(_ name: String) -> JSONValue {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/codex")
            ?? Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/claude")
            ?? Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONValue.parse(Data(contentsOf: url))
    }
}

struct FakeCommandRunner: CommandRunning {
    var results: [String: CommandResult]
    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        let key = ([URL(fileURLWithPath: executable).lastPathComponent] + arguments).joined(separator: " ")
        guard let r = results[key] else { throw CommandError.notFound(key) }
        return r
    }
}

final class URLRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    var urls: [URL] { lock.withLock { _urls } }
    func open(_ url: URL) { lock.withLock { _urls.append(url) } }
}
