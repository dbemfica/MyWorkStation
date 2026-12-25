import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Menu # no app")
struct GitHubReferencesTests {
    @Test("usa o repositório da pasta e, na falta dele, o aberto na área do GitHub")
    func repositoryChoice() async throws {
        let model = await TestModel.make(connecting: AppModel.gitHubID)
        let id = try #require(model.sessions.selectedSessionID)
        model.gitHub.select(repository: "exemplo/outro")
        model.references.show("", in: nil, for: id)
        try await TestModel.waitUntil("área do GitHub") { model.references.menu(for: id)?.status == .empty }
        #expect(model.references.menu(for: id)?.target == ReferenceTarget(repository: "exemplo/outro", isSessionRepository: false))

        model.references.show("", in: "/projeto-sintetico", for: id)
        try await TestModel.waitUntil("pasta") { model.references.menu(for: id)?.items.isEmpty == false }
        #expect(model.references.menu(for: id)?.target == ReferenceTarget(repository: "exemplo/simulado", isSessionRepository: true))
        #expect(model.references.menu(for: id)?.items.map(\.number) == [42, 102, 101])

        await model.connectors.disconnect(AppModel.gitHubID)
        #expect(model.references.menu(for: id) == nil, "a lista da conta sai da tela")
        model.references.show("", in: "/projeto-sintetico", for: id)
        try await TestModel.waitUntil("aviso de conexão") { model.references.menu(for: id)?.status == .disconnected }
    }

    @Test("citar duas vezes cria um só item de contexto, com título, repositório e link")
    func contextItem() async throws {
        let model = await TestModel.make()
        let id = try #require(model.sessions.selectedSessionID)
        let url = URL(string: "https://github.com/exemplo/simulado/pull/42")
        let item = RepositoryReference(kind: .pullRequest, number: 42, title: "Evitar refresh", repository: "exemplo/simulado", state: .open, url: url)
        model.addReference(item, to: id)
        model.addReference(item, to: id)
        let context = try #require(model.sessions.session(id)?.context)
        #expect(context.count == 1)
        #expect(context.first?.kind == .pullRequest)
        #expect(context.first?.source == AppModel.gitHubID)
        #expect(context.first?.title == "#42 Evitar refresh")
        #expect(context.first?.scope == "exemplo/simulado")
        #expect(context.first?.externalID == url?.absoluteString)
    }
}
