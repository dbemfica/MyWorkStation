import Foundation
import Testing
import Domain
@testable import Application

@Suite("Menu #: GitHub e Azure DevOps juntos")
struct CombinedReferenceMenuTests {
    private let azure = ConnectorID("azure-devops")
    private let repository = ReferenceTarget(repository: "exemplo/app", isSessionRepository: true)
    private let organization = ReferenceTarget(repository: "", isSessionRepository: false)

    private var issue: RepositoryReference { RepositoryReference(kind: .issue, number: 231, title: "Login", repository: "exemplo/app", state: .open) }
    private var card: RepositoryReference { RepositoryReference(kind: .workItem, number: 482, title: "Login", repository: "Loja", state: .open, source: azure) }

    private func menu(_ target: ReferenceTarget, _ items: [RepositoryReference] = [], _ status: ReferencesController.Status? = nil,
                      closed: Bool = false) -> ReferencesController.Menu {
        ReferencesController.Menu(target: target, items: items, status: status, canShowClosed: closed)
    }

    private func combined(_ gitHub: ReferencesController.Menu?, _ azure: ReferencesController.Menu?, _ query: String = "") -> CombinedReferenceMenu? {
        CombinedReferenceMenu(gitHub: gitHub, azure: azure, query: ReferenceQuery(query))
    }

    @Test("junta os itens das duas fontes e oferece os fechados se uma delas oferecer")
    func both() {
        let found = combined(menu(repository, [issue]), menu(organization, [card], closed: true))
        #expect(found?.items == [card, issue])
        #expect(found?.gitHub == repository)
        #expect(found?.hasAzure == true)
        #expect(found?.canShowClosed == true)
        #expect(found?.status == nil)
    }

    @Test("o número exato vem primeiro, seja de que fonte for")
    func exactNumber() {
        #expect(combined(menu(repository, [issue]), menu(organization, [card]), "231")?.items.first == issue)
    }

    @Test("nenhum item some quando as duas fontes estão cheias")
    func full() {
        let issues = (1...20).map { RepositoryReference(kind: .issue, number: $0, title: "I", repository: "exemplo/app", state: .open) }
        let cards = (1...20).map { RepositoryReference(kind: .workItem, number: $0, title: "C", repository: "Loja", state: .open, source: azure) }
        #expect(combined(menu(repository, issues), menu(organization, cards))?.items.count == 40)
    }

    @Test("sem o Azure, o menu do GitHub não muda; sem nenhum, não há menu")
    func onlyGitHub() {
        let alone = combined(menu(repository, [issue], .failed("Falhou")), nil)
        #expect(alone?.items == [issue])
        #expect(alone?.status == .failed("Falhou"))
        #expect(alone?.hasAzure == false)
        #expect(combined(menu(repository, [], .disconnected), nil)?.status == .disconnected)
        #expect(combined(nil, nil) == nil)
    }

    @Test("só o Azure conectado não pede para conectar o GitHub")
    func onlyAzure() {
        let found = combined(menu(repository, [], .disconnected), menu(organization, [card]))
        #expect(found?.items == [card])
        #expect(found?.status == nil)
        #expect(found?.gitHub == nil)
    }

    @Test("a falha diz a fonte e não esconde a outra")
    func failure() {
        let one = combined(menu(repository, [issue]), menu(organization, [], .failed("sem rede")))
        #expect(one?.items == [issue])
        #expect(one?.status == .failed("Azure DevOps: sem rede"))
        #expect(combined(menu(repository, [], .failed("a")), menu(organization, [], .failed("b")))?.status == .failed("GitHub: a\nAzure DevOps: b"))
    }

    @Test("uma fonte vazia não vira aviso enquanto a outra carrega ou tem itens")
    func progress() {
        #expect(combined(menu(repository, [], .empty), menu(organization, [], .loading))?.status == .loading)
        #expect(combined(menu(repository, [], .empty), menu(organization, [card]))?.status == nil)
        #expect(combined(menu(repository, [], .empty), menu(organization, [], .empty))?.status == .empty)
    }

    @Test("o texto de cards e PRs do Azure não se confunde com o do GitHub")
    func mention() {
        let pull = RepositoryReference(kind: .pullRequest, number: 31, title: "T", repository: "Loja/app", state: .open, source: azure)
        #expect(ReferenceMention.text(card, isSessionRepository: true) == "AB#482 ")
        #expect(ReferenceMention.text(pull, isSessionRepository: true) == "Loja/app!31 ")
    }

    @Test("a dica cita as fontes conectadas")
    func placeholder() {
        func text(_ gitHub: Bool, _ azure: Bool) -> String {
            ComposerPlaceholder.text(suggestion: nil, hasFolder: false, hasGitHub: gitHub, hasAzure: azure)
        }
        #expect(text(true, true).contains("# GitHub e Azure, "))
        #expect(text(false, true).contains("# Azure, "))
        #expect(!text(false, false).contains("#"))
    }
}
