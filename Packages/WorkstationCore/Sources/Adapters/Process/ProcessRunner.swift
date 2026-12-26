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

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CommandResult, Error>) in
                let state = RunState()
                let outData = DataBox(), errData = DataBox()
                out.fileHandleForReading.readabilityHandler = { h in outData.append(h.availableData) }
                err.fileHandleForReading.readabilityHandler = { h in errData.append(h.availableData) }
                process.terminationHandler = { p in
                    out.fileHandleForReading.readabilityHandler = nil
                    err.fileHandleForReading.readabilityHandler = nil
                    outData.append(out.fileHandleForReading.readDataToEndOfFile())
                    errData.append(err.fileHandleForReading.readDataToEndOfFile())
                    if state.finish() {
                        if state.timedOut {
                            continuation.resume(throwing: CommandError.timedOut(seconds: timeout))
                        } else {
                            continuation.resume(returning: CommandResult(exitCode: p.terminationStatus,
                                                                         stdout: outData.string, stderr: errData.string))
                        }
                    }
                }
                do { try process.run() } catch {
                    if state.finish() { continuation.resume(throwing: CommandError.launchFailed(error.localizedDescription)) }
                    return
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
    private var done = false
    private(set) var timedOut = false
    func finish() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
    func markTimedOut() { lock.withLock { timedOut = true } }
}

final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) { lock.withLock { data.append(d) } }
    var string: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
