import Foundation
import Testing
@testable import Adapters

/// O comando só conclui com a saída inteira: a leitura corre numa fila e o aviso de término em outra.
@Suite("Saída dos comandos curtos", .serialized)
struct ProcessRunnerOutputTests {
    /// Lê o canal e demora a entregar, para o processo terminar antes de a saída ser guardada.
    private func slowRunner(drainLimit: Double = 1) -> ProcessRunner {
        var runner = ProcessRunner()
        runner.drainLimit = drainLimit
        runner.read = { handle in
            let data = handle.availableData
            Thread.sleep(forTimeInterval: 0.1)
            return data
        }
        return runner
    }

    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    @Test("a saída lida e ainda não guardada quando o processo termina não se perde")
    func keepsOutputInFlightAtTermination() async throws {
        let result = try await slowRunner().run("/bin/sh", ["-c", "echo saida; echo erro >&2"], workingDirectory: nil, timeout: 30)
        #expect(result == CommandResult(exitCode: 0, stdout: "saida\n", stderr: "erro\n"))
    }

    @Test("esgotar a espera pelos canais não descarta o que o processo já escreveu")
    func keepsOutputWhenDrainLimitExpires() async throws {
        let result = try await slowRunner(drainLimit: 0)
            .run("/usr/bin/head", ["-c", "150000", "/dev/zero"], workingDirectory: nil, timeout: 30)
        #expect(result.exitCode == 0)
        #expect(result.stdout.utf8.count == 150_000)
    }

    @Test("um neto que herda os canais não prende o resultado")
    func grandchildDoesNotHoldTheResult() async throws {
        var runner = ProcessRunner()
        runner.drainLimit = 0.2
        let result = try await runner.run("/bin/sh", ["-c", "/bin/sleep 5 & echo $!"], workingDirectory: nil, timeout: 30)
        let grandchild = try #require(pid_t(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(isAlive(grandchild))
        kill(grandchild, SIGKILL)
    }

    @Test("um neto que herda os canais não prende o tempo limite")
    func grandchildDoesNotHoldTheTimeout() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // `terminate()` alcança o grupo inteiro; o neto ignora o sinal para continuar com os canais abertos.
        let script = "(trap '' TERM; exec /bin/sleep 6) & echo $! > \"$0\"; wait"
        await #expect(throws: CommandError.timedOut(seconds: 1)) {
            try await ProcessRunner().run("/bin/sh", ["-c", script, file.path],
                                          workingDirectory: nil, timeout: 1)
        }
        let text = try String(contentsOf: file, encoding: .utf8)
        let grandchild = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(isAlive(grandchild))
        kill(grandchild, SIGKILL)
    }

    @Test("a falha ao abrir o processo encerra os canais e devolve o erro")
    func launchFailureClosesChannels() async throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        do {
            _ = try await ProcessRunner().run("/usr/bin/true", [], workingDirectory: missing, timeout: 30)
            Issue.record("deveria falhar ao abrir")
        } catch let CommandError.launchFailed(message) {
            #expect(!message.isEmpty)
        }
    }

    @Test("comandos concorrentes entregam sempre a saída")
    func concurrentCommandsKeepTheirOutput() async throws {
        let lost = try await withThrowingTaskGroup(of: Int.self) { group in
            for worker in 0..<4 {
                group.addTask {
                    var lost = 0
                    for index in 0..<50 {
                        let text = "\(worker)-\(index)"
                        let result = try await ProcessRunner().run("/bin/echo", [text], workingDirectory: nil, timeout: 30)
                        if result.stdout != text + "\n" { lost += 1 }
                    }
                    return lost
                }
            }
            return try await group.reduce(0, +)
        }
        #expect(lost == 0)
    }
}
