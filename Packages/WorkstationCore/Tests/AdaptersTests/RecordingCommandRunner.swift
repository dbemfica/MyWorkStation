import Foundation
@testable import Adapters

/// Runner simulado que responde por argumentos e registra cada chamada.
final class RecordingCommandRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: CommandResult] = [:]
    private var _calls: [[String]] = []
    var calls: [[String]] { lock.withLock { _calls } }

    func on(_ args: [String], stdout: String = "", stderr: String = "", exit: Int32 = 0) {
        lock.withLock { responses[args.joined(separator: " ")] = CommandResult(exitCode: exit, stdout: stdout, stderr: stderr) }
    }

    func on(_ args: [String], fixture: String) {
        on(args, stdout: GitHubFixture.text(fixture))
    }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        let key = arguments.joined(separator: " ")
        return try lock.withLock {
            _calls.append(arguments)
            guard let r = responses[key] else { throw CommandError.notFound("sem resposta simulada: \(key)") }
            return r
        }
    }

    func called(_ prefix: [String]) -> [String]? {
        calls.first { Array($0.prefix(prefix.count)) == prefix }
    }
}

enum GitHubFixture {
    static func text(_ name: String) -> String {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/github")!
        return try! String(contentsOf: url, encoding: .utf8)
    }
}
