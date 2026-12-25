import Foundation
import Testing
@testable import Domain

@Suite("Perguntas do agente")
struct QuestionTests {
    let bank = UserQuestion(id: "banco", text: "Qual banco?", options: [.init(id: "s", label: "SQLite"), .init(id: "p", label: "Postgres")])

    @Test func singleChoiceTakesOneKnownOption() {
        #expect(bank.accepts(QuestionAnswer(selected: ["s"])))
        #expect(!bank.accepts(QuestionAnswer(selected: ["s", "p"])))
        #expect(!bank.accepts(QuestionAnswer(selected: ["x"])))
        #expect(!bank.accepts(nil))
        #expect(!bank.accepts(QuestionAnswer(text: "Outro")))
    }

    @Test func multipleChoiceAndTextCanBeCombined() {
        var q = bank
        q.allowsMultiple = true
        q.textFormat = .text
        let answer = QuestionAnswer(selected: ["p", "s"], text: " DuckDB ")
        #expect(q.accepts(answer))
        #expect(q.describe(answer) == "SQLite, Postgres, DuckDB")
    }

    @Test(arguments: [(UserQuestion.TextFormat.integer, "3", true), (.integer, "3.5", false), (.number, "3.5", true),
                      (.number, "inf", false), (.number, "abc", false), (.text, "  ", false)])
    func writtenAnswersFollowTheFormat(_ format: UserQuestion.TextFormat, _ text: String, _ valid: Bool) {
        #expect(UserQuestion(id: "n", text: "Quantos?", textFormat: format).accepts(QuestionAnswer(text: text)) == valid)
    }

    @Test func optionalQuestionsCanStayEmpty() {
        #expect(UserQuestion(id: "n", text: "Nota?", textFormat: .text, isRequired: false).accepts(nil))
    }

    @Test func oneTapOnlyAnswersASingleChoice() {
        var multiple = bank
        multiple.allowsMultiple = true
        #expect(QuestionRequest(id: "1", runID: RunID("r"), questions: [bank]).answersOnTap)
        #expect(!QuestionRequest(id: "1", runID: RunID("r"), questions: [multiple]).answersOnTap)
        #expect(!QuestionRequest(id: "1", runID: RunID("r"), questions: [bank, bank]).answersOnTap)
    }

    @Test func recordShowsTheChoice() {
        let request = QuestionRequest(id: "1", runID: RunID("r"), questions: [bank])
        #expect(request.record(of: .answers(["banco": QuestionAnswer(selected: ["s"])])) == "Qual banco? → SQLite")
        #expect(request.record(of: .dismissed) == "Qual banco? → pergunta dispensada")
    }

    @Test func pendingQuestionsSurviveEncoding() throws {
        var s = AgentSession(title: "T", project: "P", selection: AgentSelection(providerID: ConnectorID("a"), modelID: "m"))
        s.pendingQuestions = [QuestionRequest(id: "1", runID: RunID("r"), questions: [bank])]
        #expect(try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(s)).pendingQuestions == s.pendingQuestions)
    }
}
