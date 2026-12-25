import Domain
import Testing

@Suite("Referência no card da sessão")
struct SessionRowReferenceTests {
    private let card = SessionReference(source: SessionReference.azure, kind: .workItem, number: 482, repository: "Loja", title: "Corrigir login")
    private let issue = SessionReference(source: RepositoryReference.gitHub, kind: .issue, number: 91, repository: "acme/loja")

    @Test("mostra a primeira referência com título e conta as demais")
    func firstAndCounter() {
        let line = SessionReferenceLine([card, issue, issue])
        #expect(line.text == "AB#482 Corrigir login")
        #expect(line.counter == "+2")
        #expect(line.iconAsset == "AzureDevOpsMark")
        #expect(line.spoken == "Azure DevOps AB#482 Corrigir login e mais 2")
    }

    @Test("sem título fica só o número, e uma só referência não tem contador")
    func numberOnly() {
        let line = SessionReferenceLine([issue])
        #expect(line.text == "#91")
        #expect(line.counter == nil)
        #expect(line.iconAsset == "GitHubMark")
        #expect(line.spoken == "GitHub #91")
    }

    @Test("sem menção avisa que não há referência")
    func empty() {
        let line = SessionReferenceLine([])
        #expect(line.text == "Sem referência" && line.spoken == "Sem referência")
        #expect(line.counter == nil && line.iconAsset == nil)
    }
}
