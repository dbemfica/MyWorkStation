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

    @Test("link local de imagem abre na modal, seja absoluto, file:// ou relativo à sessão")
    func opensLocalImageLinksInPreview() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let absolute = folder.appendingPathComponent("janela-ampla.png")
        let relative = folder.appendingPathComponent("janela-estreita.png")
        try GeneratedFilesCopyTests.png.write(to: absolute)
        try GeneratedFilesCopyTests.png.write(to: relative)

        let model = await TestModel.make(connecting: TestModel.agent)
        model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
        var openedExternally: [URL] = []
        model.openLocalFile = { openedExternally.append($0); return true }

        var session = AgentSession(title: "Sintética", project: "Exemplo",
                                   selection: AgentSelection(providerID: TestModel.agent, modelID: "sintetico"))
        session.workingDirectory = folder.path
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])

        for (raw, expected) in [
            (absolute.path, absolute),
            (absolute.absoluteString, absolute),
            ("janela-estreita.png", relative),
        ] {
            model.imagePreview = nil
            let url = try #require(URL(string: raw), "\(raw)")
            #expect(await model.openConversationLink(url, in: session.id))
            guard case .local(.file(let path, _))? = model.imagePreview?.source else {
                Issue.record("deveria abrir a imagem para \(raw)")
                return
            }
            #expect(path == expected.path)
            #expect(model.imagePreview?.title == expected.lastPathComponent)
        }
        #expect(openedExternally.isEmpty)
    }

    @Test("link local de arquivo comum abre externamente, link ausente avisa e link web segue para o sistema")
    func handlesNonImageMissingAndRemoteLinks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("links-doc-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let note = folder.appendingPathComponent("notas.md")
        try Data("# Exemplo".utf8).write(to: note)

        let model = await TestModel.make(connecting: TestModel.agent)
        model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
        var openedExternally: [URL] = []
        var openSucceeds = true
        model.openLocalFile = { openedExternally.append($0); return openSucceeds }

        var session = AgentSession(title: "Sintética", project: "Exemplo",
                                   selection: AgentSelection(providerID: TestModel.agent, modelID: "sintetico"))
        session.workingDirectory = folder.path
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])

        let docURL = try #require(URL(string: "\(note.path):12"))
        #expect(await model.openConversationLink(docURL, in: session.id))
        #expect(model.imagePreview == nil)
        #expect(openedExternally == [note])

        openSucceeds = false
        #expect(await model.openConversationLink(docURL, in: session.id))
        #expect(model.toast == "Não foi possível abrir o arquivo.")

        let missing = try #require(URL(string: folder.appendingPathComponent("sumiu.png").path))
        #expect(await model.openConversationLink(missing, in: session.id))
        #expect(model.imagePreview == nil)
        #expect(model.toast == "O arquivo não existe mais.")

        let web = try #require(URL(string: "https://exemplo.invalid/print.png"))
        #expect(!(await model.openConversationLink(web, in: session.id)))
        #expect(model.imagePreview == nil)
        #expect(openedExternally.count == 2)
    }
}
