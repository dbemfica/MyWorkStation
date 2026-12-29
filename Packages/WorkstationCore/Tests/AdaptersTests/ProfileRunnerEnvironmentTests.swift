import Testing
@testable import Adapters

@Suite("Ambiente dos comandos curtos de uma conta")
struct ProfileRunnerEnvironmentTests {
    private let base = ProcessRunner(environment: ["PATH": "/usr/bin:/bin", "OUTRA": "mantida",
                                                   "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/simulado/a", "CODEX_SQLITE_HOME": "/simulado/b"])

    /// O processo local só devolve um status: nenhuma CLI de agente é aberta e nenhum valor é impresso.
    private func passes(_ check: String, _ runner: any CommandRunning, extra: [String: String]? = nil) async throws -> Bool {
        let result = if let extra {
            try await runner.run("/bin/sh", ["-c", check], workingDirectory: nil, timeout: 5, environment: extra)
        } else {
            try await runner.run("/bin/sh", ["-c", check], workingDirectory: nil, timeout: 5)
        }
        return result.exitCode == 0
    }

    @Test("as variáveis herdadas que levariam a outra pasta não chegam ao comando")
    func dropsRedirects() async throws {
        let runner = ProfileRunner(base: base, profile: ["CLAUDE_CONFIG_DIR": "/simulado/conta"])
        let kept = #"test "$OUTRA" = mantida && test "$CLAUDE_CONFIG_DIR" = /simulado/conta"#
        let dropped = #"test -z "${CLAUDE_SECURESTORAGE_CONFIG_DIR+x}" && test -z "${CODEX_SQLITE_HOME+x}""#
        #expect(try await passes(kept, runner))
        #expect(try await passes(dropped, runner))
        #expect(try await passes(kept + #" && test "$EXTRA" = 1"#, runner, extra: ["EXTRA": "1"]))
        #expect(try await passes(dropped, runner, extra: ["EXTRA": "1"]))
    }

    @Test("o perfil padrão continua com o ambiente herdado")
    func defaultProfileKeepsTheEnvironment() async throws {
        #expect(try await passes(#"test "$CODEX_SQLITE_HOME" = /simulado/b"#, base))
    }
}
