import Foundation

/// Canal de linhas JSON (JSON-RPC sobre stdio, uma mensagem por linha).
public protocol LineTransport: AnyObject, Sendable {
    /// Linhas recebidas do servidor. Termina quando o processo encerra.
    var incoming: AsyncStream<String> { get }
    func send(_ line: String) throws
    func close()
}

public struct JSONRPCError: Error, Equatable, Sendable {
    public let code: Int
    public let message: String
    public init(code: Int, message: String) {
        self.code = code
        self.message = message
    }
    public static let closed = JSONRPCError(code: -32000, message: "O processo encerrou a conexão.")
    public static let timeout = JSONRPCError(code: -32001, message: "Tempo esgotado aguardando a resposta.")
}

/// Mensagem iniciada pelo servidor: notificação ou pedido que exige resposta.
public enum ServerMessage: Sendable, Equatable {
    case notification(method: String, params: JSONValue)
    case request(id: JSONValue, method: String, params: JSONValue)
}

/// Cliente JSON-RPC 2.0 sobre um `LineTransport`, com correlação por ID, limite de tempo
/// e roteamento de notificações e pedidos do servidor.
public actor JSONRPCClient {
    private let transport: any LineTransport
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var subscribers: [UUID: AsyncStream<ServerMessage>.Continuation] = [:]
    private var readTask: Task<Void, Never>?
    public private(set) var isClosed = false

    public init(transport: any LineTransport) {
        self.transport = transport
    }

    public func start() {
        guard readTask == nil else { return }
        let stream = transport.incoming
        readTask = Task { [weak self] in
            for await line in stream { await self?.receive(line) }
            await self?.closeAll()
        }
    }

    /// Fluxo de mensagens do servidor a partir do momento da inscrição.
    public func messages() -> AsyncStream<ServerMessage> {
        let (stream, continuation) = AsyncStream<ServerMessage>.makeStream(bufferingPolicy: .unbounded)
        let id = UUID()
        if isClosed { continuation.finish() } else { subscribers[id] = continuation }
        continuation.onTermination = { [weak self] _ in Task { await self?.unsubscribe(id) } }
        return stream
    }

    static let markMethod = "$/marca"

    /// Põe uma marca no fluxo: quem a lê já tratou tudo o que chegou antes. Devolve `false` com o canal fechado.
    func mark(_ id: String) -> Bool {
        guard !isClosed else { return false }
        for (_, s) in subscribers { s.yield(.notification(method: Self.markMethod, params: .string(id))) }
        return true
    }

    private func unsubscribe(_ id: UUID) { subscribers[id] = nil }

    public func request(_ method: String, _ params: JSONValue = .object([:]), timeout: Double = 30) async throws -> JSONValue {
        guard !isClosed else { throw JSONRPCError.closed }
        let id = nextID
        nextID += 1
        let message: JSONValue = ["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params]
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                try transport.send(String(decoding: try message.data(), as: UTF8.self))
            } catch {
                pending[id] = nil
                continuation.resume(throwing: error)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                await self?.expire(id)
            }
        }
    }

    public func notify(_ method: String, _ params: JSONValue? = nil) throws {
        var message: [String: JSONValue] = ["jsonrpc": "2.0", "method": .string(method)]
        if let params { message["params"] = params }
        try transport.send(String(decoding: try JSONValue.object(message).data(), as: UTF8.self))
    }

    public func respond(to id: JSONValue, result: JSONValue) throws {
        let message: JSONValue = ["jsonrpc": "2.0", "id": id, "result": result]
        try transport.send(String(decoding: try message.data(), as: UTF8.self))
    }

    public func respond(to id: JSONValue, error: JSONRPCError) throws {
        let message: JSONValue = ["jsonrpc": "2.0", "id": id,
                                  "error": ["code": .number(Double(error.code)), "message": .string(error.message)]]
        try transport.send(String(decoding: try message.data(), as: UTF8.self))
    }

    public func close() {
        transport.close()
        closeAll()
    }

    private func expire(_ id: Int) {
        pending.removeValue(forKey: id)?.resume(throwing: JSONRPCError.timeout)
    }

    private func closeAll() {
        isClosed = true
        for (_, c) in pending { c.resume(throwing: JSONRPCError.closed) }
        pending = [:]
        for (_, s) in subscribers { s.finish() }
        subscribers = [:]
    }

    private func receive(_ line: String) {
        guard let data = line.data(using: .utf8), let message = try? JSONValue.parse(data) else { return }
        let method = message["method"]?.string
        let idValue = message["id"]
        if let method {
            let params = message["params"] ?? .null
            let event: ServerMessage = if let idValue, !idValue.isNull {
                .request(id: idValue, method: method, params: params)
            } else {
                .notification(method: method, params: params)
            }
            for (_, s) in subscribers { s.yield(event) }
            return
        }
        guard let n = idValue?.number, let c = pending.removeValue(forKey: Int(n)) else { return }
        if let error = message["error"] {
            c.resume(throwing: JSONRPCError(code: Int(error["code"]?.number ?? -1), message: error["message"]?.string ?? "Erro"))
        } else {
            c.resume(returning: message["result"] ?? .null)
        }
    }
}

