import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Arquivos do projeto e comandos do shell")
struct ComposerAdaptersTests {
    static let list = ["ls-files", "--cached", "--others", "--exclude-standard", "-z"]
    static let deleted = ["ls-files", "--deleted", "-z"]

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mw-comp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("lista o que o Git conhece, sem repetidos nem apagados")
    func gitListing() async throws {
        let runner = RecordingCommandRunner()
        runner.on(Self.list, stdout: "a b.txt\0src/ação.swift\0a b.txt\0foi.txt\0")
        runner.on(Self.deleted, stdout: "foi.txt\0")
        #expect(try await LocalProjectFiles(runner: runner).files(in: "/projeto") == ["a b.txt", "src/ação.swift"])
    }

    @Test("fora do Git, varre a pasta e pula as geradas")
    func scan() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["a.txt", "src/b.txt", "node_modules/x.js", ".git/config"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let runner = RecordingCommandRunner()
        runner.on(Self.list, stderr: "not a git repository", exit: 128)
        #expect(try await LocalProjectFiles(runner: runner).files(in: root.path).sorted() == ["a.txt", "src/", "src/b.txt"])
    }

    @Test("o shell recebe o comando inteiro num argumento e o ambiente sem credenciais")
    func launch() {
        #expect(LocalShellCommand.arguments(shell: "/bin/zsh", command: "echo 'a b' | cat") == ["/bin/zsh", "-l", "-c", "echo 'a b' | cat"])
        let environment = LocalShellCommand(environment: ["A": "1"]).childEnvironment(directory: "/p")
        #expect(environment["TERM"] == "dumb" && environment["PWD"] == "/p" && environment["A"] == "1")
    }

    @Test("caractere partido entre leituras chega inteiro")
    func utf8() {
        var decoder = UTF8Chunks()
        let bytes = Array("ação🙂".utf8)
        #expect(bytes.map { decoder.append([$0]) }.joined() == "ação🙂")
        #expect(decoder.append([0xFF, 0x41]).hasSuffix("A"))
    }

    /// Só texto sintético, num shell do sistema e numa pasta temporária, como o teste do pseudo-terminal.
    private func run(_ command: String, stopping: Bool = false) async throws -> (String, Int32) {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let execution = try await LocalShellCommand(environment: ["PATH": "/usr/bin:/bin"]).start(command, directory: root.path, shell: "/bin/sh")
        var output = ""
        for await chunk in execution.output {
            output += chunk
            if stopping { await execution.terminate() }
        }
        return (output, await execution.exitCode)
    }

    @Test("junta saída e erro e devolve o código de saída")
    func exitCode() async throws {
        let (output, code) = try await run("echo saida; echo erro >&2; exit 3")
        #expect(output == "saida\nerro\n")
        #expect(code == 3)
    }

    @Test("interromper encerra também os filhos", .timeLimit(.minutes(1)))
    func terminateGroup() async throws {
        let (_, code) = try await run("echo pronto; sleep 50 | cat", stopping: true)
        #expect(code == 128 + 15)
    }

    @Test("termina com o comando mesmo que um filho em segundo plano segure a saída", .timeLimit(.minutes(1)))
    func backgroundChild() async throws {
        let clock = ContinuousClock(), start = clock.now
        let (output, code) = try await run("sleep 6 & echo fim")
        #expect(output == "fim\n" && code == 0)
        #expect(clock.now - start < .seconds(5))
    }
}
