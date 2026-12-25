import Foundation
import Domain
import Application

/// Arquivos sintéticos por pasta; `hold` segura a resposta até `release`.
public final class FakeProjectFiles: ProjectFilesPort, @unchecked Sendable {
    private let lock = NSLock()
    private let folders: [String: [String]]
    private var _reads: [String] = []
    private var held: Set<String> = []

    public init(_ folders: [String: [String]]) { self.folders = folders }

    public var reads: [String] { lock.withLock { _reads } }
    public func hold(_ directory: String) { lock.withLock { _ = held.insert(directory) } }
    public func release(_ directory: String) { lock.withLock { _ = held.remove(directory) } }

    public func files(in directory: String) async throws -> [String] {
        lock.withLock { _reads.append(directory) }
        while lock.withLock({ held.contains(directory) }) { try? await Task.sleep(for: .milliseconds(2)) }
        return folders[directory] ?? []
    }
}

/// Comando simulado: o teste emite a saída e escolhe o código.
public final class FakeShellExecution: ShellExecution, @unchecked Sendable {
    public let output: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var code: Int32 = 0
    private var _terminated = false

    public init() { (output, continuation) = AsyncStream.makeStream(of: String.self) }

    public var terminated: Bool { lock.withLock { _terminated } }
    public var exitCode: Int32 { get async { lock.withLock { code } } }
    public func emit(_ text: String) { continuation.yield(text) }
    public func finish(_ code: Int32) {
        lock.withLock { self.code = code }
        continuation.finish()
    }
    public func terminate() async {
        lock.withLock { _terminated = true; code = 143 }
        continuation.finish()
    }
}

public final class FakeShellPort: ShellCommandPort, @unchecked Sendable {
    public struct Start: Hashable, Sendable {
        public var command: String
        public var directory: String
        public var shell: String
        public init(command: String, directory: String, shell: String) {
            self.command = command
            self.directory = directory
            self.shell = shell
        }
    }

    private let lock = NSLock()
    private var _started: [Start] = []
    private var _last: FakeShellExecution?
    public var failure: NormalizedError?

    public init() {}

    public var started: [Start] { lock.withLock { _started } }
    public var last: FakeShellExecution? { lock.withLock { _last } }

    public func start(_ command: String, directory: String, shell: String) async throws -> any ShellExecution {
        if let failure { throw failure }
        let execution = FakeShellExecution()
        lock.withLock {
            _started.append(Start(command: command, directory: directory, shell: shell))
            _last = execution
        }
        return execution
    }
}
