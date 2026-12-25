import Foundation

/// Pergunta estruturada de um agente, com opções para escolher ou um campo de texto.
/// Não autoriza ações: isso é papel de `ApprovalRequest`.
public struct UserQuestion: Hashable, Sendable, Codable, Identifiable {
    public struct Option: Hashable, Sendable, Codable, Identifiable {
        /// Valor devolvido ao agente.
        public var id: String
        public var label: String
        public var detail: String?
        public init(id: String, label: String, detail: String? = nil) {
            self.id = id
            self.label = label
            self.detail = detail
        }
    }

    public enum TextFormat: String, Sendable, Codable { case text, number, integer }

    public var id: String
    /// Tema curto (ex.: "Banco").
    public var header: String?
    public var text: String
    public var options: [Option]
    public var allowsMultiple: Bool
    /// Formato da resposta escrita; `nil` quando só valem as opções.
    public var textFormat: TextFormat?
    public var isRequired: Bool

    public init(id: String, header: String? = nil, text: String, options: [Option] = [], allowsMultiple: Bool = false,
                textFormat: TextFormat? = nil, isRequired: Bool = true) {
        self.id = id
        self.header = header
        self.text = text
        self.options = options
        self.allowsMultiple = allowsMultiple
        self.textFormat = textFormat
        self.isRequired = isRequired
    }

    /// A resposta pode ser enviada como está.
    public func accepts(_ answer: QuestionAnswer?) -> Bool {
        guard let answer, !answer.isEmpty else { return !isRequired }
        guard answer.selected.allSatisfy({ id in options.contains { $0.id == id } }) else { return false }
        guard allowsMultiple || answer.selected.count + (answer.writtenText == nil ? 0 : 1) == 1 else { return false }
        guard let text = answer.writtenText else { return true }
        switch textFormat {
        case nil: return false
        case .text: return true
        case .number: return Double(text)?.isFinite == true
        case .integer: return Int(text) != nil
        }
    }

    /// Resposta como o usuário a lê: rótulos escolhidos e texto escrito.
    public func describe(_ answer: QuestionAnswer?) -> String {
        guard let answer else { return "" }
        return (options.filter { answer.selected.contains($0.id) }.map(\.label) + [answer.writtenText].compactMap { $0 }).joined(separator: ", ")
    }
}

public struct QuestionAnswer: Hashable, Sendable, Codable {
    public var selected: [String]
    public var text: String
    public init(selected: [String] = [], text: String = "") {
        self.selected = selected
        self.text = text
    }

    /// Texto sem espaços nas pontas; `nil` se não houver.
    public var writtenText: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    public var isEmpty: Bool { selected.isEmpty && writtenText == nil }
}

/// Uma ou mais perguntas feitas juntas.
public struct QuestionRequest: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var runID: RunID
    /// Introdução comum às perguntas.
    public var message: String?
    public var questions: [UserQuestion]
    /// O agente aceita um texto do compositor no lugar das opções.
    public var acceptsReply: Bool
    /// O turno espera a resposta. Senão, o agente segue trabalhando, a pergunta sobrevive ao fim do turno e a
    /// resposta vai como mensagem do usuário.
    public var isBlocking: Bool

    public init(id: String, runID: RunID, message: String? = nil, questions: [UserQuestion], acceptsReply: Bool = false,
                isBlocking: Bool = true) {
        self.id = id
        self.runID = runID
        self.message = message
        self.questions = questions
        self.acceptsReply = acceptsReply
        self.isBlocking = isBlocking
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        runID = try c.decode(RunID.self, forKey: .runID)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        questions = try c.decode([UserQuestion].self, forKey: .questions)
        acceptsReply = try c.decode(Bool.self, forKey: .acceptsReply)
        // Ausente nas sessões gravadas antes das perguntas que não seguram o turno.
        isBlocking = try c.decodeIfPresent(Bool.self, forKey: .isBlocking) ?? true
    }

    /// Um clique na opção já responde.
    public var answersOnTap: Bool {
        questions.count == 1 && !questions[0].allowsMultiple && !questions[0].options.isEmpty
    }

    public func accepts(_ response: QuestionResponse) -> Bool {
        switch response {
        case .answers(let answers): questions.allSatisfy { $0.accepts(answers[$0.id]) }
        case .reply(let text): acceptsReply && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .dismissed: true
        }
    }

    /// Registro da resposta para a conversa.
    public func record(of response: QuestionResponse) -> String {
        let title = questions.count == 1 ? questions[0].text : message ?? questions.map(\.text).joined(separator: " · ")
        switch response {
        case .answers(let answers):
            return questions.map { question in
                let answer = question.describe(answers[question.id])
                return "\(question.text) → \(answer.isEmpty ? "sem resposta" : answer)"
            }.joined(separator: "\n")
        case .reply(let text): return "\(title) → \(text)"
        case .dismissed: return "\(title) → pergunta dispensada"
        }
    }
}

public enum QuestionResponse: Hashable, Sendable {
    /// Resposta por pergunta (`UserQuestion.id`).
    case answers([String: QuestionAnswer])
    /// Texto escrito no compositor, para o pedido inteiro.
    case reply(String)
    case dismissed
}
