import AppKit
import Foundation
import Synchronization
import Testing
import Adapters
import Application
import Domain
import TestSupport

/// Arquivos, espelhamento e diff do Git: resultado atrasado não aparece no lugar errado, e nada roda sem tela.
@MainActor
@Suite("Ferramentas do painel e Git sob demanda")
struct SidePanelToolsTests {
    /// Leituras que só terminam quando o teste libera cada caminho.
    private final class Disk: Sendable {
        let open = Mutex<Set<String>>([])
        let writes = Mutex<[String]>([])
        func release(_ path: String) { _ = open.withLock { $0.insert(path) } }
        var source: FileSource {
            FileSource(list: { _ in [] }, read: { path in
                while !self.open.withLock({ $0.contains(path) }) { try? await Task.sleep(for: .milliseconds(2)) }
                return path == "/binario" ? .notice("Arquivo binário") : .text("conteúdo de \(path)")
            }, write: { text, path in self.writes.withLock { $0.append("\(path)=\(text)") } })
        }
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(condition())
    }

    @Test("leitura atrasada de A não aparece em B nem apaga a edição de B")
    func lateReadIsDropped() async throws {
        let disk = Disk()
        let editor = FileEditorModel(source: disk.source)
        let a = Task { await editor.open("/a") }
        await settle { editor.path == "/a" }
        #expect(editor.canSave == false)
        let b = Task { await editor.open("/b") }
        await settle { editor.path == "/b" }
        disk.release("/b")
        await b.value
        editor.text = "editado"
        disk.release("/a")
        await a.value
        #expect(editor.text == "editado")
        #expect(editor.canSave)
        try await editor.save()
        #expect(disk.writes.withLock { $0 } == ["/b=editado"])
        #expect(editor.canSave == false)
        disk.release("/binario")
        await editor.open("/binario")
        #expect(editor.notice == "Arquivo binário")
        #expect(editor.canSave == false)
    }

    @Test("a fonte local lista pastas primeiro, sem as ocultas, e recusa arquivo grande ou binário")
    func localSourceKeepsTheRules() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["zeta", ".git", "node_modules"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("oi".utf8).write(to: root.appendingPathComponent("B.txt"))
        try Data([0xFF, 0xFE, 0x00]).write(to: root.appendingPathComponent("a.bin"))
        try Data(count: 1_048_577).write(to: root.appendingPathComponent("c.txt"))
        let source = FileSource.local
        #expect(await source.list(root).map(\.lastPathComponent) == ["zeta", "a.bin", "B.txt", "c.txt"])
        #expect(await source.read(root.appendingPathComponent("B.txt").path) == .text("oi"))
        #expect(await source.read(root.appendingPathComponent("a.bin").path) == .notice("Arquivo binário: abra num app próprio."))
        #expect(await source.read(root.appendingPathComponent("c.txt").path) == .notice("Arquivo grande demais para o visualizador (mais de 1 MB)."))
        #expect(await source.read(root.appendingPathComponent("zeta").path) == .notice("Pasta."))
    }

    @Test("quadro e erro atrasados do dispositivo anterior não aparecem no novo")
    func lateFrameIsDropped() async {
        let mirror = DeviceMirror()
        let open = Mutex(false)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aC1sAAAAASUVORK5CYII=")!
        func device(_ id: String) -> DeviceTarget { DeviceTarget(id: id, name: id, platform: .iOSSimulator, isRunning: true) }
        nonisolated(unsafe) var started = false
        for fails in [false, true] {
            open.withLock { $0 = false }
            started = false
            let old = Task {
                await mirror.run(device("a"), interval: .milliseconds(5)) { _ in
                    started = true
                    while !open.withLock({ $0 }) { await Task.yield() }
                    if fails { throw CancellationError() }
                    return png
                }
            }
            await settle { started }
            old.cancel()
            mirror.show(device("b"))
            open.withLock { $0 = true }
            await old.value
            #expect(mirror.frame == nil)
            #expect(mirror.error == nil)
        }
        let live = Task { await mirror.run(device("b"), interval: .milliseconds(5)) { _ in png } }
        await settle { mirror.frame != nil }
        live.cancel()
        await live.value
        mirror.show(device("b"))
        #expect(mirror.frame != nil)
        mirror.show(device("a"))
        #expect(mirror.frame == nil)
    }

