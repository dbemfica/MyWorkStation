import Testing
@testable import Domain

@Suite("Validador da especificação")
struct SpecificationValidatorTests {
    static func spec(_ changes: [SpecificationSection: String] = [:], dropping: Set<SpecificationSection> = []) -> String {
        let defaults: [SpecificationSection: String] = [
            .goal: "Filtrar a lista de sessões.",
            .scope: "- Incluído: filtro\n- Excluído: busca",
            .functional: "- **RF-001**: filtrar por estado (origem: card)\n- RF-002: limpar o filtro (origem: usuário)",
            .nonFunctional: "Não se aplicam: a lista é pequena.",
            .flows: "1. Escolher o estado",
            .evidence: "`Sources/Lista.swift`",
            .decisions: "- Arquivadas ficam fora",
            .blocking: "Nenhuma",
            .acceptance: "- [ ] CA-01 (RF-001): só o estado escolhido aparece\n- CA-02: limpar volta tudo (RF-002)",
            .plan: "1. Escrever o teste",
        ]
        return SpecificationSection.allCases.filter { !dropping.contains($0) }.enumerated().map { index, section in
            "## \(index + 1). \(section.title)\n\n\(changes[section] ?? defaults[section]!)"
        }.joined(separator: "\n\n")
    }

    @Test func acceptsACompleteSpecification() {
        #expect(SpecificationValidator.issues(in: Self.spec()) == [])
    }

    @Test func titlesAreTheOnesTheIssueFixed() {
        #expect(SpecificationSection.allCases.map(\.title) == [
            "Objetivo", "Escopo", "Requisitos funcionais", "Requisitos não funcionais", "Fluxos e regras",
            "Evidências e dependências", "Decisões", "Pendências bloqueantes", "Critérios de aceite", "Plano e testes",
        ])
    }

    @Test(arguments: SpecificationSection.allCases)
    func reportsEachMissingSection(_ section: SpecificationSection) {
        #expect(SpecificationValidator.issues(in: Self.spec(dropping: [section])).contains(.missingSection(section)))
    }

    @Test func reportsEmptySection() {
        #expect(SpecificationValidator.issues(in: Self.spec([.goal: ""])) == [.emptySection(.goal)])
    }

    @Test func reportsOrderAndRepetition() {
        let text = Self.spec(dropping: [.goal]) + "\n\n## Objetivo\n\nFim"
        #expect(SpecificationValidator.issues(in: text) == [.outOfOrder(.goal)])
        #expect(SpecificationValidator.issues(in: Self.spec() + "\n\n## Escopo\n\nOutro") == [.duplicatedSection(.scope)])
    }

    @Test func titlesInsideCodeDoNotCount() {
        let text = Self.spec(dropping: [.goal]) + "\n\n```\n## Objetivo\nx\n```"
        #expect(SpecificationValidator.issues(in: text).contains(.missingSection(.goal)))
    }

    @Test func requirementsAndCriteriaAreUniqueAndLinked() {
        #expect(SpecificationValidator.issues(in: Self.spec([.functional: "- RF-001: a\n- RF-001: b\n- RF-002: c"])) == [.duplicatedID("RF-001")])
        #expect(SpecificationValidator.issues(in: Self.spec([.acceptance: "- CA-01: a (RF-001)\n- CA-01: b (RF-002)"])) == [.duplicatedID("CA-01")])
        #expect(SpecificationValidator.issues(in: Self.spec([.acceptance: "- CA-01: sem vínculo"])) == [.unlinkedCriterion("CA-01")])
        #expect(SpecificationValidator.issues(in: Self.spec([.acceptance: "- CA-01: a (RF-009)"]))
                == [.unknownRequirement(criterion: "CA-01", requirement: "RF-009")])
        #expect(SpecificationValidator.issues(in: Self.spec([.functional: "Filtrar", .acceptance: "Funciona"])) == [.noRequirements, .noCriteria])
    }

    /// Citar outro requisito no meio do texto não é defini-lo de novo.
    @Test func citingARequirementIsNotDefiningIt() {
        #expect(SpecificationValidator.issues(in: Self.spec([.functional: "- RF-001: a\n- RF-002: depende de RF-001"])) == [])
    }

    @Test func linksMayComeInNestedItemsAndTables() {
        let nested = "- CA-01: a\n  - Requisitos: RF-001"
        let table = "| Critério | Requisito |\n| --- | --- |\n| CA-01 | RF-002 |"
        #expect(SpecificationValidator.issues(in: Self.spec([.acceptance: nested])) == [])
        #expect(SpecificationValidator.issues(in: Self.spec([.acceptance: table])) == [])
    }

    @Test func blockingQuestionsStopTheApproval() {
        #expect(SpecificationValidator.issues(in: Self.spec([.blocking: "- Arquivadas entram?"])) == [.blocking(["Arquivadas entram?"])])
        #expect(SpecificationValidator.issues(in: Self.spec([.blocking: "`Nenhuma`"])) == [])
        #expect(SpecificationValidator.issues(in: Self.spec([.blocking: "Nenhuma, exceto o prazo"])) == [.blocking(["Nenhuma, exceto o prazo"])])
    }

    @Test func recognizesWhatIsASpecification() {
        #expect(Specification.looksLikeOne("## Objetivo\n\nx"))
        #expect(!Specification.looksLikeOne("Sessões arquivadas entram no filtro?"))
        #expect(!Specification.looksLikeOne("O objetivo é filtrar.\n\n```\n## Objetivo\n```"))
    }

    @Test func messagesAreReadable() {
        #expect(SpecificationIssue.missingSection(.goal).message == "Falta a seção “Objetivo”.")
        #expect(SpecificationIssue.unlinkedCriterion("CA-01").message.contains("CA-01"))
    }

    @Test func sectionKeepsItsMarkdown() {
        #expect(Specification(Self.spec()).content(of: .scope) == "- Incluído: filtro\n- Excluído: busca")
    }
}
