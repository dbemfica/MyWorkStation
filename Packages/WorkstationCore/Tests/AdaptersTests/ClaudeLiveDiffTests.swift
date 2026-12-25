import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Claude Code: diff durante a resposta")
struct ClaudeLiveDiffTests {
    private func output(tool: String, result: JSONValue, blocks: Int = 1) async throws -> String? {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "assistant", "parent_tool_use_id": .null, "session_id": "s", "uuid": "u1", "message": ["id": "m", "content": [
                ["type": "tool_use", "id": "e1", "name": .string(tool), "input": ["file_path": "/tmp/projeto/a.txt"]]]]])
            let results: [JSONValue] = (1...blocks).map { ["type": "tool_result", "tool_use_id": .string("e\($0)"), "content": "Arquivo atualizado."] }
            t.emit(["type": "user", "parent_tool_use_id": .null, "session_id": "s", "uuid": "u2", "message": ["content": .array(results)],
                    "tool_use_result": result])
            t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "s"])
        })
        var output: String?
        for try await event in h.connector.startTurn(ClaudeCodeConnectorTests.request()) {
            if case .activityCompleted(let update) = event, update.id == "e1" { output = update.output }
        }
        return output
    }

    @Test func editShowsThePatchTheCLIReports() async throws {
        let patch = try #require(try await output(tool: "Edit", result: ["filePath": "/tmp/projeto/a.txt", "structuredPatch": [
            ["oldStart": 1, "oldLines": 2, "newStart": 1, "newLines": 2, "lines": [" um", "-dois", "+2"]]]]))
        #expect(patch.contains("@@ -1,2 +1,2 @@\n um\n-dois\n+2"))
        let file = try #require(PatchFile.split(patch).first)
        #expect((file.additions, file.deletions, file.status) == (1, 1, .modified))
        #expect(file.path.hasSuffix("a.txt"))
    }

    @Test func createdFileShowsItsContent() async throws {
        let patch = try #require(try await output(tool: "Write", result: ["type": "create", "filePath": "/tmp/projeto/a.txt", "content": "um\n",
                                                                          "structuredPatch": []]))
        #expect(PatchFile.split(patch).first?.status == .added)
        #expect(PatchFile.split(patch).first?.additions == 1)
    }

    /// Com vários resultados na mesma mensagem, não dá para saber de qual ação é o diff.
    @Test func ambiguousResultKeepsTheText() async throws {
        let text = try await output(tool: "Edit", result: ["filePath": "/tmp/projeto/a.txt", "structuredPatch": [
            ["oldStart": 1, "oldLines": 1, "newStart": 1, "newLines": 1, "lines": ["-a", "+b"]]]], blocks: 2)
        #expect(text == "Arquivo atualizado.")
    }
}
