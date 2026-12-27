import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@Suite("Atalho #: gatilho, texto e dica")
struct ReferenceShortcutTests {
    @Test("# abre no início da palavra ou depois de parêntese")
    func trigger() {
        #expect(ComposerTrigger.detect(in: "#", cursor: 1) == ComposerTrigger(kind: .reference, query: "", location: 0, length: 1))
        #expect(ComposerTrigger.detect(in: "veja #issue/231", cursor: 15) == ComposerTrigger(kind: .reference, query: "issue/231", location: 5, length: 10))
        #expect(ComposerTrigger.detect(in: "(#12", cursor: 4) == ComposerTrigger(kind: .reference, query: "12", location: 1, length: 3))
        for text in ["# Título", "# ", "## ", "##", "dono/repo#231", "!echo #1", "#a:b", "#1,"] {
            #expect(ComposerTrigger.detect(in: text, cursor: text.utf16.count)?.kind != .reference, "\(text)")
        }
    }

    @Test("o texto leva o repositório só quando ele não é o da pasta")
    func mention() {
        let item = RepositoryReference(kind: .issue, number: 231, title: "T", repository: "exemplo/app", state: .open)
        #expect(ReferenceMention.text(item, isSessionRepository: true) == "#231 ")
        #expect(ReferenceMention.text(item, isSessionRepository: false) == "exemplo/app#231 ")
    }

    @Test("a dica ensina o # só com o GitHub conectado")
    func placeholder() {
        #expect(ComposerPlaceholder.text(suggestion: nil, hasFolder: true, hasGitHub: true)
                == "Peça qualquer coisa. @ arquivos, # GitHub, $ skills, / comandos, ! terminal")
    }
}

@MainActor
@Suite("Menu # do GitHub")
struct GitHubReferencesControllerTests {
    private let id = SessionID()

    private func item(_ number: Int, _ title: String = "Item", closed: Bool = false, in repository: String = "exemplo/app") -> RepositoryReference {
        RepositoryReference(kind: .issue, number: number, title: title, repository: repository, state: closed ? .closed : .open)
    }

