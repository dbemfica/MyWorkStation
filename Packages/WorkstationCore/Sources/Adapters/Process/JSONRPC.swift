import Foundation
import Domain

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

    /// Mensagem para mostrar: a do app nas falhas daqui, a do servidor nas respostas dele.
    var text: AppText {
        switch self {
        case .closed: AppText("rpc.closed", "O processo encerrou a conexão.")
        case .timeout: AppText("rpc.timeout", "Tempo esgotado aguardando a resposta.")
        default: .verbatim(DiagnosticRedactor.redact(message))
        }
    }

    /// O servidor respondeu ao pedido. Queda e tempo esgotado são falhas daqui: não dizem se ele chegou.
    var isAnswer: Bool { self != .closed && self != .timeout }

    /// O servidor não conhece o método. O Codex responde "unknown variant" em vez de -32601.
    var deniesMethod: Bool { code == -32601 || (code == -32600 && message.contains("unknown variant")) }

    /// O servidor respondeu que a conversa pedida não existe. Cada CLI usa um código e uma frase.
    var deniesSession: Bool {
        guard isAnswer else { return false }
        if code == -32002 { return true }
        let text = message.lowercased()
        return ["session not found", "thread not found", "no rollout found", "invalid session id"].contains { text.contains($0) }
    }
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
    private var recentErrors: [String] = []
    private let continuation: AsyncStream<String>.Continuation
    /// Termina quando o processo encerra e os canais chegam ao fim. Uma última linha sem quebra também é entregue.
    public let incoming: AsyncStream<String>
    /// Últimas linhas de stderr, sem conteúdo sensível conhecido, para diagnóstico. Completas quando `incoming` termina.
    public var diagnostics: [String] { lock.withLock { recentErrors } }

    public convenience init(executable: String, arguments: [String], workingDirectory: String? = nil,
                            environment: [String: String] = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)) throws {
        try self.init(executable: executable, arguments: arguments, workingDirectory: workingDirectory, environment: environment,
                      read: { $0.availableData })
    }

    /// `read` é a costura dos testes: leitura de um canal com dados disponíveis.
    /// `drainLimit` limita a espera pelo fim dos canais depois que o processo termina. Só se esgota quando outro processo herdou um canal.
    init(executable: String, arguments: [String], workingDirectory: String? = nil,
         environment: [String: String] = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment),
         read: @escaping @Sendable (FileHandle) -> Data, drainLimit: Double = 1) throws {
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
        let lines = ChannelReader(output.fileHandleForReading, read: read) { [weak self] in self?.consume($0) }
        let diagnostics = ChannelReader(errors.fileHandleForReading, read: read) { [weak self] in self?.diagnose($0) }
        // As linhas só terminam com três avisos: o fim de cada canal e o término do processo.
        let pending = DispatchGroup()
        pending.enter()
        lines.start(pending)
        diagnostics.start(pending)
        pending.notify(queue: .global()) { [weak self] in
            self?.deliverLastLine()
            continuation.finish()
        }
        process.terminationHandler = { [weak lines, weak diagnostics] _ in
            pending.leave()
            // Um neto pode herdar os canais e mantê-los abertos: a espera pelo fim deles tem limite.
            DispatchQueue.global().asyncAfter(deadline: .now() + drainLimit) { [weak lines, weak diagnostics] in
                lines?.stop()
                diagnostics?.stop()
            }
        }
        do { try process.run() } catch {
            lines.stop()
            diagnostics.stop()
            pending.leave()
            throw error
        }
    }

    private func consume(_ data: Data) {
        lock.withLock {
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if !line.isEmpty { continuation.yield(String(decoding: line, as: UTF8.self)) }
            }
        }
    }

    /// O processo pode sair sem a última quebra de linha. Uma mensagem inteira chega a quem lê;
    /// uma cortada ao meio não é JSON válido, e quem lê já a descarta.
    private func deliverLastLine() {
        lock.withLock {
            if !buffer.isEmpty { continuation.yield(String(decoding: buffer, as: UTF8.self)) }
            buffer = Data()
        }
    }

    private func diagnose(_ data: Data) {
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map { DiagnosticRedactor.redact(String($0)) }
        lock.withLock {
            recentErrors.append(contentsOf: lines)
            if recentErrors.count > 50 { recentErrors.removeFirst(recentErrors.count - 50) }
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

/// Repassa os dados de um canal, em ordem, até o fim dele ou até `stop()`, e avisa o grupo uma única vez.
/// Ler e repassar ocorrem sob a mesma trava: quando o aviso sai, tudo o que foi lido já foi repassado.
private final class ChannelReader: @unchecked Sendable {
    /// Capacidade máxima de um canal no macOS.
    private static let capacity = 65_536
    private let handle: FileHandle
    private let read: @Sendable (FileHandle) -> Data
    private let receive: @Sendable (Data) -> Void
    private let lock = NSLock()
    private var pending: DispatchGroup?

    init(_ handle: FileHandle, read: @escaping @Sendable (FileHandle) -> Data, receive: @escaping @Sendable (Data) -> Void) {
        self.handle = handle
        self.read = read
        self.receive = receive
    }

    func start(_ group: DispatchGroup) {
        group.enter()
        lock.withLock { pending = group }
        // O ciclo com o canal se desfaz em `finish`.
        handle.readabilityHandler = { _ in
            self.finish(unless: { self.forwardChunk() > 0 })
        }
    }

    /// Encerra sem esperar o fim do canal, depois de repassar o que já estava nele.
    func stop() {
        finish(unless: {
            // Um neto pode escrever sem parar; o que o processo deixou cabe na capacidade do canal.
            var remaining = Self.capacity
            while remaining > 0, hasInput {
                let count = forwardChunk()
                if count == 0 { break }
                remaining -= count
            }
            return false
        })
    }

    /// Roda `reading` se o canal ainda está aberto e o encerra quando ela devolve `false`.
    /// Um aviso de leitura atrasado não pode ler, e bloquear, num canal já encerrado.
    private func finish(unless reading: () -> Bool) {
        let ended = lock.withLock { () -> DispatchGroup? in
            guard let group = pending, !reading() else { return nil }
            pending = nil
            return group
        }
        guard let ended else { return }
        handle.readabilityHandler = nil
        ended.leave()
    }

    /// Devolve quantos bytes repassou; zero no fim do canal.
    private func forwardChunk() -> Int {
        let chunk = read(handle)
        if !chunk.isEmpty { receive(chunk) }
        return chunk.count
    }

    private var hasInput: Bool {
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        return poll(&descriptor, 1, 0) > 0
    }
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
