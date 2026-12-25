import AppKit
import Testing
import Adapters
import Application
import Domain

@MainActor
@Suite("Ampliar imagem")
struct ImagePreviewTests {
    private func file(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ampliar-\(UUID().uuidString).png")
        try data.write(to: url)
        return url
    }

    @Test("a imagem salva como arquivo abre ampliada, e o arquivo apagado gera aviso")
    func opensGeneratedFile() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
        let url = try file(GeneratedFilesCopyTests.png)
        let generated = GeneratedFile(path: url.path, byteCount: GeneratedFilesCopyTests.png.count)

        model.openGeneratedFile(generated)
        #expect(model.imagePreview?.title == url.lastPathComponent)
        #expect(model.imagePreview?.source == .local(.file(path: url.path, byteCount: generated.byteCount)))

        model.imagePreview = nil
        try FileManager.default.removeItem(at: url)
        model.openGeneratedFile(generated)
        #expect(model.imagePreview == nil)
        #expect(model.toast == "O arquivo não existe mais.")
    }

    @Test("a imagem gerada abre pelo original, e pela prévia só quando ele não existe")
    func prefersTheOriginal() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
        let url = try file(GeneratedFilesCopyTests.png)
        var item = ActivityItem(id: "imagem", runID: RunID("turno"), kind: .imageGeneration, title: "Imagem", input: "Uma caneta",
                                output: url.path, state: .completed)
        item.previewImage = GeneratedFilesCopyTests.png
        var session = AgentSession(title: "Sintética", project: "Exemplo",
                                   selection: AgentSelection(providerID: TestModel.agent, modelID: "sintetico"))
        session.activities = [item]
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        // O bloco do turno não carrega a saída da ação.
        var shown = item
        shown.replaceOutput("")

        model.openGeneratedImage(shown, in: session.id)
        guard case .local(.file(let path, _))? = model.imagePreview?.source else { Issue.record("deveria abrir o original"); return }
        #expect(path == url.path)
        #expect(model.imagePreview?.title == "Uma caneta")

        try FileManager.default.removeItem(at: url)
        model.openGeneratedImage(shown, in: session.id)
        #expect(model.imagePreview?.source == .local(.data(GeneratedFilesCopyTests.png)))
    }

    @Test("a modal acompanha a janela, entre um mínimo e um máximo")
    func sheetFollowsTheWindow() {
        #expect(ImagePreview.sheetSize(in: CGSize(width: 1280, height: 820)) == CGSize(width: 1160, height: 700))
        #expect(ImagePreview.sheetSize(in: .zero) == ImagePreview.minimumSheet)
        #expect(ImagePreview.sheetSize(in: CGSize(width: 9000, height: 9000)) == ImagePreview.maximumSheet)
    }
}