    private func make(_ port: FakeReferences?, cacheLimit: Int = 1_000_000) -> GitHubReferencesController {
        GitHubReferencesController(
            target: { $0.map { ReferenceTarget(repository: $0, isSessionRepository: true) } }, port: { port },
            describe: { _ in "Falhou" }, debounce: .milliseconds(30), cacheLimit: cacheLimit)
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition())
    }

    private func numbers(_ controller: GitHubReferencesController) -> [Int] { controller.menu(for: id)?.items.map(\.number) ?? [] }

    @Test("lê os abertos uma vez por abertura e não consulta os fechados sem pedido")
    func oneReadPerOpening() async {
        let port = FakeReferences(open: ["exemplo/app": [item(1, "Alfa"), item(2, "Beta")]], closed: ["exemplo/app": [item(3, "Beta velha", closed: true)]])
        let menu = make(port)
        menu.show("", in: "exemplo/app", for: id)
        await settle { numbers(menu) == [2, 1] }
        #expect(menu.menu(for: id)?.canShowClosed == true)
        for query in ["b", "be", "beta"] { menu.show(query, in: "exemplo/app", for: id) }
        #expect(numbers(menu) == [2])
        try? await Task.sleep(for: .milliseconds(80))
        #expect(port.calls == ["open exemplo/app"])
        menu.close(for: id)
        #expect(menu.menu(for: id) == nil)
        menu.show("", in: "exemplo/app", for: id)
        await settle { port.calls.count == 2 }
        #expect(numbers(menu) == [2, 1])
    }

    @Test("Ver mais inclui os fechados até o menu fechar")
    func showsClosed() async {
        let port = FakeReferences(open: ["exemplo/app": [item(1)]], closed: ["exemplo/app": [item(3, closed: true)]])
        let menu = make(port)
        menu.show("", in: "exemplo/app", for: id)
        await settle { numbers(menu) == [1] }
        menu.showClosed(for: id)
        #expect(menu.menu(for: id)?.canShowClosed == false)
        #expect(menu.menu(for: id)?.status == .loading)
        await settle { numbers(menu) == [1, 3] }
        #expect(menu.menu(for: id)?.status == nil)
        menu.close(for: id)
        menu.show("", in: "exemplo/app", for: id)
        await settle { numbers(menu) == [1] }
        #expect(menu.menu(for: id)?.canShowClosed == true)
    }

    @Test("digitação rápida faz uma busca só, com o texto final")
    func typingIsBatched() async {
        let port = FakeReferences(closed: ["exemplo/app": [item(231, closed: true)]])
        let menu = make(port)
        menu.show("", in: "exemplo/app", for: id)
        await settle { menu.menu(for: id)?.status == .empty }
        menu.showClosed(for: id)
        for query in ["2", "23", "231"] { menu.show(query, in: "exemplo/app", for: id) }
        await settle { numbers(menu) == [231] && menu.menu(for: id)?.status == nil }
        #expect(port.calls.filter { $0.hasPrefix("closed") }.sorted() == ["closed exemplo/app ", "closed exemplo/app 231"])
        menu.show("999", in: "exemplo/app", for: id)
        await settle { menu.menu(for: id)?.status == .empty }
        #expect(numbers(menu).isEmpty)
    }

    @Test("resposta atrasada de outro repositório é descartada")
    func staleAnswer() async {
        let port = FakeReferences(open: ["a/lento": [item(1, in: "a/lento")], "a/novo": [item(2, in: "a/novo")]])
        port.hold("a/lento")
        let menu = make(port)
        let old = SessionID()
        menu.show("", in: "a/lento", for: old)
        await settle { port.calls == ["open a/lento"] }
        menu.show("", in: "a/novo", for: id)
        await settle { numbers(menu) == [2] }
        port.release("a/lento")
        try? await Task.sleep(for: .milliseconds(40))
        #expect(numbers(menu) == [2])
        #expect(menu.menu(for: old) == nil)
    }

    @Test("outra conta não vê a lista guardada")
    func accountChange() async {
        let port = FakeReferences(open: ["exemplo/app": [item(1)]])
        let menu = make(port)
        menu.use(account: "ana")
        menu.show("", in: "exemplo/app", for: id)
        await settle { numbers(menu) == [1] }
        menu.use(account: "ana")
        #expect(menu.cachedRepositories == ["exemplo/app"])
        menu.use(account: nil)
        #expect(menu.menu(for: id) == nil)
        #expect(menu.cachedRepositories.isEmpty)
    }

    /// A conta é informada pouco depois de a conexão valer: o menu aberto nesse intervalo não pode sumir.
    @Test("o menu aberto enquanto a conexão termina continua aberto e relê com a conta")
    func connectingKeepsTheOpenMenu() async {
        let port = FakeReferences(open: ["exemplo/app": [item(1, "Alfa"), item(2, "Beta")]])
        let menu = make(port)
        menu.show("beta", in: "exemplo/app", for: id)
        await settle { numbers(menu) == [2] }
        menu.use(account: "ana")
        await settle { numbers(menu) == [2] && port.calls.count == 2 }
        menu.use(account: "bia")
        #expect(menu.menu(for: id) == nil)
    }

    @Test("o cache respeita o limite de bytes")
    func boundedCache() async {
        let menu = make(FakeReferences(open: ["exemplo/app": [item(1)]]), cacheLimit: 1)
        menu.show("", in: "exemplo/app", for: id)
        await settle { numbers(menu) == [1] }
        #expect(menu.cachedRepositories.isEmpty)
    }

    @Test("falha, falta de conexão e falta de repositório")
    func problems() async {
        let port = FakeReferences()
        port.failure = .conflict
        let failing = make(port)
        failing.show("", in: "exemplo/app", for: id)
        await settle { failing.menu(for: id)?.status == .failed("Falhou") }
        #expect(failing.menu(for: id)?.canShowClosed == false)

        let offline = make(nil)
        offline.show("", in: "exemplo/app", for: id)
        await settle { offline.menu(for: id)?.status == .disconnected }
        #expect(offline.menu(for: id)?.canShowClosed == false)

        let none = make(port)
        none.show("", in: nil, for: id)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(none.menu(for: id) == nil)
    }
}
