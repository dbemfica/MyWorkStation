import AppKit
import Testing
import Adapters
import Application
import Domain

@MainActor
@Suite("Copiar arquivos gerados")
struct GeneratedFilesCopyTests {
    static let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        .representation(using: .png, properties: [:])!

    private final class Copies { var items: [CopiedItem] = [] }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("copiar-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func make(succeeds: Bool = true) async -> (AppModel, Copies) {
        let model = await TestModel.make(connecting: TestModel.agent)
        let copies = Copies()
        model.generatedFiles = GeneratedFilesStore(locator: GeneratedFileLocator())
        model.conversationActions = ConversationActions(copy: { _ in false }, copyItem: { copies.items.append($0); return succeeds },
                                                        speech: MuteVoice())
        return (model, copies)
    }

    private final class MuteVoice: ConversationSpeech {
        func speak(_ text: String, completion: @escaping @MainActor () -> Void) -> Bool { false }
        func stop() {}
    }

    /// Sessão com um turno terminado, a resposta e uma imagem gerada.
    private func restore(_ model: AppModel, folder: URL, answer: String, savedPath: String = "") throws -> (SessionID, ConversationTurn) {
        let run = RunID("turno")
        var session = AgentSession(title: "Sintética", project: "Exemplo",
                                   selection: AgentSelection(providerID: TestModel.agent, modelID: "sintetico"), status: .completed)
        session.workingDirectory = folder.path
        var prompt = Message(role: .user, text: "Gere", runID: run)
        prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
        prompt.turnTiming?.finish(.completed, at: Date())
        session.messages = [prompt, Message(role: .agent, text: answer, runID: run)]
        var image = ActivityItem(id: "imagem", runID: run, kind: .imageGeneration, title: "Imagem", output: savedPath, state: .completed)
        image.previewImage = Self.png
        session.activities = [image]
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        let turn = try #require(ConversationTurn.blocks(in: session, hideActivity: true).lazy.compactMap { block in
            if case .turn(let turn) = block { turn } else { nil }
        }.first)
        return (session.id, turn)
    }

    @Test("a imagem copiada é a original, e a prévia só quando o original não existe")
    func imagePrefersTheOriginal() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("imagem.png")
        try Self.png.write(to: original)
        let (model, copies) = await make()
        let (id, turn) = try restore(model, folder: folder, answer: "Pronto", savedPath: original.path)
        var shown = try #require(turn.generatedImages.first)
        shown.replaceOutput("")

        model.copyGeneratedImage(shown, in: id)
        #expect(model.toast == "Imagem copiada")
        try FileManager.default.removeItem(at: original)
        model.copyGeneratedImage(shown, in: id)
        #expect(copies.items == [.file(original), .image(Self.png)])
    }

    @Test("documento citado vira cartão com uma só busca, sem repetir a imagem já mostrada")
    func turnListsDocumentsOnce() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("imagem.png")
        try Self.png.write(to: image)
        try Data("sintético".utf8).write(to: folder.appendingPathComponent("relatório.pdf"))
        let (model, copies) = await make()
        let (id, turn) = try restore(model, folder: folder, answer: "Veja `relatório.pdf` e `\(image.path)`.", savedPath: image.path)
        let key = try #require(model.generatedFilesKey(turn, in: id))

        let files = await model.generatedFiles(turn, key: key)
        #expect(files.map(\.name) == ["relatório.pdf"])
        #expect(await model.generatedFiles(turn, key: key) == files)
        #expect(model.generatedFiles.searches == 1)

        let file = try #require(files.first)
        model.copyGeneratedFile(file)
        #expect(model.toast == "Arquivo copiado")
        try FileManager.default.removeItem(atPath: file.path)
        model.copyGeneratedFile(file)
        #expect(model.toast == "O arquivo não existe mais.")
        #expect(copies.items.count == 1)
    }

    @Test("falha da área de transferência é avisada")
    func reportsFailure() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("let a = 1".utf8).write(to: folder.appendingPathComponent("a.swift"))
        let (model, _) = await make(succeeds: false)
        let (id, turn) = try restore(model, folder: folder, answer: "Pronto")
        model.copyGeneratedImage(try #require(turn.generatedImages.first), in: id)
        #expect(model.toast == "Não foi possível copiar a imagem.")
        await model.copyTurnFile("a.swift", prompt: turn.promptID, in: id)
        #expect(model.toast == "Não foi possível copiar o arquivo.")
        await model.copyTurnFile("sumiu.swift", prompt: turn.promptID, in: id)
        #expect(model.toast == "O arquivo não existe mais.")
    }

    /// Área de transferência própria do teste; a do Mac não é lida nem escrita.
    @Test("o que foi copiado entra no compositor ao colar")
    func copiedItemsPasteIntoTheComposer() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = folder.appendingPathComponent("relatório final.pdf")
        try Data("sintético".utf8).write(to: pdf)
        let (model, _) = await make()
        let (id, _) = try restore(model, folder: folder, answer: "Pronto")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("copiar-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        #expect(CopiedItem.file(pdf).write(to: pasteboard))
        guard case .files(let urls)? = SubmitTextView.attachment(from: pasteboard, largeTextOnly: true) else {
            Issue.record("deveria colar um arquivo"); return
        }
        model.attach(urls, to: id)
        #expect(model.sessions.session(id)?.context.map(\.externalID) == [pdf.path])

        let jpeg = try #require(NSBitmapImageRep(data: Self.png)?.representation(using: .jpeg, properties: [:]))
        #expect(CopiedItem.image(jpeg).write(to: pasteboard))
        guard case .image(let data)? = SubmitTextView.attachment(from: pasteboard, largeTextOnly: true) else {
            Issue.record("deveria colar uma imagem"); return
        }
        model.attachImage(data, to: id)
        #expect(model.sessions.session(id)?.draftAttachments.map(\.mediaType) == ["image/png"])
        #expect(!CopiedItem.image(Data("não é imagem".utf8)).write(to: pasteboard))
    }
}
