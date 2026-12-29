import Foundation
import Testing
@testable import Adapters

/// O canal só termina com todas as linhas: a leitura corre numa fila e o aviso de término em outra.
@Suite("Linhas do processo filho", .serialized)
struct ProcessLineTransportTests {
    /// Lê o canal e demora a entregar, para o processo terminar antes de as linhas serem repassadas.
    private static let slowRead: @Sendable (FileHandle) -> Data = { handle in
        let data = handle.availableData
        Thread.sleep(forTimeInterval: 0.1)
        return data
    }

    private func shell(_ script: String, read: @escaping @Sendable (FileHandle) -> Data = { $0.availableData },
                       drainLimit: Double = 1) throws -> ProcessLineTransport {
        try ProcessLineTransport(executable: "/bin/sh", arguments: ["-c", script], read: read, drainLimit: drainLimit)
    }

    private func lines(of transport: ProcessLineTransport) async -> [String] {
        var lines: [String] = []
        for await line in transport.incoming { lines.append(line) }
        return lines
    }

    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    @Test("as linhas lidas e ainda não repassadas quando o processo termina não se perdem")
    func keepsLinesInFlightAtTermination() async throws {
        let transport = try shell("echo um; echo dois; echo erro >&2", read: Self.slowRead)
        #expect(await lines(of: transport) == ["um", "dois"])
        #expect(transport.diagnostics == ["erro"])
    }

    @Test("esgotar a espera pelos canais não descarta nem reordena o que o processo já escreveu")
    func keepsLinesWhenDrainLimitExpires() async throws {
        // Mais do que cabe no canal: o processo só termina depois de parte da saída ter sido lida.
        let transport = try shell("exec /usr/bin/seq 1 20000", read: Self.slowRead, drainLimit: 0)
        #expect(await lines(of: transport) == (1...20_000).map(String.init))
    }

    @Test("a última linha sem quebra é entregue quando o canal termina")
    func deliversUnterminatedLastLine() async throws {
        let transport = try shell(#"printf '{"n":1}\n{"n":2}'"#)
        #expect(await lines(of: transport) == [#"{"n":1}"#, #"{"n":2}"#])
    }

    @Test("um neto que herda os canais não prende o fim das linhas")
    func grandchildDoesNotHoldTheStream() async throws {
        let transport = try shell("/bin/sleep 5 & echo $!", drainLimit: 0.2)
        let received = await lines(of: transport)
        let grandchild = try #require(received.first.flatMap { pid_t($0) })
        #expect(received.count == 1)
        #expect(isAlive(grandchild))
        kill(grandchild, SIGKILL)
    }

    @Test("fechar encerra o processo e termina as linhas")
    func closeEndsTheStream() async throws {
        let transport = try shell("echo $$; exec /bin/sleep 30")
        var iterator = transport.incoming.makeAsyncIterator()
        let child = try #require(await iterator.next().flatMap { pid_t($0) })
        transport.close()
        #expect(await iterator.next() == nil)
        #expect(!isAlive(child))
        #expect(throws: JSONRPCError.closed) { try transport.send("{}") }
    }

    @Test("soltar o transporte encerra o processo")
    func releaseEndsTheProcess() async throws {
        var transport: ProcessLineTransport? = try shell("echo $$; exec /bin/sleep 30")
        var iterator = try #require(transport).incoming.makeAsyncIterator()
        let child = try #require(await iterator.next().flatMap { pid_t($0) })
        transport = nil
        for _ in 0..<300 where isAlive(child) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!isAlive(child))
    }

    @Test("transportes encerrados ou que nem abriram devolvem os descritores")
    func finishedTransportsReleaseTheirPipes() async throws {
        func openDescriptors() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count }
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        let before = try openDescriptors()
        for _ in 0..<40 {
            _ = await lines(of: try shell("echo fim"))
            #expect(throws: (any Error).self) { try ProcessLineTransport(executable: missing, arguments: []) }
        }
        // Outras suítes rodam junto e abrem alguns descritores; os transportes presos somariam bem mais.
        var after = try openDescriptors()
        for _ in 0..<200 where after - before >= 40 {
            try await Task.sleep(for: .milliseconds(10))
            after = try openDescriptors()
        }
        #expect(after - before < 40)
    }

    @Test("processos concorrentes entregam todas as linhas e os diagnósticos")
    func concurrentProcessesKeepTheirLines() async throws {
        let lost = try await withThrowingTaskGroup(of: Int.self) { group in
            for worker in 0..<4 {
                group.addTask {
                    var lost = 0
                    for index in 0..<50 {
                        let text = "\(worker)-\(index)"
                        let transport = try shell("echo a\(text); echo b\(text); echo e\(text) >&2")
                        let received = await lines(of: transport)
                        if received != ["a" + text, "b" + text] || transport.diagnostics != ["e" + text] { lost += 1 }
                    }
                    return lost
                }
            }
            return try await group.reduce(0, +)
        }
        #expect(lost == 0)
    }
}
