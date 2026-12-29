import Foundation

/// Resultado de um comando curto (versão, status, leitura).
public struct CommandResult: Sendable, Equatable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum CommandError: Error, Equatable, Sendable {
    case notFound(String)
    case timedOut(seconds: Double)
    case launchFailed(String)
}

/// Executa comandos com executável, argumentos e diretório como valores separados.
/// Nunca usa shell para texto do usuário.
public protocol CommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult
    /// Igual, com variáveis acrescentadas ao ambiente só deste comando (ex.: `GIT_INDEX_FILE`).
    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double,
             environment: [String: String]) async throws -> CommandResult
}

extension CommandRunning {
    public func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double,
                    environment: [String: String]) async throws -> CommandResult {
        try await run(executable, arguments, workingDirectory: workingDirectory, timeout: timeout)
    }
}

public struct ProcessRunner: CommandRunning {
    public var environment: [String: String]
    /// Costura dos testes: leitura de um canal com dados disponíveis.
    var read: @Sendable (FileHandle) -> Data = { $0.availableData }
    /// Espera pelo fim dos canais depois que o processo termina. Só se esgota quando outro processo herdou um canal.
    var drainLimit: Double = 1

    public init(environment: [String: String] = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)) {
        self.environment = environment
    }

    public func run(_ executable: String, _ arguments: [String], workingDirectory: String? = nil, timeout: Double = 30) async throws -> CommandResult {
        try await run(executable, arguments, workingDirectory: workingDirectory, timeout: timeout, environment: [:])
    }

    public func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double,
                    environment extra: [String: String]) async throws -> CommandResult {
        guard FileManager.default.isExecutableFile(atPath: executable) else { throw CommandError.notFound(executable) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = EnvironmentSanitizer.sanitize(environment.merging(extra) { _, new in new })
        if let workingDirectory { process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory) }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let output = OutputChannel(out.fileHandleForReading, read: read)
        let errors = OutputChannel(err.fileHandleForReading, read: read)
        let drainLimit = drainLimit

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CommandResult, Error>) in
                let state = RunState()
                // Conclui só com três avisos: o fim de cada canal e o término do processo.
                let pending = DispatchGroup()
                pending.enter()
                output.start(pending)
                errors.start(pending)
                process.terminationHandler = { [weak output, weak errors] _ in
                    pending.leave()
                    // Um neto pode herdar os canais e mantê-los abertos: a espera pelo fim deles tem limite.
                    DispatchQueue.global().asyncAfter(deadline: .now() + drainLimit) { [weak output, weak errors] in
                        output?.stop()
                        errors?.stop()
                    }
                }
                do { try process.run() } catch {
                    output.stop()
                    errors.stop()
                    pending.leave()
                    continuation.resume(throwing: CommandError.launchFailed(error.localizedDescription))
                    return
                }
                pending.notify(queue: .global()) {
                    if state.timedOut {
                        continuation.resume(throwing: CommandError.timedOut(seconds: timeout))
                    } else {
                        continuation.resume(returning: CommandResult(exitCode: process.terminationStatus,
                                                                     stdout: output.string, stderr: errors.string))
                    }
                }
                // Referência fraca: a espera dura até o fim do tempo limite e seguraria o processo e os dois canais já encerrados.
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak process] in
                    if let process, process.isRunning { state.markTimedOut(); process.terminate() }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}

final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var expired = false
    var timedOut: Bool { lock.withLock { expired } }
    func markTimedOut() { lock.withLock { expired = true } }
}

/// Acumula a saída de um canal até o fim dele ou até `stop()`, e avisa o grupo uma única vez.
/// Ler e guardar ocorrem sob a mesma trava: quem vê o canal encerrado vê tudo o que foi lido.
final class OutputChannel: @unchecked Sendable {
    /// Capacidade máxima de um canal no macOS.
    private static let capacity = 65_536
    private let handle: FileHandle
    private let read: @Sendable (FileHandle) -> Data
    private let lock = NSLock()
    private var data = Data()
    private var pending: DispatchGroup?

    init(_ handle: FileHandle, read: @escaping @Sendable (FileHandle) -> Data) {
        self.handle = handle
        self.read = read
    }

    var string: String { lock.withLock { String(decoding: data, as: UTF8.self) } }

    func start(_ group: DispatchGroup) {
        group.enter()
        lock.withLock { pending = group }
        // O ciclo com o canal se desfaz em `finish`.
        handle.readabilityHandler = { _ in
            self.finish(unless: { self.readChunk() })
        }
    }

    /// Encerra sem esperar o fim do canal, depois de recolher o que já estava nele.
    func stop() {
        finish(unless: {
            // Um neto pode escrever sem parar; o que o processo deixou cabe na capacidade do canal.
            let limit = data.count + Self.capacity
            while data.count < limit, hasInput, readChunk() {}
            return false
        })
    }

    /// Roda `reading` se o canal ainda está aberto e o encerra quando ela devolve `false`.
    /// Leitura e encerramento ficam na mesma trava: um aviso atrasado não pode ler, e bloquear, num canal já recolhido.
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

    /// Devolve `false` no fim do canal.
    private func readChunk() -> Bool {
        let chunk = read(handle)
        data.append(chunk)
        return !chunk.isEmpty
    }

    private var hasInput: Bool {
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        return poll(&descriptor, 1, 0) > 0
    }
}
