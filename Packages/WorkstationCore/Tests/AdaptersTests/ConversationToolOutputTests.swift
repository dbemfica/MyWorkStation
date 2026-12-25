import Foundation
import Testing
import Domain
@testable import Adapters

@Suite("Resultados de ferramentas na conversa")
struct ConversationToolOutputTests {
    @Test func mapsEachChangedFileToItsOwnPatch() throws {
        let item: JSONValue = [
            "id": "alteracoes", "type": "fileChange",
            "changes": [
                ["path": "Primeiro.swift", "diff": "@@ -1 +1 @@\n-antigo\n+novo"],
                ["path": "Segundo.swift", "diff": "@@ -1,1 +1,2 @@\n contexto\n+novo"]
            ]
        ]
        let activity = try #require(CodexMapping.activity(item, runID: RunID("turno")))
        let patches = PatchFile.split(activity.output)
        #expect(patches.map(\.path) == ["Primeiro.swift", "Segundo.swift"])
        #expect(patches.map(\.additions) == [1, 1])
        #expect(patches.map(\.deletions) == [1, 0])
    }

    @Test func keepsImageAndTextFromSyntheticMCPResult() throws {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aC1sAAAAASUVORK5CYII="
        let item: JSONValue = [
            "id": "imagem", "type": "mcpToolCall", "tool": "gerar_imagem",
            "arguments": ["prompt": "Uma estrela", "token": "não exibir"],
            "result": ["content": [
                ["type": "text", "text": "Imagem gerada"],
                ["type": "image", "mimeType": "image/png", "data": .string(png)]
            ]]
        ]
        var activity = try #require(CodexMapping.activity(item, runID: nil))
        activity.apply(CodexMapping.completion(item, activity: activity))
        #expect(activity.output == "Imagem gerada")
        #expect(activity.previewImage == Data(base64Encoded: png))
        #expect(activity.input == "Uma estrela")
    }
}