    private final class Runner: CommandRunning, Sendable {
        let diffs = Mutex(0)
        func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
            if arguments.contains("rev-parse") { return CommandResult(exitCode: 0, stdout: "\(workingDirectory ?? "")\n", stderr: "") }
            if arguments.contains("status") {
                return CommandResult(exitCode: 0, stdout: "# branch.head main\u{0}1 .M N... 100644 100644 100644 aaaa aaaa a.txt\u{0}", stderr: "")
            }
            if arguments.contains("diff") {
                let n = diffs.withLock { $0 += 1; return $0 }
                return CommandResult(exitCode: 0, stdout: "diff --git a/a.txt b/a.txt\n@@ -1 +1 @@\n-a\n+\(n)\n", stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
    }

    @Test("sem a tela de Git, a atualização periódica não consulta o diff; abrir a tela atualiza")
    func diffIsLoadedOnlyWhenVisible() async throws {
        let runner = Runner()
        let git = GitController(git: LocalGit(runner: runner))
        await git.setWorkspace("/sintetico")
        let root = try #require(git.repository)
        let change = try #require(git.statuses[root]?.changes.first)
        await git.showDiff()
        await git.select(change, at: root)
        #expect(git.diff != nil)
        git.hideDiff()
        let before = runner.diffs.withLock { $0 }
        for _ in 0..<3 { await git.refresh(quietly: true) }
        #expect(runner.diffs.withLock { $0 } == before)
        #expect(git.count == 1)
        await git.showDiff()
        #expect(runner.diffs.withLock { $0 } > before)
        #expect(git.diff != nil)
    }
}

extension SidePanelToolsTests {
    @Test("com a janela coberta o espelho não captura nem acorda, descarta o quadro tardio e volta quando ela aparece")
    func hiddenWindowDoesNotCapture() async throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aC1sAAAAASUVORK5CYII=")!
        let device = DeviceTarget(id: "a", name: "a", platform: .iOSSimulator, isRunning: true)
        let pace = VirtualPace(), open = Mutex(true), captures = Mutex(0)
        let store = DeviceMirrorStore(scheduler: pace) { _ in
            captures.withLock { $0 += 1 }
            while !open.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(1)) }
            return png
        }
        let mirror = store.mirror(for: device)
        #expect(store.mirror(for: device) === mirror, "dois painéis do mesmo dispositivo dividem a captura")
        let round = try #require(mirror.round)
        @MainActor func count() -> Int { captures.withLock { $0 } }

        round.use(by: "a", .covered)
        round.use(by: "b", .hidden)
        pace.advance(by: .seconds(60))
        #expect(count() == 0 && pace.wakeups == 0 && !round.isRunning)

        // Aparece: captura já, e depois no ritmo da janela mais ativa.
        round.use(by: "a", .visible)
        await settle { mirror.frame != nil && !round.isRunning }
        pace.advance(by: .milliseconds(4_999))
        #expect(!round.isRunning && count() == 1)
        round.use(by: "b", .focused)
        await settle { count() == 2 && !round.isRunning }
        pace.advance(by: .milliseconds(1_999))
        #expect(!round.isRunning)

        // Encobrir no meio da captura: o quadro que chega depois não entra.
        open.withLock { $0 = false }
        let frame = mirror.frame
        pace.advance(by: .milliseconds(1))
        await settle { count() == 3 }
        round.use(by: "a", .hidden)
        round.use(by: "b", .hidden)
        open.withLock { $0 = true }
        await settle { !round.isRunning }
        #expect(mirror.frame === frame && pace.pending == 0)
        round.release("a")
        round.release("b")
        #expect(!round.isUsed)
    }
}
