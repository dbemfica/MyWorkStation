import Foundation
import Testing
import Domain

/// O diff guardado numa ação tem limite de tamanho, mas nenhum arquivo alterado pode sumir da lista por causa dele.
@Suite("Limite do diff guardado")
struct PatchLimitTests {
    private func patch(_ name: String, lines: Int) -> String {
        "diff --git a/\(name) b/\(name)\n--- a/\(name)\n+++ b/\(name)\n@@ -0,0 +1,\(lines) @@\n"
            + Array(repeating: "+linha", count: lines).joined(separator: "\n") + "\n"
    }

    @Test("o que cabe fica inteiro")
    func smallPatchIsKept() {
        let files = PatchFile.split(patch("a.txt", lines: 2) + patch("b.txt", lines: 3))
        let kept = PatchFile.split(PatchFile.joined(files, limit: 10_000))
        #expect(kept.map(\.path) == ["a.txt", "b.txt"])
        #expect(kept.map(\.additions) == [2, 3])
    }

    @Test("o arquivo grande fica só com o cabeçalho, e os outros continuam inteiros")
    func largePatchKeepsTheHeader() {
        let files = PatchFile.split(patch("grande.txt", lines: 5_000) + patch("b.txt", lines: 3))
        let text = PatchFile.joined(files, limit: 1_000)
        let kept = PatchFile.split(text)
        #expect(text.utf8.count <= 1_000)
        #expect(kept.map(\.path) == ["grande.txt", "b.txt"])
        #expect(kept.map(\.additions) == [0, 3])
    }

    @Test("nem com muitos arquivos passa do limite")
    func manyFilesRespectTheLimit() {
        let files = PatchFile.split((0..<100).map { patch("arquivo-\($0).txt", lines: 1) }.joined())
        let text = PatchFile.joined(files, limit: 1_000)
        #expect(text.utf8.count <= 1_000)
        #expect(!PatchFile.split(text).isEmpty)
    }

    @Test("retira só os caminhos já informados, pelo caminho completo")
    func removesReportedPaths() {
        let files = PatchFile.split(patch("LEIA.md", lines: 1) + patch("docs/LEIA.md", lines: 1) + patch("c.txt", lines: 1))
        let left = PatchFile.excluding(["/repo/docs/LEIA.md", "c.txt"], from: files, root: "/repo", directory: "/repo")
        #expect(left.map(\.path) == ["LEIA.md"])
        #expect(PatchFile.excluding(["c.txt"], from: files, root: "/repo", directory: "/repo/docs").count == 3)
    }

    @Test("a ação nova entra logo depois do comando, na mesma mensagem")
    func insertedNextToTheCommand() {
        var s = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: ConnectorID("x"), modelID: "m"))
        s.messages = [Message(role: .user, text: "Pedido")]
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "c1"))
        s.messages.append(Message(role: .agent, text: "Texto"))
        s.startActivity(ActivityItem(id: "c2", kind: .command, title: "c2"))
        s.insertActivity(ActivityItem(id: "f", kind: .fileChange, title: "f"), after: "c1")
        #expect(s.activities.map(\.id) == ["c1", "f", "c2"])
        #expect(s.activities[1].afterMessageID == s.messages[0].id)
        s.insertActivity(ActivityItem(id: "g", kind: .fileChange, title: "g"), after: "ausente")
        #expect(s.activities.count == 3)
    }
}
