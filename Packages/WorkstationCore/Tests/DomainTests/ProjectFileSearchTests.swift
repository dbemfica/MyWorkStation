import Testing
@testable import Domain

/// Busca de arquivos do menu `@`: o nome vale mais que o caminho.
@Suite("Busca de arquivos do projeto")
struct ProjectFileSearchTests {
    private func search(_ query: String, _ files: [String], limit: Int = 12) -> [String] {
        ProjectFileIndex(files: files).search(query, limit: limit).map(\.path)
    }

    @Test("ordena por nome exato, começo do nome, trecho do nome, trecho do caminho e letras em sequência")
    func ranks() {
        let files = ["lib/m-o-d-e-l.txt", "model/a.txt", "src/AppModel.swift", "src/ModelPicker.swift", "src/model"]
        #expect(search("model", files) == ["model", "src/model", "src/ModelPicker.swift", "src/AppModel.swift", "model/a.txt", "lib/m-o-d-e-l.txt"])
    }

    @Test("ignora maiúsculas e acentos")
    func folds() {
        #expect(search("configuracao", ["docs/Configuração.md"]) == ["docs/Configuração.md"])
        #expect(search("AÇÃO", ["docs/acao.md"]) == ["docs/acao.md"])
    }

    @Test("com barra, procura no caminho")
    func pathQuery() {
        #expect(search("app/fe", ["App/Features/A.swift", "Outro/fe.swift"]).first == "App/Features")
        #expect(search("./App/", ["App/A.swift", "B.swift"]) == ["App/A.swift"])
    }

    @Test("sem busca, mostra primeiro o que está na raiz; pastas entram uma vez")
    func emptyQuery() {
        let entries = ProjectFileIndex(files: ["b/c/d.txt", "b/e.txt", "a.txt", "sub/"]).search("", limit: 10)
        #expect(entries.map(\.path) == ["a.txt", "b", "sub", "b/c", "b/e.txt", "b/c/d.txt"])
        #expect(entries.filter(\.isDirectory).map(\.path) == ["b", "sub", "b/c"])
    }

    @Test("nada parecido não devolve itens, e o limite vale para lista e índice")
    func limits() {
        #expect(search("xyz", ["a.txt"]) == [])
        #expect(search("a", ["a1", "a2", "a3"], limit: 2).count == 2)
        #expect(ProjectFileIndex(files: (0..<100).map { "f\($0)" }, limit: 10).entries.count == 10)
    }
}