/// Transporte real: processo filho com stdin/stdout em pipes e ambiente saneado.
public final class ProcessLineTransport: LineTransport, @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var continuation: AsyncStream<String>.Continuation?
    public let incoming: AsyncStream<String>
    /// Últimas linhas de stderr, sem conteúdo sensível conhecido, para diagnóstico.
    public private(set) var diagnostics: [String] = []

    public init(executable: String, arguments: [String], workingDirectory: String? = nil,
                environment: [String: String] = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)) throws {
        let (stream, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        incoming = stream
        self.continuation = continuation
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = EnvironmentSanitizer.sanitize(environment)
        if let workingDirectory { process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory) }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { return }
            self?.consume(data)
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            guard let self, !text.isEmpty else { return }
            self.lock.withLock {
                self.diagnostics.append(contentsOf: text.split(separator: "\n").map { DiagnosticRedactor.redact(String($0)) })
                if self.diagnostics.count > 50 { self.diagnostics.removeFirst(self.diagnostics.count - 50) }
            }
        }
        process.terminationHandler = { [weak self] _ in
            self?.output.fileHandleForReading.readabilityHandler = nil
            self?.errors.fileHandleForReading.readabilityHandler = nil
            self?.lock.withLock { self?.continuation?.finish(); self?.continuation = nil }
        }
        try process.run()
    }

    private func consume(_ data: Data) {
        lock.withLock {
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if !line.isEmpty { continuation?.yield(String(decoding: line, as: UTF8.self)) }
            }
        }
    }

    public func send(_ line: String) throws {
        guard process.isRunning else { throw JSONRPCError.closed }
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    public func close() {
        if process.isRunning { process.terminate() }
    }

    deinit { close() }
}

/// Oculta padrões de credenciais em textos de diagnóstico.
public enum DiagnosticRedactor {
    public static func redact(_ text: String) -> String {
        var t = text
        let key = #"(?:api[_-]?key|token|secret|password|passwd|pat|private[_-]?key|secret[_-]?access[_-]?key|database[_-]?ur[li]|connection[_-]?string)"#
        let patterns = [
            #"(?i)(bearer\s+)[A-Za-z0-9\-\._~\+\/]+=*"#,
            #"(?i)(authorization:\s*basic\s+)[A-Za-z0-9\+\/]+=*"#,
            // Consome a string JSON inteira, inclusive espaços e aspas escapadas.
            #"(?i)("[\w.-]*(?:\#(key)|authorization)"\s*:\s*")(?:\\.|[^"\\])*(?=")"#,
            #"(?i)(\#(key)\s*[=:]\s*)(?:"(?:\\.|[^"\\])*"|'[^']*'|\S+)"#,
            #"github_pat_[A-Za-z0-9_]{20,}"#,
            #"[A-Za-z0-9_-]{75,76}AZDO[A-Za-z0-9_-]{4,5}"#,
            #"\b[a-z0-9]{52}\b"#,
            #"sk-[A-Za-z0-9_\-]{8,}"#, #"gh[pousr]_[A-Za-z0-9]{20,}"#, #"eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+"#,
        ]
        for p in patterns {
            if let regex = try? NSRegularExpression(pattern: p) {
                let range = NSRange(t.startIndex..., in: t)
                let template = regex.numberOfCaptureGroups > 0 ? "$1[oculto]" : "[oculto]"
                t = regex.stringByReplacingMatches(in: t, range: range, withTemplate: template)
            }
        }
        return t
    }
}
