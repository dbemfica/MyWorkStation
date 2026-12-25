import Foundation
import Domain

/// Formulário do `elicitation/create` (ACP) como perguntas do app, e a volta das respostas nos tipos pedidos.
struct ACPForm: Sendable {
    private enum Kind { case text, number, boolean, choice, choices }

    static let cancelled: JSONValue = ["action": "cancel"]

    let request: QuestionRequest
    private let kinds: [String: Kind]

    /// `nil` quando o app não sabe mostrar um campo obrigatório.
    init?(_ params: JSONValue, id: String, runID: RunID) {
        guard case .object(let properties)? = params["requestedSchema"]?["properties"] else { return nil }
        let required = (params["requestedSchema"]?["required"]?.array ?? []).compactMap(\.string)
        // O objeto JSON não guarda a ordem dos campos; a lista de obrigatórios guarda.
        let order = required + properties.keys.filter { !required.contains($0) }.sorted()
        var kinds: [String: Kind] = [:]
        var questions: [UserQuestion] = []
        for key in order {
            guard let field = properties[key], let (question, kind) = Self.question(key, field, isRequired: required.contains(key)) else {
                if required.contains(key) { return nil }
                continue
            }
            questions.append(question)
            kinds[key] = kind
        }
        guard !questions.isEmpty else { return nil }
        var message = params["message"]?.string
        if questions.count == 1, let text = message {
            let title = properties[questions[0].id]?["title"]?.string
            questions[0].header = title == text ? nil : title
            questions[0].text = text
            message = nil
        }
        let acceptsReply = questions.count == 1 && questions[0].options.isEmpty && questions[0].textFormat == .text
        request = QuestionRequest(id: id, runID: runID, message: message, questions: questions, acceptsReply: acceptsReply)
        self.kinds = kinds
    }

    func result(_ response: QuestionResponse) -> JSONValue {
        switch response {
        case .dismissed: return ["action": "decline"]
        case .reply(let text): return result(.answers([request.questions[0].id: QuestionAnswer(text: text)]))
        case .answers(let answers):
            var content: [String: JSONValue] = [:]
            for question in request.questions {
                guard let answer = answers[question.id], !answer.isEmpty else { continue }
                let chosen = question.options.map(\.id).filter(answer.selected.contains)
                content[question.id] = switch kinds[question.id] {
                case .number: answer.writtenText.flatMap(Double.init).map(JSONValue.number)
                case .boolean: .bool(chosen.first == "true")
                case .choice: chosen.first.map(JSONValue.string)
                case .choices: .array(chosen.map(JSONValue.string))
                case .text, nil: answer.writtenText.map(JSONValue.string)
                }
            }
            return ["action": "accept", "content": .object(content)]
        }
    }

    private static func question(_ key: String, _ field: JSONValue, isRequired: Bool) -> (UserQuestion, Kind)? {
        let title = field["title"]?.string, description = field["description"]?.string
        var question = UserQuestion(id: key, header: description == nil ? nil : title, text: description ?? title ?? key, isRequired: isRequired)
        switch field["type"]?.string {
        case "string":
            question.options = options(field)
            guard question.options.isEmpty else { return (question, .choice) }
            question.textFormat = .text
            return (question, .text)
        case "array":
            question.options = options(field["items"])
            question.allowsMultiple = true
            return question.options.isEmpty ? nil : (question, .choices)
        case "boolean":
            question.options = [.init(id: "true", label: "Sim"), .init(id: "false", label: "Não")]
            return (question, .boolean)
        case "integer":
            question.textFormat = .integer
            return (question, .number)
        case "number":
            question.textFormat = .number
            return (question, .number)
        default: return nil
        }
    }

    private static func options(_ field: JSONValue?) -> [UserQuestion.Option] {
        if let titled = field?["oneOf"]?.array ?? field?["anyOf"]?.array {
            return titled.compactMap { option in
                option["const"]?.string.map { UserQuestion.Option(id: $0, label: option["title"]?.string ?? $0, detail: option["description"]?.string) }
            }
        }
        return (field?["enum"]?.array ?? []).compactMap(\.string).map { UserQuestion.Option(id: $0, label: $0) }
    }
}
