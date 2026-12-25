import Foundation
import Testing
@testable import Adapters

/// Comando curto terminado não pode segurar processo e canais até o tempo limite:
/// um app aberto pelo Finder tem só 256 descritores.
@Suite("Recursos dos comandos curtos", .serialized)
struct ProcessRunnerResourcesTests {
    private func openDescriptors() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count }

    @Test("40 comandos terminados devolvem os descritores antes do tempo limite")
    func finishedCommandsReleaseTheirPipes() async throws {
        let before = try openDescriptors()
        for _ in 0..<40 { _ = try await ProcessRunner().run("/usr/bin/true", [], workingDirectory: nil, timeout: 120) }
        // Outras suítes rodam junto e abrem alguns descritores; os 40 comandos presos somariam 80.
        var after = try openDescriptors()
        for _ in 0..<200 where after - before >= 40 {
            try await Task.sleep(for: .milliseconds(10))
            after = try openDescriptors()
        }
        #expect(after - before < 40)
    }
}
