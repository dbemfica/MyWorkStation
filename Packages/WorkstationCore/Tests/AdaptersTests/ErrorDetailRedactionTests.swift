import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Detalhes de erro dos adaptadores sem credenciais")
struct ErrorDetailRedactionTests {
    private let secret = "sk-ficticio" + String(repeating: "a1", count: 6)

    private func check(_ error: NormalizedError?, _ code: String, _ location: SourceLocation = #_sourceLocation) {
        let hidden = error?.recovery?.contains("[oculto]") == true
        let leaks = error?.recovery?.contains(secret) == true
        #expect(error?.code == code, sourceLocation: location)
        #expect(hidden, sourceLocation: location)
        #expect(!leaks, sourceLocation: location)
    }

    private func failure(_ body: () async throws -> Void) async -> NormalizedError? {
        do { try await body(); return nil } catch { return error as? NormalizedError }
    }

    @Test func deviceScreenshot() async {
        struct Runner: CommandRunning {
            let stderr: String
            func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
                CommandResult(exitCode: 1, stdout: "", stderr: stderr)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-erro-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let devices = LocalDevices(runner: Runner(stderr: "falhou: \(secret)\n"), xcrun: "/usr/bin/xcrun", adb: nil, temporaryFolder: folder)
        check(await failure {
            _ = try await devices.screenshot(DeviceTarget(id: "SIM", name: "iPhone", platform: .iOSSimulator, isRunning: true))
        }, "device-screenshot")
    }

    @Test func skillFiles() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("mw-erro-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let source = LocalToolsSource(home: home)
        let skills = home.appendingPathComponent(".claude/skills")
        // Sem permissão de escrita, o erro do sistema cita o nome do skill.
        try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        check(await failure {
            _ = try await source.install(provider: ConnectorID("claude-code"), name: secret, description: "", body: "x")
        }, "skill-write")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: skills.path)
        check(await failure {
            try await source.remove(SkillInfo(name: secret, description: "", path: skills.path + "/\(secret)/SKILL.md", source: ""))
        }, "skill-remove")
    }
}
