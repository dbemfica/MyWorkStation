import Testing
@testable import Domain

/// Depois de perguntar pela ferramenta, o modelo costuma escrever a mesma pergunta numa mensagem comum.
@Suite("Mensagem que só repete a pergunta")
struct QuestionRestatementTests {
    static let request = QuestionRequest(id: "q", runID: RunID("r"), questions: [
        UserQuestion(id: "0", text: "Qual banco de dados quer usar no app de notas?",
                     options: ["SQLite (simples, local)", "PostgreSQL", "MongoDB", "Ainda não sei; recomende um"].map { .init(id: $0, label: $0) },
                     textFormat: .text),
    ])

    @Test(arguments: [
        // Mesmo texto, em lista.
        "Qual banco de dados quer usar no app de notas?\n\n- SQLite (simples, local)\n- PostgreSQL\n- MongoDB\n- Ainda não sei; recomende um",
        // Outras palavras, com as opções no meio da frase e sem o detalhe do rótulo.
        "Qual banco de dados você prefere para o app de notas: SQLite, PostgreSQL, MongoDB ou ainda não sei; recomende um?",
        "**Qual banco de dados** quer usar no app?\n1. `SQLite`\n2. PostgreSQL\n3. MongoDB\n4. Ainda não sei; recomende um",
    ])
    func restatementIsRecognized(_ text: String) {
        #expect(Self.request.isRestated(by: text))
    }

    @Test(arguments: [
        "",
        "Vou usar SQLite por enquanto.",
        // Falta uma opção.
        "Qual banco de dados quer usar no app de notas? SQLite ou PostgreSQL?",
        // Diz algo além da pergunta, antes ou depois.
        "Criei a tela inicial. Qual banco de dados quer usar no app de notas: SQLite, PostgreSQL, MongoDB ou ainda não sei; recomende um?",
        "Qual banco de dados quer usar no app de notas: SQLite, PostgreSQL, MongoDB ou ainda não sei; recomende um? Sigo com SQLite.",
        "Qual banco de dados quer usar no app de notas?\n- SQLite: um arquivo local\n- PostgreSQL: exige servidor\n- MongoDB: documentos\n- Ainda não sei; recomende um",
        // Outra pergunta com as mesmas opções.
        "Em que ordem devo testar: SQLite, PostgreSQL, MongoDB ou ainda não sei; recomende um?",
    ])
    func messageWithItsOwnContentIsKept(_ text: String) {
        #expect(!Self.request.isRestated(by: text))
    }

    /// Rótulo curto não pode casar com um pedaço de outra palavra.
    @Test func labelsMatchWholeWords() {
        let request = QuestionRequest(id: "q", runID: RunID("r"), questions: [
            UserQuestion(id: "0", text: "Posso continuar?", options: [.init(id: "s", label: "Sim"), .init(id: "n", label: "Não")]),
        ])
        #expect(request.isRestated(by: "Posso continuar? Sim ou não"))
        #expect(!request.isRestated(by: "Posso continuar simplesmente, senão?"))
    }

    /// O modelo encurta “SQLite — simples e local” para “SQLite”.
    @Test(arguments: [" — ", " – ", " - ", ": ", " ("])
    func detailAfterTheLabelMayBeOmitted(_ separator: String) {
        let request = QuestionRequest(id: "q", runID: RunID("r"), questions: [
            UserQuestion(id: "0", text: "Qual banco usar?", options: ["SQLite\(separator)simples e local", "Postgres\(separator)robusto"].map { .init(id: $0, label: $0) }),
        ])
        #expect(request.isRestated(by: "Qual banco usar: SQLite ou Postgres?"))
        #expect(!request.isRestated(by: "Qual banco usar: SQLite?"))
    }

    @Test func questionWithoutOptionsNeedsTheSameText() {
        let request = QuestionRequest(id: "q", runID: RunID("r"), questions: [UserQuestion(id: "0", text: "Qual nome do app?", textFormat: .text)])
        #expect(request.isRestated(by: "Qual nome do app?"))
        #expect(!request.isRestated(by: "Qual nome do app e do pacote?"))
    }

    @Test func severalQuestionsAreRestatedTogether() {
        let request = QuestionRequest(id: "q", runID: RunID("r"), questions: [
            UserQuestion(id: "0", text: "Qual banco?", options: [.init(id: "s", label: "SQLite"), .init(id: "p", label: "Postgres")]),
            UserQuestion(id: "1", text: "Qual nome?", textFormat: .text),
        ])
        #expect(request.isRestated(by: "1. Qual banco?\n- SQLite\n- Postgres\n\n2. Qual nome?"))
        #expect(!request.isRestated(by: "Qual banco?\n- SQLite\n- Postgres"))
    }

    /// Enquanto chega, o texto não pode piscar na tela: nenhum começo da repetição conta como conteúdo próprio.
    @Test func everyPrefixOfARestatementMayStillBecomeOne() {
        for text in ["Qual banco de dados quer usar no app de notas?\n\n- SQLite (simples, local)\n- PostgreSQL\n- MongoDB\n- Ainda não sei; recomende um",
                     "Qual banco de dados você prefere para o app de notas: SQLite, PostgreSQL, MongoDB ou ainda não sei; recomende um?"] {
            for end in text.indices { #expect(Self.request.isRestated(by: String(text[..<end]), partial: true), "\(text[..<end])") }
        }
        #expect(!Self.request.isRestated(by: "Criei a tela inicial. Agora", partial: true))
        #expect(!Self.request.isRestated(by: "Qual banco de dados quer usar no app de notas? Sigo com", partial: true))
    }
}
