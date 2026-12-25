import Foundation
import Testing
import Domain

@Suite("Painel do Git: filtros, commit e árvore")
struct GitReviewPanelTests {
    private let conflict = GitChange(path: "App/A.swift", group: .conflict, code: "U")
    private let staged = GitChange(path: "App/B.swift", group: .staged, code: "M")
    private let pending = GitChange(path: "App/Git/C.swift", group: .pending, code: "M")
    private let untracked = GitChange(path: "D.swift", group: .pending, code: "?")

    private func status(_ changes: [GitChange]) -> GitStatus { GitStatus(branch: "main", changes: changes) }

    @Test("os filtros contam por grupo e o de conflitos só aparece quando há algum")
    func filters() {
        let full = status([conflict, staged, pending, untracked])
        #expect(GitChangeFilter.available(in: full) == [.all, .conflict, .staged, .pending])
        #expect(GitChangeFilter.available(in: full).map { $0.count(in: full) } == [4, 1, 1, 2])
        #expect(GitChangeFilter.available(in: status([staged])) == [.all, .staged, .pending])
        #expect(GitChangeFilter.all.groups == [.conflict, .staged, .pending])
        #expect(GitChangeFilter.staged.groups == [.staged])
    }

    @Test("o próximo passo do commit: conflito bloqueia, falta mensagem, falta preparar ou está pronto")
    func commitStep() {
        #expect(status([conflict, staged]).commitStep(message: "a", amending: false) == .conflicts(1))
        #expect(status([]).commitStep(message: "a", amending: false) == .nothingToCommit)
        #expect(status([pending]).commitStep(message: " \n", amending: false) == .missingMessage)
        #expect(status([pending, untracked]).commitStep(message: "a", amending: false) == .prepareAll([pending, untracked]))
        #expect(status([staged, pending]).commitStep(message: "a", amending: false) == .ready)
    }

    @Test("emendar aceita mensagem vazia e índice vazio, mas não conflito")
    func amendStep() {
        #expect(status([]).commitStep(message: "", amending: true) == .ready)
        #expect(status([conflict]).commitStep(message: "", amending: true) == .conflicts(1))
    }

    @Test("o contador mede só a primeira linha e avisa acima de 72")
    func subjectLength() {
        #expect(GitCommitMessage("").subjectLength == 0)
        #expect(GitCommitMessage("título\n\ncorpo longo").subjectLength == 6)
        #expect(!GitCommitMessage(String(repeating: "á", count: 72)).isSubjectTooLong)
        #expect(GitCommitMessage(String(repeating: "a", count: 73)).isSubjectTooLong)
    }

    @Test("a árvore junta pastas de filho único e esconde o conteúdo das recolhidas")
    func treeRows() {
        let deep = [GitChange(path: "App/Features/Git/X.swift", group: .pending, code: "M"),
                    GitChange(path: "App/Features/Git/Y.swift", group: .pending, code: "M"),
                    GitChange(path: "README.md", group: .pending, code: "M")]
        let open = GitChangeTree.rows(for: deep, collapsed: [])
        #expect(open.map(\.name) == ["App/Features/Git", "X.swift", "Y.swift", "README.md"])
        #expect(open.map(\.depth) == [0, 1, 1, 0])
        #expect(open[0].changes == Array(deep.prefix(2)))
        let closed = GitChangeTree.rows(for: deep, collapsed: [open[0].id])
        #expect(closed.map(\.name) == ["App/Features/Git", "README.md"])
    }

    @Test("a letra de cada estado: não rastreado é U e conflito é C")
    func letters() {
        #expect([conflict, staged, untracked].map(\.letter) == ["C", "M", "U"])
        #expect(GitChange(path: "x", group: .pending, code: "D").letter == "D")
    }

    @Test("referências sabem seu nome completo e a branch local que uma remota cria")
    func references() {
        let remote = GitReference(name: "origin/feature/a", kind: .remote)
        #expect(remote.id == "refs/remotes/origin/feature/a")
        #expect(remote.localName == "feature/a")
        #expect(GitReference(name: "feature/a", kind: .branch).localName == "feature/a")
    }

    @Test("a busca separa os tipos e só oferece criar um nome que ainda não existe")
    func search() {
        let refs = [GitReference(name: "main", kind: .branch), GitReference(name: "feat/git", kind: .branch),
                    GitReference(name: "origin/feat/git", kind: .remote), GitReference(name: "v1", kind: .tag)]
        let found = GitReferenceSearch(refs, query: " GIT ")
        #expect(found.branches.map(\.name) == ["feat/git"])
        #expect(found.remotes.map(\.name) == ["origin/feat/git"])
        #expect(found.tags.isEmpty)
        #expect(found.newBranch == "GIT")
        #expect(GitReferenceSearch(refs, query: "feat/git").newBranch == nil)
        #expect(GitReferenceSearch(refs, query: "nova tela").newBranch == "nova-tela")
        #expect(GitReferenceSearch(refs, query: " ").newBranch == nil)
    }
}
