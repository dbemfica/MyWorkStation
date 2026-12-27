import Application
import Domain
import Foundation
import Testing

@MainActor
@Suite("Atualização do card refinado")
struct RefinementPublishingTests {
    /// Sessão com a issue simulada 102 refinada, à espera da decisão.
    private func reviewed() async throws -> (AppModel, SimulatedGitHubCLI, SessionID) {
        let model = await TestModel.make(connecting: TestModel.agent, AppModel.gitHubID)
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.setProject(id, project: "Exemplo", workingDirectory: "/projeto-sintetico")
        model.sessions.setSelection(id, AgentSelection(providerID: TestModel.agent, modelID: "sim-rapido"))
        model.addReference(RepositoryReference(kind: .issue, number: 102, title: "Renovar token expirado", repository: "exemplo/simulado", state: .open,
                                               url: URL(string: "https://github.com/exemplo/simulado/issues/102")), to: id)
        model.sessions.updateDraft(id, "Implemente #102")
        #expect(model.sessions.startRefinement(id, card: try #require(model.sessions.refinementOffer(id)).cards[0]))
        try await TestModel.waitUntil("especificação") { model.sessions.projection(id)?.refinement?.phase == .reviewing }
        await model.sessions.waitUntilIdle(id)
        return (model, try #require(model.composition.simulatedGitHub), id)
    }

    private func open(_ model: AppModel, _ id: SessionID) async throws -> RefinementPublisher {
        await model.openRefinementPublishing(id)
        let publisher = try #require(model.refinementPublisher)
        await publisher.refresh()
        return publisher
    }

    private func body(_ write: [String]?) -> String? { write.flatMap { args in args.firstIndex(of: "--body").map { args[$0 + 1] } } }

    @Test("grava só a descrição, depois da confirmação, sem mudar a fase")
    func writesAfterConfirmation() async throws {
        let (model, service, id) = try await reviewed()
        #expect(model.canPublishRefinement(id))
        let publisher = try await open(model, id)
        #expect(service.writes.isEmpty)
        #expect(publisher.source?.isPublic == true)
        #expect(publisher.content.contains("RF-001"))
        await model.confirmRefinementPublishing()
        #expect(service.writes.count == 1)
        let sent = try #require(service.writes.first)
        #expect(Array(sent.prefix(5)) == ["issue", "edit", "102", "-R", "exemplo/simulado"])
        #expect(!sent.contains("--title") && !sent.contains("--add-label") && !sent.contains("--remove-label"))
        #expect(body(sent)?.hasPrefix("O refresh deve ocorrer **uma vez**.") == true)
        #expect(model.refinementPublisher == nil)
        let refinement = model.sessions.projection(id)?.refinement
        #expect(refinement?.publication?.revision == 1)
        #expect(refinement?.phase == .reviewing)
        // O bloco do app não conta como mudança: a aprovação segue direto.
        model.sessions.approveRefinement(id)
        try await TestModel.waitUntil("implementação") { model.sessions.projection(id)?.refinement?.phase == .finished }
    }

    @Test("a atualização seguinte troca só o bloco")
    func replacesItsOwnBlock() async throws {
        let (model, service, id) = try await reviewed()
        _ = try await open(model, id)
        await model.confirmRefinementPublishing()
        let publisher = try await open(model, id)
        publisher.content = "Texto editado em /Users/exemplo/x.md"
        await publisher.refresh()
        await model.confirmRefinementPublishing()
        let text = try #require(body(service.writes.last))
        #expect(service.writes.count == 2)
        #expect(text.contains("Texto editado em …/x.md") && !text.contains("RF-001"))
        #expect(text.ranges(of: CardBlock.opening).count == 1)
    }

    @Test("sem permissão, explica e mantém a folha e o refinamento")
    func deniedKeepsTheRefinement() async throws {
        let (model, service, id) = try await reviewed()
        let publisher = try await open(model, id)
        service.writeFailure = "HTTP 403: Resource not accessible"
        await model.confirmRefinementPublishing()
        #expect(model.refinementPublisher === publisher)
        #expect(publisher.message?.contains("Sem permissão") == true)
        #expect(model.sessions.projection(id)?.refinement?.phase == .reviewing)
        #expect(model.sessions.projection(id)?.refinement?.publication == nil)
        service.writeFailure = nil
        await model.confirmRefinementPublishing()
        #expect(service.writes.count == 1)
    }

    @Test("se a descrição mudou, não grava: mostra a nova diferença e pede outra confirmação")
    func conflictAsksAgain() async throws {
        let (model, service, id) = try await reviewed()
        let publisher = try await open(model, id)
        service.edit(102, body: "Texto de outra pessoa.")
        await model.confirmRefinementPublishing()
        #expect(service.writes.isEmpty)
        #expect(publisher.source?.original == "Texto de outra pessoa.")
        #expect(publisher.message?.contains("mudou") == true)
        await publisher.refresh()
        await model.confirmRefinementPublishing()
        #expect(body(service.writes.first)?.hasPrefix("Texto de outra pessoa.") == true)
    }

    /// `applied` diz se o serviço gravou antes de a resposta se perder.
    @Test("depois de uma resposta perdida, relê e procura o bloco antes de permitir outra gravação", arguments: [true, false])
    func uncertainResultIsVerified(_ applied: Bool) async throws {
        let (model, service, id) = try await reviewed()
        let publisher = try await open(model, id)
        service.losesNextWrite = applied ? .afterApplying : .beforeApplying
        await model.confirmRefinementPublishing()
        #expect(publisher.isUncertain)
        #expect(!publisher.canConfirm)
        await model.confirmRefinementPublishing()
        #expect(service.writes.count == 1, "não repete sem verificar")
        await model.verifyRefinementPublishing()
        #expect((model.refinementPublisher == nil) == applied)
        #expect((model.sessions.projection(id)?.refinement?.publication != nil) == applied)
        guard !applied else { return }
        await publisher.refresh()
        await model.confirmRefinementPublishing()
        #expect(service.writes.count == 2)
        #expect(model.refinementPublisher == nil)
    }

    @Test("bloco danificado, texto vazio e dados de outro card não são gravados")
    func unsafeContentIsBlocked() async throws {
        let (model, service, id) = try await reviewed()
        let publisher = try await open(model, id)
        publisher.others = [RefinementCardReference(source: AppModel.gitHubID, kind: .issue, number: 9, scope: "exemplo/simulado", title: "Outro assunto", link: nil)]
        for text in [" \n", "Fala de Outro assunto"] {
            publisher.content = text
            #expect(!publisher.canConfirm, "a prévia ainda é do texto anterior")
            await publisher.refresh()
            #expect(!publisher.canConfirm)
        }
        model.refinementPublisher = nil
        service.edit(102, body: "A\n<!-- \(CardBlock.opening) -->\nB")
        let damaged = try await open(model, id)
        #expect(damaged.problem?.contains("marcador") == true)
        await model.confirmRefinementPublishing()
        #expect(service.writes.isEmpty)
    }

    @Test("desconectar bloqueia a atualização, mesmo com a folha aberta")
    func disconnectingBlocks() async throws {
        let (model, service, id) = try await reviewed()
        let publisher = try await open(model, id)
        await model.connectors.run(.disconnect, on: AppModel.gitHubID)
        #expect(!model.canPublishRefinement(id))
        await model.confirmRefinementPublishing()
        #expect(service.writes.isEmpty)
        #expect(publisher.message?.contains("desconectado") == true)
    }
}
